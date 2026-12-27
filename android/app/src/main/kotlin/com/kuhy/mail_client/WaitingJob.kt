package com.kuhy.mail_client

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import io.flutter.plugin.common.MethodChannel

/**
 * Works while the app is closed: makes the changes that wait for a connection,
 * and brings new and old mail to the phone now and then.
 */
class WaitingJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        MailEngine.get(this)
        val answer = object : MethodChannel.Result {
            // Android tries again later when something is left.
            override fun success(left: Any?) = jobFinished(params, left == true)

            override fun error(code: String, message: String?, details: Any?) =
                jobFinished(params, true)

            override fun notImplemented() = jobFinished(params, true)
        }
        val work = if (params.jobId == NEWS) "collect" else "finish"
        MailEngine.waiting.invokeMethod(work, null, answer)
        return true
    }

    // Android ends a job after some minutes; the next one goes on from there.
    override fun onStopJob(params: JobParameters) = true

    companion object {
        private const val ID = 1
        private const val NEWS = 2
        private const val EVERY_MILLIS = 30 * 60 * 1000L

        /** Runs the job as soon as there is a connection, also after a restart. */
        fun schedule(context: Context) = schedule(context, ID) {}

        /** Runs the job about twice an hour, from now on. */
        fun scheduleNews(context: Context) = schedule(context, NEWS) { setPeriodic(EVERY_MILLIS) }

        private fun schedule(context: Context, id: Int, more: JobInfo.Builder.() -> Unit) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            // Scheduling it anew would stop the one that runs.
            if (scheduler.getPendingJob(id) != null) return
            val job = JobInfo.Builder(id, ComponentName(context, WaitingJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .apply(more)
                .build()
            scheduler.schedule(job)
        }
    }
}
