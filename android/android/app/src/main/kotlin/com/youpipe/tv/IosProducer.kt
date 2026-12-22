package com.youpipe.tv

import android.util.Log
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

/** One DASH Representation: a stream URL with the byte ranges of its header and its index. */
data class DashFormat(
    val url: String,
    val mimeType: String,
    val codec: String,
    val bitrate: Int,
    val init: LongRange,
    val index: LongRange,
    val width: Int = 0,
    val height: Int = 0,
    val fps: Int = 0,
    val sampleRate: Int = 0,
)

/**
 * The streams NewPipeExtractor v0.26.5 can't get: made-for-kids videos. VISIONOS refuses them and ANDROID no longer
 * gives them any URL, so they come from the IOS_PRODUCER client, as in yt-dlp and the Samsung app
 * (docs/streaming.md). Drop this once NewPipeExtractor does it itself.
 */
object IosProducer {
    /** H.264 [video] (lowest first) with [audio], or [hlsUrl] for a live stream. */
    class Streams(
        val hlsUrl: String?,
        val video: List<DashFormat>,
        val audio: DashFormat?,
    )

    /** Null when this client has no streams either. */
    fun streams(
        videoId: String,
        hl: String,
        gl: String,
        maxHeight: Int,
    ): Streams? =
        runCatching { parse(player(videoId, hl, gl), maxHeight) }
            .onFailure { Log.w("YouPipe", "IOS_PRODUCER $videoId: $it") }
            .getOrNull()

    private fun player(
        videoId: String,
        hl: String,
        gl: String,
    ): JSONObject {
        val client =
            JSONObject()
                .put("clientName", "IOS_PRODUCER")
                .put("clientVersion", "0.147.945")
                .put("deviceMake", "Apple")
                .put("deviceModel", "iPhone16,2")
                .put("osName", "iPhone")
                .put("osVersion", "18.3.2.22D82")
                .put("hl", hl)
                .put("gl", gl)
        val body =
            JSONObject()
                .put("context", JSONObject().put("client", client))
                .put("videoId", videoId)
                .put("contentCheckOk", true)
                .put("racyCheckOk", true)
        val request =
            Request
                .Builder()
                .url("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
                .post(body.toString().toRequestBody("application/json".toMediaType()))
                .build()
        // Googlevideo's client, so the URLs are bound to the address family playback uses.
        Googlevideo.client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) error("HTTP ${response.code}")
            return JSONObject(response.body?.string().orEmpty())
        }
    }

    private fun parse(
        player: JSONObject,
        maxHeight: Int,
    ): Streams? {
        val data = player.optJSONObject("streamingData") ?: return null
        val hls = data.optString("hlsManifestUrl").takeIf { it.isNotEmpty() }
        val all = data.optJSONArray("adaptiveFormats") ?: JSONArray()
        val formats = (0 until all.length()).map { all.getJSONObject(it) }
        val video =
            formats
                .mapNotNull(::format)
                .filter { it.codec.startsWith("avc1") && it.height in 144..maxHeight }
                .groupBy { it.height }
                .map { (_, same) -> same.maxBy { it.bitrate } }
                .sortedBy { it.height }
        val audio =
            formats
                .filter { !it.optBoolean("isDrc") && it.optJSONObject("audioTrack")?.optBoolean("audioIsDefault") != false }
                .mapNotNull(::format)
                .filter { it.codec.startsWith("mp4a") }
                .maxByOrNull { it.bitrate }
        return if (hls == null && (video.isEmpty() || audio == null)) null else Streams(hls, video, audio)
    }

    private fun format(f: JSONObject): DashFormat? {
        fun range(name: String) = f.optJSONObject(name)?.let { it.getLong("start")..it.getLong("end") }
        val mime = f.optString("mimeType")
        return DashFormat(
            url = f.optString("url").takeIf { it.isNotEmpty() } ?: return null,
            mimeType = mime.substringBefore(';'),
            codec = Regex("codecs=\"([^\"]+)\"").find(mime)?.groupValues?.get(1) ?: return null,
            bitrate = f.optInt("bitrate"),
            init = range("initRange") ?: return null,
            index = range("indexRange") ?: return null,
            width = f.optInt("width"),
            height = f.optInt("height"),
            fps = f.optInt("fps"),
            sampleRate = f.optInt("audioSampleRate"),
        )
    }
}
