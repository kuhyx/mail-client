package com.kuhy.mail_client

import android.content.Context
import android.net.ConnectivityManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodChannel

/**
 * The Dart side of the app, once per process, with a screen or without one:
 * two of them could both send the mail that waits.
 */
object MailEngine {
    private const val SPARE_BYTES = 2_000_000_000L

    private var engine: FlutterEngine? = null

    /** Talks to `lib/app/waiting_job.dart`. */
    lateinit var waiting: MethodChannel
        private set

    /** Starts it, unless it runs. */
    fun get(context: Context): FlutterEngine =
        engine ?: start(context.applicationContext).also { engine = it }

    private fun start(app: Context): FlutterEngine {
        val engine = FlutterEngine(app)
        waiting = MethodChannel(engine.dartExecutor.binaryMessenger, "mail_client/waiting")
        waiting.setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    WaitingJob.schedule(app)
                    result.success(null)
                }
                "room" -> result.success(hasRoom(app))
                else -> result.notImplemented()
            }
        }
        WaitingJob.scheduleNews(app)
        engine.dartExecutor.executeDartEntrypoint(DartEntrypoint.createDefault())
        return engine
    }

    // For all the old mail: a network that does not count bytes, and space.
    private fun hasRoom(app: Context): Boolean {
        val network = app.getSystemService(ConnectivityManager::class.java)
        return !network.isActiveNetworkMetered && app.filesDir.usableSpace > SPARE_BYTES
    }
}
