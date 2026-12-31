package com.snplayer.sn_player.picker

import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Environment
import java.io.File

/**
 * 解析 file_picker 返回的原始文档标识（Android content:// URI）并刷新媒体库。
 *
 * file_picker 会把选中的文件复制到应用缓存目录，Dart 侧拿到的是缓存副本路径；
 * 导入成功后删除源文件时通过原始 URI 的 document ID 还原真实路径。
 */
object PickedDocumentResolver {
    /// 原始标识 → 真实文件系统路径（仅返回存在文件的规范化路径）
    fun resolveToFilePath(uriString: String): String? {
        val uri = Uri.parse(uriString)
        if (uri.scheme == "file") {
            return File(uri.path ?: return null).canonicalPath
        }
        if (uri.scheme != "content") {
            return null
        }
        val segments = uri.pathSegments
        if (segments.size < 2 || segments[0] != "document") {
            return null
        }
        val docId = segments[1]
        val colon = docId.indexOf(':')
        if (colon <= 0) {
            return null
        }
        val volume = docId.substring(0, colon)
        val raw = docId.substring(colon + 1)
        if (raw.isEmpty()) {
            return null
        }
        val root = if (volume.equals("primary", ignoreCase = true)) {
            Environment.getExternalStorageDirectory().absolutePath
        } else {
            "/storage/$volume"
        }
        val path = when {
            raw.startsWith("/storage/") -> raw
            raw.startsWith("/") -> root + raw
            else -> "$root/$raw"
        }
        val file = File(path)
        return if (file.exists()) file.canonicalPath else null
    }

    /// 文件删除后通知媒体库更新条目
    fun notifyMediaRemoved(context: Context, path: String?) {
        if (path.isNullOrEmpty()) {
            return
        }
        MediaScannerConnection.scanFile(
            context.applicationContext,
            arrayOf(path),
            null,
            null,
        )
    }
}
