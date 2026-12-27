package com.kuhy.mail_client

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import io.flutter.plugin.common.MethodChannel

/** Makes the changes that wait for a connection, also while the app is closed. */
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
        MailEngine.waiting.invokeMethod("finish", null, answer)
        return true
    }

    override fun onStopJob(params: JobParameters) = true

    companion object {
        private const val ID = 1

        /** Runs the job as soon as there is a connection, also after a restart. */
        fun schedule(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            // Scheduling it anew would stop the one that runs.
            if (scheduler.getPendingJob(ID) != null) return
            val job = JobInfo.Builder(ID, ComponentName(context, WaitingJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .build()
            scheduler.schedule(job)
        }
    }
}
