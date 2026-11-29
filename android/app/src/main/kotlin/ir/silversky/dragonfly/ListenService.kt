package ir.silversky.dragonfly

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import dragonfly.Languages
import dragonfly.Log
import dragonfly.Strings.L

/// Keeps listening alive with the screen off or another app in front, as a foreground service
/// whose notification shows what is being heard, for how long, the newest line, and an End action.
/// Its type is mediaProjection (phone audio), microphone (in person), or dataSync (file import),
/// as Android 14 requires.
class ListenService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val app = dragonfly
        if (intent?.action == ACTION_STOP) { app.stopListening(); return START_NOT_STICKY }
        if (intent?.action == ACTION_KEEP) { app.keepRecording(); return START_NOT_STICKY }
        val kind = intent?.getStringExtra("kind") ?: run { stopSelf(); return START_NOT_STICKY }
        channel(this)
        // In the foreground with the right type first; only then may the projection be taken.
        val type = when (kind) {
            "playback" -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            "import" -> ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            else -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        try {
            startForeground(ID, notification(this), type)
        } catch (e: Exception) {
            Log.d("service: foreground refused ${e.javaClass.simpleName}")
            app.startProblem = L("Couldn't start listening")
            app.starting = 0
            app.changed()
            stopSelf()
            return START_NOT_STICKY
        }
        if (kind == "import") {
            val uri = intent.data ?: run { stopSelf(); return START_NOT_STICKY }
            app.beginImport(uri)
            return START_NOT_STICKY
        }
        val source = if (kind == "playback") {
            val data: Intent? = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra("data", Intent::class.java) else @Suppress("DEPRECATION") intent.getParcelableExtra("data")
            val code = intent.getIntExtra("code", Activity.RESULT_CANCELED)
            val projection = data?.let { (getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager).getMediaProjection(code, it) }
            if (projection == null) { app.startProblem = L("Couldn't start listening"); app.starting = 0; app.changed(); stopSelf(); return START_NOT_STICKY }
            // The user can end sharing from the status bar: listening ends with it.
            projection.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() { if (app.listen.listening && app.listen.sourceKind == "playback") app.stopListening() }
            }, app.main)
            PlaybackSource(projection, applicationInfo.uid)
        } else MicSource(applicationContext)
        app.began(source, kind)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    companion object {
        const val ID = 1
        const val ACTION_STOP = "ir.silversky.dragonfly.STOP"
        const val ACTION_KEEP = "ir.silversky.dragonfly.KEEP"
        private const val CHANNEL = "listening"
        private var lastText: String? = null

        fun channel(context: Context) {
            val nm = context.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(NotificationChannel(CHANNEL, L("Listening"), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        }

        fun notification(context: Context): Notification {
            val app = context.dragonfly
            val listen = app.listen
            val session = listen.sessionId?.let { app.store.get(it) }
            val line = listen.sessionId?.let { app.store.lines(it).lastOrNull() }
            // ListeningActivity over MainActivity, so Back stays in the app.
            val open = android.app.TaskStackBuilder.create(context)
                .addNextIntent(Intent(context, MainActivity::class.java))
                .addNextIntent(Intent(context, ListeningActivity::class.java))
                .getPendingIntent(0, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val stop = PendingIntent.getService(context, 1, Intent(context, ListenService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE)
            val ending = app.ending
            val file = app.importing
            // Something only the user can fix (a key, credit, model): shown here while in background.
            val blocking = if (file == null) app.ai.blocking else null
            val title = when {
                file != null -> L("Dragonfly · Transcribing") + " " + (session?.sourceFile ?: "")
                ending != null -> app.endingTitle(ending)
                listen.sourceKind == "mic" -> L("Dragonfly · In person")
                else -> L("Dragonfly · Listening to phone audio")
            }
            val text = if (file != null) "${Languages.clock(file.done)} / ${Languages.clock(file.total)}"
                else if (ending != null) app.endingDetail(ending) else blocking ?: listen.problem ?: line?.let { it.dst ?: it.shown } ?: L("Waiting for speech…")
            val b = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setUsesChronometer(session != null)
                .setWhen(session?.startedAt?.toEpochMilli() ?: System.currentTimeMillis())
                .setContentIntent(open)
            // About to end by itself: the same two choices as the live strip.
            if (ending != null) {
                val keep = PendingIntent.getService(context, 2, Intent(context, ListenService::class.java).setAction(ACTION_KEEP), PendingIntent.FLAG_IMMUTABLE)
                b.addAction(Notification.Action.Builder(null, L("Keep Recording"), keep).build())
                b.addAction(Notification.Action.Builder(null, L("End now"), stop).build())
            } else {
                if (blocking != null) {
                    val fix = android.app.TaskStackBuilder.create(context)
                        .addNextIntent(Intent(context, MainActivity::class.java))
                        .addNextIntent(Intent(context, AiServiceActivity::class.java))
                        .getPendingIntent(3, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                    b.addAction(Notification.Action.Builder(null, L("Settings"), fix).build())
                }
                b.addAction(Notification.Action.Builder(null, L("End"), stop).build())
            }
            return b.setCategory(Notification.CATEGORY_SERVICE).build()
        }

        /// The notification follows the newest line (only when its text changes).
        fun refresh(context: Context) {
            val app = context.dragonfly
            if (!app.listen.listening || (app.listen.sourceKind == "file" && app.importing == null)) { lastText = null; return }
            val text = app.importing?.let { "${it.done.toInt()}" } + app.listen.sessionId?.let { app.store.lines(it).lastOrNull()?.let { l -> l.dst ?: l.shown } } + "|" + app.listen.problem +
                "|" + app.ai.blocking + "|" + app.ending?.let { app.endingLeft(it) }
            if (text == lastText) return
            lastText = text
            if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED && Build.VERSION.SDK_INT >= 33) return
            context.getSystemService(NotificationManager::class.java).notify(ID, notification(context))
        }
    }
}

/// A see-through activity that gets what listening needs before ListenService starts: the
/// microphone permission (Android asks for it even to capture other apps), the notification
/// permission, and for playback the system's screen-capture consent, which is single-use.
class ProjectionActivity : Activity() {
    private lateinit var kind: String

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        kind = intent.getStringExtra("kind") ?: "playback"
        // Recreated (rotation) while a permission or consent dialog is up: that dialog's result still comes.
        if (savedInstanceState != null) return
        val needed = mutableListOf<String>()
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) needed.add(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) needed.add(Manifest.permission.POST_NOTIFICATIONS)
        if (needed.isNotEmpty()) requestPermissions(needed.toTypedArray(), 1) else next()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            dragonfly.startProblem = L("Listening needs microphone access")
            dragonfly.starting = 0
            dragonfly.changed()
            finish(); return
        }
        next()
    }

    private fun next() {
        if (kind == "playback") {
            val mpm = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            // The whole device, not "one app": what is heard is every app's sound (Android 14+).
            val consent = if (Build.VERSION.SDK_INT >= 34)
                mpm.createScreenCaptureIntent(android.media.projection.MediaProjectionConfig.createConfigForDefaultDisplay())
            else mpm.createScreenCaptureIntent()
            @Suppress("DEPRECATION")
            startActivityForResult(consent, 2)
        } else {
            startForegroundService(Intent(this, ListenService::class.java).putExtra("kind", kind))
            finish()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (resultCode == RESULT_OK && data != null) {
            startForegroundService(Intent(this, ListenService::class.java).putExtra("kind", kind).putExtra("code", resultCode).putExtra("data", data))
        } else {
            Log.d("projection: declined")
            dragonfly.starting = 0
        }
        finish()
    }
}
