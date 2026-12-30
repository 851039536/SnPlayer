package com.snplayer.sn_player.video

/** 明文视频轨道/尺寸/时长探测：委托统一提取器，返回字段与原通道契约一致，并附加轨道编码格式字段。 */
object VideoToolProbe {
    fun probe(path: String): Map<String, Any?> {
        val base = VideoMetadataExtractor.extract(path).toProbeMap()
        val format = VideoTrackFormatExtractor.extract(path)
        return HashMap<String, Any?>(base).apply {
            putAll(format.toProbeMap())
        }
    }
}
