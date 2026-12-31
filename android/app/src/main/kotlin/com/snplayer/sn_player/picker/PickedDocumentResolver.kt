package com.snplayer.sn_player.picker

import android.content.ContentUris
import android.content.Context
import android.database.Cursor
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import java.io.File

/**
 * 解析 file_picker 返回的原始文档标识（Android 上为 SAF content:// URI）并删除真实源文件。
 *
 * file_picker 会把选中的文件复制到应用缓存目录再把缓存副本路径交给 Dart，
 * 因此「导入成功后删除源文件」必须用原始 URI 找回设备上的真实源文件。
 * 兼容 AOSP 文档提供方（externalstorage / media / downloads）与 OEM 文件管理器
 * 的自定义文档提供方（如 MIUI 的 com.android.fileexplorer.documents）。
 */
object PickedDocumentResolver {
    private const val TAG = "SnPlayer"

    /// 原始标识 → 真实文件系统路径（仅返回存在文件的规范化路径）；解析失败返回 null
    fun resolveToFilePath(context: Context, uriString: String): String? {
        val uri = try {
            Uri.parse(uriString)
        } catch (_: Exception) {
            return null
        }
        if (uri.scheme == "file") {
            return existingPath(uri.path)
        }
        if (uri.scheme != "content") {
            return null
        }
        val authority = uri.authority
        if (authority == null) {
            return null
        }
        val candidates = mutableListOf<String>()
        try {
            when (authority) {
                "com.android.providers.media.documents" -> {
                    val docId = documentIdOf(uri)
                    if (docId != null) {
                        candidates.addAll(mediaDocumentCandidates(context, docId))
                    }
                }
                "media" -> {
                    if (uri.lastPathSegment?.toLongOrNull() != null) {
                        candidates.addAll(mediaRowCandidates(context, uri))
                    }
                }
                "com.android.providers.downloads.documents" -> {
                    val docId = documentIdOf(uri)
                    if (docId != null) {
                        candidates.addAll(downloadDocumentCandidates(context, uri, docId))
                    }
                }
                else -> {
                    // externalstorage.documents 与 OEM 文件管理器自定义 provider
                    val docId = documentIdOf(uri)
                    if (docId != null) {
                        pathFromDocumentId(docId)?.let { candidates.add(it) }
                    }
                    candidates.addAll(genericContentCandidates(context, uri))
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "PickedDocumentResolver: 解析 $uriString 失败: $e")
        }
        for (candidate in candidates) {
            existingPath(candidate)?.let { return it }
        }
        Log.w(TAG, "PickedDocumentResolver: 无法解析本地路径 $uriString")
        return null
    }

    /// 删除已选中源文件：优先媒体库删除，其次真实路径删除，最后交给原 provider
    fun deletePickedSource(
        context: Context,
        uriString: String,
        resolvedPath: String?,
    ): Boolean {
        val uri = try {
            Uri.parse(uriString)
        } catch (_: Exception) {
            null
        }
        if (uri != null) {
            for (mediaUri in mediaDeleteUris(uri)) {
                try {
                    if (context.contentResolver.delete(mediaUri, null, null) > 0) {
                        Log.i(TAG, "PickedDocumentResolver: 已通过媒体库删除 $resolvedPath")
                        notifyMediaRemoved(context, resolvedPath)
                        return true
                    }
                } catch (_: Exception) {
                }
            }
        }
        if (!resolvedPath.isNullOrEmpty()) {
            try {
                val file = File(resolvedPath)
                if (!file.exists()) {
                    return true
                }
                if (file.delete() && !file.exists()) {
                    Log.i(TAG, "PickedDocumentResolver: 已删除源文件 $resolvedPath")
                    notifyMediaRemoved(context, resolvedPath)
                    return true
                }
                Log.w(TAG, "PickedDocumentResolver: File.delete 未删除 $resolvedPath")
            } catch (e: Exception) {
                Log.w(TAG, "PickedDocumentResolver: File.delete 异常 $resolvedPath: $e")
            }
            if (deleteViaMediaStoreByPath(context, resolvedPath)) {
                Log.i(TAG, "PickedDocumentResolver: 已通过 MediaStore 路径删除 $resolvedPath")
                notifyMediaRemoved(context, resolvedPath)
                return true
            }
        }
        if (uri != null) {
            try {
                if (DocumentsContract.deleteDocument(context.contentResolver, uri)) {
                    notifyMediaRemoved(context, resolvedPath)
                    return true
                }
            } catch (_: Exception) {
            }
            try {
                if (context.contentResolver.delete(uri, null, null) > 0) {
                    notifyMediaRemoved(context, resolvedPath)
                    return true
                }
            } catch (_: Exception) {
            }
        }
        Log.w(TAG, "PickedDocumentResolver: 删除源文件失败 uri=$uriString path=$resolvedPath")
        return false
    }

    /// 文件已被删除后通知媒体库更新条目，避免相册/文件选择器残留失效项
    fun notifyMediaRemoved(context: Context, path: String?) {
        if (path.isNullOrEmpty()) {
            return
        }
        try {
            MediaScannerConnection.scanFile(
                context.applicationContext,
                arrayOf(path),
                null,
                null,
            )
        } catch (_: Exception) {
        }
    }

    // ----------------------------------------------------------------
    // URI / 文档 ID 解析
    // ----------------------------------------------------------------

    private fun documentIdOf(uri: Uri): String? {
        return try {
            val segments = uri.pathSegments
            if (segments.size >= 2 && segments[0] == "document") {
                segments[1]
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    /// 文档 ID → 路径（兼容 primary:相对路径、primary:/绝对路径、volume:相对路径、绝对路径）
    private fun pathFromDocumentId(docId: String): String? {
        val colon = docId.indexOf(':')
        val volume = if (colon > 0) docId.substring(0, colon) else ""
        val raw = if (colon > 0) docId.substring(colon + 1) else docId
        if (raw.isEmpty()) {
            return null
        }
        if (raw.startsWith("/")) {
            if (raw.startsWith("/storage/") || raw.startsWith("/sdcard") ||
                raw.startsWith("/mnt/") || raw.startsWith("/data/")
            ) {
                return raw
            }
            val root = volumeRoot(volume) ?: return null
            return root + raw
        }
        val root = volumeRoot(volume) ?: return null
        return "$root/$raw"
    }

    private fun volumeRoot(volume: String): String? {
        if (volume.isEmpty()) {
            return null
        }
        if (volume.equals("primary", ignoreCase = true)) {
            return Environment.getExternalStorageDirectory().absolutePath
        }
        if (volume.contains('/')) {
            return null
        }
        return "/storage/$volume"
    }

    // ----------------------------------------------------------------
    // 各类文档提供方的路径候选
    // ----------------------------------------------------------------

    private fun mediaDocumentCandidates(context: Context, docId: String): List<String> {
        val colon = docId.indexOf(':')
        if (colon <= 0) {
            return emptyList()
        }
        val type = docId.substring(0, colon)
        val id = docId.substring(colon + 1).toLongOrNull() ?: return emptyList()
        val collection = when (type) {
            "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            "audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            else -> MediaStore.Files.getContentUri("external")
        }
        return mediaRowCandidates(context, ContentUris.withAppendedId(collection, id))
    }

    private fun mediaRowCandidates(context: Context, rowUri: Uri): List<String> {
        val result = mutableListOf<String>()
        queryDataAt(context, rowUri)?.let { result.add(it) }
        queryRelativePathAt(context, rowUri)?.let { result.add(it) }
        return result
    }

    private fun downloadDocumentCandidates(
        context: Context,
        uri: Uri,
        docId: String,
    ): List<String> {
        val result = mutableListOf<String>()
        if (docId.startsWith("raw:")) {
            val rawPath = docId.removePrefix("raw:")
            if (rawPath.startsWith("/")) {
                result.add(rawPath)
            }
            return result
        }
        val idText = docId.removePrefix("msf:")
        val id = idText.toLongOrNull()
        if (id != null) {
            result.addAll(
                mediaRowCandidates(
                    context,
                    ContentUris.withAppendedId(
                        MediaStore.Files.getContentUri("external"),
                        id,
                    ),
                ),
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                result.addAll(
                    mediaRowCandidates(
                        context,
                        ContentUris.withAppendedId(
                            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                            id,
                        ),
                    ),
                )
            }
        }
        queryDisplayName(context, uri)?.let { name ->
            if (name.isNotEmpty()) {
                val downloadsRoot =
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                result.add(File(downloadsRoot, name).absolutePath)
            }
        }
        return result
    }

    private fun genericContentCandidates(context: Context, uri: Uri): List<String> {
        val result = mutableListOf<String>()
        result.addAll(mediaRowCandidates(context, uri))
        try {
            context.contentResolver.query(
                uri,
                arrayOf(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    MediaStore.MediaColumns.DISPLAY_NAME,
                ),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val relative = cursorString(cursor, MediaStore.MediaColumns.RELATIVE_PATH)
                    val name = cursorString(cursor, MediaStore.MediaColumns.DISPLAY_NAME)
                    if (!name.isNullOrEmpty()) {
                        val root = Environment.getExternalStorageDirectory().absolutePath
                        result.add(
                            if (relative.isNullOrEmpty()) "$root/$name"
                            else "$root/$relative$name",
                        )
                    }
                }
            }
        } catch (_: Exception) {
        }
        return result
    }

    private fun queryDataAt(context: Context, contentUri: Uri): String? {
        return querySingleString(
            context,
            contentUri,
            arrayOf(MediaStore.MediaColumns.DATA),
            MediaStore.MediaColumns.DATA,
        )
    }

    private fun queryDisplayName(context: Context, uri: Uri): String? {
        return querySingleString(
            context,
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            OpenableColumns.DISPLAY_NAME,
        )
    }

    private fun querySingleString(
        context: Context,
        uri: Uri,
        projection: Array<String>,
        column: String,
    ): String? {
        return try {
            context.contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    cursorString(cursor, column)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun queryRelativePathAt(context: Context, contentUri: Uri): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return null
        }
        return try {
            context.contentResolver.query(
                contentUri,
                arrayOf(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    MediaStore.MediaColumns.DISPLAY_NAME,
                ),
                null,
                null,
                null,
            )?.use { cursor ->
                if (!cursor.moveToFirst()) {
                    null
                } else {
                    val relative = cursorString(cursor, MediaStore.MediaColumns.RELATIVE_PATH)
                    val name = cursorString(cursor, MediaStore.MediaColumns.DISPLAY_NAME)
                    if (name.isNullOrEmpty()) {
                        null
                    } else {
                        val root = Environment.getExternalStorageDirectory().absolutePath
                        if (relative.isNullOrEmpty()) "$root/$name" else "$root/$relative$name"
                    }
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun cursorString(cursor: Cursor, column: String): String? {
        return try {
            val index = cursor.getColumnIndex(column)
            if (index < 0 || cursor.isNull(index)) null else cursor.getString(index)
        } catch (_: Exception) {
            null
        }
    }

    private fun existingPath(path: String?): String? {
        if (path.isNullOrEmpty()) {
            return null
        }
        return try {
            val file = File(path)
            if (file.exists()) file.canonicalPath else null
        } catch (_: Exception) {
            null
        }
    }

    // ----------------------------------------------------------------
    // 删除辅助
    // ----------------------------------------------------------------

    /// 可由 MediaStore 直接删除的 URI 列表（成功删除会同步移除媒体库条目）
    private fun mediaDeleteUris(uri: Uri): List<Uri> {
        val authority = uri.authority ?: return emptyList()
        if (authority == "media") {
            return listOf(uri)
        }
        if (authority != "com.android.providers.media.documents") {
            return emptyList()
        }
        val docId = documentIdOf(uri) ?: return emptyList()
        val colon = docId.indexOf(':')
        if (colon <= 0) {
            return emptyList()
        }
        val type = docId.substring(0, colon)
        val id = docId.substring(colon + 1).toLongOrNull() ?: return emptyList()
        val collection = when (type) {
            "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            "audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            else -> MediaStore.Files.getContentUri("external")
        }
        return listOf(ContentUris.withAppendedId(collection, id))
    }

    private fun deleteViaMediaStoreByPath(context: Context, path: String): Boolean {
        return try {
            val deleted = context.contentResolver.delete(
                MediaStore.Files.getContentUri("external"),
                "${MediaStore.MediaColumns.DATA}=?",
                arrayOf(path),
            )
            deleted > 0
        } catch (_: Exception) {
            false
        }
    }
}
