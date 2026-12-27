package com.kuhy.mail_client

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodChannel

/**
 * The Dart side of the app, once per process, with a screen or without one:
 * two of them could both send the mail that waits.
 */
object MailEngine {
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
        waiting.setMethodCallHandler { _, result ->
            WaitingJob.schedule(app)
            result.success(null)
        }
        engine.dartExecutor.executeDartEntrypoint(DartEntrypoint.createDefault())
        return engine
    }
}
