package com.snplayer.sn_player.video

/** 明文视频轨道/尺寸/时长探测：委托统一提取器，返回字段与原通道契约一致。 */
object VideoToolProbe {
    fun probe(path: String): Map<String, Any?> =
        VideoMetadataExtractor.extract(path).toProbeMap()
}
