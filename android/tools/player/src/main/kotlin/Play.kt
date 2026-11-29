package ir.silversky.dragonfly.player

import android.app.Activity
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Bundle
import android.widget.TextView

/// Test-only helper (never shipped): plays a WAV file as USAGE_MEDIA so Dragonfly's "Phone audio"
/// mode can capture sound from another app in the emulator, just like a video app.
class Play : Activity() {
    private var player: MediaPlayer? = null
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent?.data ?: return finish()
        val label = TextView(this).apply { text = "Playing $uri"; textSize = 16f; setPadding(48, 96, 48, 48) }
        setContentView(label)
        player = MediaPlayer().apply {
            setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            setDataSource(this@Play, uri)
            setOnCompletionListener { finish() }
            prepare()
            start()
        }
    }
    override fun onDestroy() { player?.release(); super.onDestroy() }
}
