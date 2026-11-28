// 加密契约双边同步检查：比对对端仓库加密相关文件最新提交与本地已确认基线

import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

/** 两端仓库与各自被监控的加密契约文件（改动必须双向同步） */
const REPOS = {
  desktop: {
    label: '桌面端 snVideoEditor',
    repo: '851039536/snVideoEditor',
    paths: [
      'src/main/modules/crypto.ts',
      'src/renderer/src/config/crypto.ts',
      'docs/encrypted-file-format.md'
    ]
  },
  app: {
    label: 'APP SnPlayer',
    repo: '851039536/SnPlayer',
    paths: [
      'lib/config/crypto.dart',
      'lib/utils/crypto_utils.dart',
      'lib/services/crypto_service.dart',
      'lib/services/crypto_isolate.dart',
      'lib/services/parallel_crypto_scheduler.dart',
      'docs/encrypted-file-format.md'
    ]
  }
}

const scriptDir = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(scriptDir, '..')
const isAppRepo = fs.existsSync(path.join(repoRoot, 'pubspec.yaml'))
const selfKey = isAppRepo ? 'app' : 'desktop'
const peer = REPOS[isAppRepo ? 'desktop' : 'app']
const baselinePath = path.join(scriptDir, 'crypto-sync-baseline.json')
const updateMode = process.argv.includes('--update')

/** 拉取远端指定文件的最新一次提交（默认分支） */
async function fetchLatestCommit(repo, filePath) {
  const url = `https://api.github.com/repos/${repo}/commits?path=${encodeURIComponent(filePath)}&per_page=1`
  const headers = { Accept: 'application/vnd.github+json' }
  if (process.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`
  }

  const res = await fetch(url, { headers })
  if (res.status === 403 || res.status === 429) {
    throw new Error(`GitHub API 限流（HTTP ${res.status}），可设置 GITHUB_TOKEN 后重试`)
  }
  if (!res.ok) {
    throw new Error(`GitHub API 请求失败（HTTP ${res.status}）：${url}`)
  }

  const list = await res.json()
  if (!Array.isArray(list) || list.length === 0) {
    return { sha: null, date: null, message: '（该路径无提交记录）' }
  }

  const commit = list[0]
  return {
    sha: typeof commit.sha === 'string' ? commit.sha.slice(0, 7) : null,
    date: (commit.commit?.committer?.date ?? '').slice(0, 10),
    message: (commit.commit?.message ?? '').split('\n')[0]
  }
}

function loadBaseline() {
  if (!fs.existsSync(baselinePath)) {
    return null
  }
  try {
    return JSON.parse(fs.readFileSync(baselinePath, 'utf8'))
  } catch (e) {
    throw new Error(`基线文件解析失败：${baselinePath}（${e.message}）`)
  }
}

function printUpdateGuide() {
  console.log('处理流程（见 AGENTS.md 跨项目联动）：')
  console.log('  1. 查看对端 diff，确认是否影响 64B 头 / PBKDF2 / CTR 计数器语义')
  console.log('  2. 完成双向回归（桌面加密→APP 播放，APP 加密→桌面解密）')
  console.log('  3. 运行 --update 更新基线，并在提交说明标注联动影响')
}

async function main() {
  console.log(`加密契约同步检查｜本仓库：${REPOS[selfKey].label}｜对端：${peer.label}`)

  const baseline = loadBaseline()
  if (!baseline && !updateMode) {
    console.log('未找到基线文件，请确认两端已同步后执行 --update 建立基线')
    process.exitCode = 2
    return
  }
  if (baseline?.updatedAt) {
    console.log(`基线更新时间：${baseline.updatedAt}`)
  }
  console.log('')

  const latest = {}
  for (const filePath of peer.paths) {
    process.stdout.write(`  拉取 ${peer.repo} ${filePath} ... `)
    latest[filePath] = await fetchLatestCommit(peer.repo, filePath)
    console.log(latest[filePath].sha ?? '无提交')
  }
  console.log('')

  if (updateMode) {
    const data = {
      _note: `已确认同步的对端（${peer.label}）加密契约提交基线；确认双向同步后运行 --update 更新`,
      peer: peer.repo,
      updatedAt: new Date().toISOString().slice(0, 10),
      commits: latest
    }
    fs.writeFileSync(baselinePath, `${JSON.stringify(data, null, 2)}\n`, 'utf8')
    console.log(`基线已更新：${path.relative(repoRoot, baselinePath)}`)
    return
  }

  const knownCommits = baseline.commits ?? {}
  const drifted = []
  for (const filePath of peer.paths) {
    const current = latest[filePath]
    const known = knownCommits[filePath]?.sha ?? '（未建立基线）'
    const same = current.sha !== null && current.sha === known
    console.log(`  ${same ? '[OK]' : '[DRIFT]'} ${filePath}`)
    console.log(`      ${current.sha ?? '无提交'}  ${current.date ?? ''}  ${current.message}`)
    if (!same) {
      console.log(`      基线：${known}`)
      drifted.push(filePath)
    }
  }

  console.log('')
  if (drifted.length === 0) {
    console.log('对端无未确认的加密契约变动。')
    return
  }
  console.log(`发现 ${drifted.length} 处对端加密变动未确认。`)
  printUpdateGuide()
  process.exitCode = 1
}

main().catch((e) => {
  console.error(`检查失败：${e.message}`)
  process.exitCode = 2
})