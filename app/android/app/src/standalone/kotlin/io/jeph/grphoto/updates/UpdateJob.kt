package io.jeph.grphoto.updates

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import java.util.concurrent.TimeUnit

internal const val CHECK = 2401
internal const val DOWNLOAD = 2402
internal val day = TimeUnit.DAYS.toMillis(1)

/** The small release query can use mobile data. The APK waits for Wi-Fi. */
internal class UpdateSchedule(context: Context) {
    private val scheduler = context.getSystemService(JobScheduler::class.java)
    private val service = ComponentName(context, UpdateJob::class.java)

    fun sync(checks: Boolean, pendingDownload: Boolean) {
        schedule(CHECK, checks) {
            setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            setPeriodic(day)
        }
        schedule(DOWNLOAD, checks && pendingDownload) {
            setRequiredNetwork(
                NetworkRequest.Builder()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                    .build(),
            )
        }
    }

    private fun schedule(id: Int, enabled: Boolean, configure: JobInfo.Builder.() -> Unit) {
        val scheduled = scheduler.getPendingJob(id) != null
        if (enabled == scheduled) return
        if (!enabled) {
            scheduler.cancel(id)
            return
        }
        scheduler.schedule(JobInfo.Builder(id, service).setPersisted(true).apply(configure).build())
    }
}

class UpdateJob : JobService() {
    private val updates get() = (application as StandaloneApp).updates

    override fun onStartJob(params: JobParameters): Boolean =
        updates.start(params) { retry -> jobFinished(params, retry) }

    override fun onStopJob(params: JobParameters): Boolean = updates.stop(params.jobId)
}
