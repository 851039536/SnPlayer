// scripts/check-architecture.mjs — 架构守卫：分层依赖方向 / 文件头注释 / 文件行数 / 平台通道唯一性
//
// 用法：node scripts/check-architecture.mjs
// 失败项以 [FAIL] 输出并以退出码 1 结束；超过 300 行仅告警（退出码仍为 0）。

import fs from 'node:fs';
import path from 'node:path';

const LIB_ROOT = path.resolve('lib');
const LIB_POSIX = LIB_ROOT.split(path.sep).join('/');
const toPosix = (p) => p.split(path.sep).join('/');
const rel = (p) => toPosix(path.relative(LIB_ROOT, p));

function walk(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const full = path.join(dir, e.name);
    return e.isDirectory() ? walk(full) : [full];
  });
}

const files = walk(LIB_ROOT).filter((f) => f.endsWith('.dart'));
const failures = [];
const warnings = [];

const fail = (msg) => failures.push(msg);
const warn = (msg) => warnings.push(msg);

// 分层规则：target 为禁止依赖的 lib 子目录
const LAYER_RULES = {
  providers: { forbidDirs: ['widgets', 'screens'], forbidPackages: ['dart:io'] },
  services: { forbidDirs: ['providers', 'screens', 'widgets'], forbidPackages: [] },
  models: {
    forbidDirs: ['services', 'providers', 'screens', 'widgets'],
    forbidPackages: ['package:flutter/'],
  },
  utils: { forbidDirs: ['services', 'providers', 'screens', 'widgets'], forbidPackages: [] },
  widgets: { forbidDirs: ['screens'], forbidPackages: [] },
};

const importRe = /import\s+'([^']+)';/g;
const isCommentLine = (line) => /^\s*\/\//.test(line);

function resolveLibTarget(file, spec) {
  if (spec.startsWith('dart:') || spec.startsWith('package:')) {
    return null;
  }
  return toPosix(path.resolve(path.dirname(file), spec));
}

function checkImports() {
  for (const file of files) {
    const src = fs.readFileSync(file, 'utf8');
    const layer = rel(file).split('/')[0];
    const rule = LAYER_RULES[layer];

    for (const m of src.matchAll(importRe)) {
      const spec = m[1];

      if (layer === 'config' && !spec.startsWith('dart:') && !spec.startsWith('package:')) {
        fail(`${rel(file)}: config 层不应依赖业务代码（${spec}）`);
      }
      if (rule?.forbidPackages.some((p) => spec === p || spec.startsWith(p))) {
        fail(`${rel(file)}: ${layer} 层禁止 import ${spec}`);
      }
      if (!rule) {
        continue;
      }
      const target = resolveLibTarget(file, spec);
      if (!target) {
        continue;
      }
      for (const dir of rule.forbidDirs) {
        if (target.startsWith(`${LIB_POSIX}/${dir}/`)) {
          fail(`${rel(file)}: ${layer} 层禁止依赖 ${dir}/（${spec}）`);
        }
      }
    }

    if (rel(file) === 'services/crypto_service.dart') {
      for (const m of src.matchAll(importRe)) {
        if (m[1].includes('playback_cache')) {
          fail('services/crypto_service.dart: 加密核心不得依赖播放缓存（应使用 PlaybackCacheWriter）');
        }
      }
    }
  }
}

function checkHeaders() {
  for (const file of files) {
    const name = path.basename(file);
    if (name.endsWith('.g.dart') || name === 'generated_plugin_registrant.dart') {
      continue;
    }
    const first = fs.readFileSync(file, 'utf8').split(/\r?\n/)[0].trim();
    if (!first.startsWith('//')) {
      fail(`${rel(file)}: 缺少首行文件功能注释`);
    }
  }
}

function checkFileSizes() {
  for (const file of files) {
    const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/).length - 1;
    if (lines > 500) {
      fail(`${rel(file)}: ${lines} 行，超过 500 行硬上限，必须拆分`);
    } else if (lines > 300) {
      warn(`${rel(file)}: ${lines} 行（>300，建议拆分）`);
    }
  }
}

function checkMethodChannel() {
  const owners = [];
  for (const file of files) {
    const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
    const hits = lines.filter((l) => !isCommentLine(l) && l.includes('MethodChannel('));
    if (hits.length > 0) {
      owners.push(rel(file));
    }
  }
  if (owners.length !== 1) {
    fail(`MethodChannel 定义应唯一，实际出现在：${owners.join(', ') || '（无）'}`);
  } else if (owners[0] !== 'services/file_intent_gateway.dart') {
    fail(`MethodChannel 应集中在 services/file_intent_gateway.dart，实际：${owners[0]}`);
  }
}

checkImports();
checkHeaders();
checkFileSizes();
checkMethodChannel();

for (const w of warnings) {
  console.log(`[WARN] ${w}`);
}
for (const f of failures) {
  console.log(`[FAIL] ${f}`);
}

if (failures.length > 0) {
  console.log(`\n架构检查未通过：${failures.length} 个错误，${warnings.length} 个告警`);
  process.exit(1);
}
console.log(`架构检查通过：${files.length} 个文件，${warnings.length} 个告警`);
