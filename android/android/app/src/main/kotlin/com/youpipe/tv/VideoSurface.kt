package com.youpipe.tv

import android.app.Activity
import android.graphics.Color
import android.util.LongSparseArray
import android.view.Gravity
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.videoplayer.VideoPlayer
import io.flutter.plugins.videoplayer.VideoPlayerPlugin

/**
 * The video's own SurfaceView, behind the Flutter UI (docs/streaming.md). Flutter draws on a transparent surface
 * above the window (MainActivity.getTransparencyMode), and this SurfaceView punches a hole in the window below it,
 * so the player's controls are drawn over the video by the system compositor.
 *
 * It replaces `video_player`'s platform view, which Flutter showed with hybrid composition: there the controls were
 * redrawn into extra image layers above the video every frame, and on an older TCL Android TV those layers were left
 * behind as faint copies of the controls over the playing video. Those layers also held several full-screen buffers.
 *
 * The plugin's players are read from its `videoPlayers` field, as in Tunneling.kt. The plugin still builds each
 * player for a platform view (no Flutter texture: the decoder's crop is kept), but the app never creates that view,
 * so the player's only surface is this one.
 */
class VideoSurface(private val activity: Activity) {
    private val container = FrameLayout(activity).apply {
        setBackgroundColor(Color.BLACK)
        isFocusable = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val surface = SurfaceView(activity).apply {
        isFocusable = false
        visibility = View.GONE
    }
    private var player: ExoPlayer? = null
    private var videoSize = VideoSize.UNKNOWN

    private val listener = object : Player.Listener {
        override fun onVideoSizeChanged(size: VideoSize) {
            videoSize = size
            fit()
        }
    }

    init {
        container.addView(surface, FrameLayout.LayoutParams(0, 0, Gravity.CENTER))
        container.addOnLayoutChangeListener { _, l, t, r, b, ol, ot, or, ob ->
            if (r - l != or - ol || b - t != ob - ot) fit()
        }
        // Behind the FlutterView, in the activity's content frame.
        activity.findViewById<ViewGroup>(android.R.id.content).addView(
            container,
            0,
            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
    }

    /**
     * Shows the plugin's newest player here: the one just opened, since the app disposes the old one first (a DASH
     * player that failed to start may still be closing). Returns false when there's none.
     */
    fun attach(engine: FlutterEngine): Boolean {
        detach()
        val exo = newestPlayer(engine) ?: return false
        player = exo
        exo.addListener(listener)
        exo.setVideoSurfaceView(surface)
        videoSize = exo.videoSize
        surface.visibility = View.VISIBLE
        fit()
        return true
    }

    /** Takes the current player off the surface and hides it (before the player is disposed). */
    fun detach() {
        player?.let {
            it.removeListener(listener)
            it.clearVideoSurfaceView(surface)
        }
        player = null
        videoSize = VideoSize.UNKNOWN
        surface.visibility = View.GONE
    }

    /** Fits the video's shape inside the screen, centred; full screen until the size is known. */
    private fun fit() {
        val w = container.width
        val h = container.height
        if (w == 0 || h == 0) return
        val size = videoSize
        var vw = w
        var vh = h
        if (size.width > 0 && size.height > 0) {
            val aspect = size.width * size.pixelWidthHeightRatio / size.height
            if (aspect > w.toFloat() / h) vh = Math.round(w / aspect) else vw = Math.round(h * aspect)
        }
        val lp = surface.layoutParams as FrameLayout.LayoutParams
        if (lp.width == vw && lp.height == vh) return
        lp.width = vw
        lp.height = vh
        surface.layoutParams = lp
    }

    /** The player with the highest id; ids only grow, and the array is sorted by them. */
    private fun newestPlayer(engine: FlutterEngine): ExoPlayer? {
        val plugin = engine.plugins.get(VideoPlayerPlugin::class.java) ?: return null
        val players = VideoPlayerPlugin::class.java.getDeclaredField("videoPlayers")
            .apply { isAccessible = true }
            .get(plugin) as LongSparseArray<*>
        if (players.size() == 0) return null
        return (players.valueAt(players.size() - 1) as? VideoPlayer)?.exoPlayer
    }
}
