package io.jeph.grphoto.updates

import android.app.job.JobParameters
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import androidx.core.content.edit
import io.jeph.grphoto.BuildConfig
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.util.concurrent.Executors

private enum class Action { CHECK, DOWNLOAD, VERIFY }

/** The activity and Android jobs share one operation. Only the main thread
 * changes state. The worker owns the partial file until verification passes. */
internal class Updates(context: Context, private val changed: () -> Unit) {
    private val prefs = context.getSharedPreferences("updates", Context.MODE_PRIVATE)
    private val packages = context.packageManager
    private fun canInstall() = packages.canRequestPackageInstalls()
    private val network = context.getSystemService(ConnectivityManager::class.java)
    private val schedule = UpdateSchedule(context)
    private val client = ReleaseClient(context)
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val notice = UpdateNotice(context, prefs)
    private val directory = File(context.cacheDir, "updates")
    private val partial = File(directory, "partial.apk")
    private val ready = File(directory, "ready")
    private val checks get() = prefs.getBoolean("checks", true)
    private val downloads get() = prefs.getBoolean("downloads", true)
    private var release = prefs.getInt("code", 0).takeIf { it > BuildConfig.VERSION_CODE }?.let {
        Release(it, prefs.getLong("size", 0), requireNotNull(prefs.getString("digest", null)))
    }
    private val apk get() = release?.let { File(ready, "${it.sha256}.apk") }
    private val downloaded get() = apk?.isFile == true
    private val pending get() = downloads && release != null && !downloaded
    private var active: Task? = null
    private var percent: Int? = null
    private var error: String? = null
    private val lastCheck get() = prefs.getLong("checked", 0)

    init {
        partial.delete()
        val keep = apk
        ready.listFiles()?.forEach { if (it != keep) it.delete() }
        if (prefs.getInt("installed", 0) != BuildConfig.VERSION_CODE) {
            prefs.edit {
                putInt("installed", BuildConfig.VERSION_CODE)
                remove("checked")
            }
        }
        if (release == null) notice.cancel()
    }

    fun status() = mapOf(
        "checks" to checks,
        "downloads" to downloads,
        "version" to release?.version,
        "size" to release?.size,
        "current" to (lastCheck > 0 && release == null),
        "ready" to downloaded,
        "action" to active?.action?.name,
        "percent" to percent,
        "error" to error,
        "announce" to (checks && (release?.code ?: 0) > prefs.getInt("seen", 0)),
    )

    fun seen() {
        val update = release ?: return
        prefs.edit { putInt("seen", update.code) }
        notice.cancel()
    }

    fun resume(title: String, message: String) {
        prefs.edit {
            putString("title", title)
            putString("message", message)
        }
        if (error == "PERMISSION" && canInstall()) error = null
        schedule.sync(checks, pending)
        if (checks && due() && active == null && network.activeNetwork != null) check(automatic = true)
    }

    private fun due() = System.currentTimeMillis() - lastCheck !in 0L until day

    fun configure(checks: Boolean, downloads: Boolean) {
        prefs.edit {
            putBoolean("checks", checks)
            putBoolean("downloads", downloads)
        }
        if (!checks) notice.cancel()
        val task = active
        if (task != null && task.automatic && (!checks || task.action == Action.DOWNLOAD && !downloads)) {
            task.cancelled = true
        }
        schedule.sync(checks, pending)
        if (checks && due() && active == null) check(automatic = true)
    }

    fun start(job: JobParameters, done: (Boolean) -> Unit): Boolean {
        if (!checks) return false
        // A periodic job can land a little earlier each day. Skip only a
        // recent foreground check, so drift doesn't turn daily into 48 h.
        if (job.jobId == CHECK && System.currentTimeMillis() - lastCheck in 0L until day / 24) return false
        if (job.jobId == DOWNLOAD && !pending) return false
        if (active != null) {
            main.post { done(true) }
            return true
        }
        if (job.jobId == CHECK) check(automatic = true, job, done) else download(job, done)
        return true
    }

    fun stop(id: Int): Boolean {
        val task = active?.takeIf { it.job?.jobId == id } ?: return false
        task.cancelled = true
        return checks && (id == CHECK || pending)
    }

    fun check(automatic: Boolean = false, job: JobParameters? = null, done: ((Boolean) -> Unit)? = null) {
        run(Task(Action.CHECK, automatic, job, done), { client.latest(it.internet()) }) { latest ->
            if (release != latest) {
                apk?.delete()
                notice.cancel()
                release = latest
            }
            prefs.edit {
                putLong("checked", System.currentTimeMillis())
                putInt("code", latest?.code ?: 0)
                putLong("size", latest?.size ?: 0)
                putString("digest", latest?.sha256)
            }
            if (!automatic) seen() else if (latest != null) notice.show(latest)
            schedule.sync(checks, pending)
        }
    }

    fun download(job: JobParameters? = null, done: ((Boolean) -> Unit)? = null) {
        val update = release ?: return
        val destination = apk ?: return
        if (downloaded) return
        run(Task(Action.DOWNLOAD, job != null, job, done), { task ->
            ready.mkdirs()
            val internet = task.internet()
            try {
                client.download(internet, update, partial) { progress ->
                    task.ensureAllowed(internet)
                    main.post {
                        if (!task.cancelled) {
                            percent = progress
                            changed()
                        }
                    }
                }
                task.ensureAllowed(internet)
                if (!partial.renameTo(destination)) throw IOException("Could not stage APK")
            } finally {
                partial.delete()
            }
        }) {
            if (job == null) schedule.sync(checks, pending)
        }
    }

    fun install(open: (File) -> Unit) {
        val update = release ?: return
        val file = apk ?: return
        run(Task(Action.VERIFY), { client.verify(update, file) }) { open(file) }
    }

    fun report(reason: String) {
        error = reason
        changed()
    }

    private fun <T> run(task: Task, work: (Task) -> T, complete: (T) -> Unit) {
        if (active != null) return
        active = task
        error = null
        changed()
        worker.execute {
            try {
                val value = work(task)
                main.post {
                    if (!task.cancelled) complete(value)
                    task.finish()
                }
            } catch (_: IOException) {
                main.post { task.finish(task.action.name, retry = true) }
            } catch (_: SecurityException) {
                main.post { task.finish("INVALID") }
            }
        }
    }

    private inner class Task(
        val action: Action,
        val automatic: Boolean = false,
        val job: JobParameters? = null,
        val done: ((Boolean) -> Unit)? = null,
    ) {
        @Volatile var cancelled = false

        // The process can be bound to a camera. Always open connections on
        // the scheduler's network or the phone's default internet network.
        fun internet(): Network {
            val connection = (if (job == null) network.activeNetwork else job.network)
                ?: throw IOException("No network")
            ensureAllowed(connection)
            return connection
        }

        fun ensureAllowed(connection: Network) {
            if (cancelled) throw InterruptedIOException()
            if (!automatic || action != Action.DOWNLOAD) return
            val caps = network.getNetworkCapabilities(connection)
            if (caps == null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)) {
                throw InterruptedIOException()
            }
        }

        fun finish(failure: String? = null, retry: Boolean = false) {
            active = null
            percent = null
            if (!cancelled) {
                if (failure != null) {
                    if (action == Action.VERIFY) apk?.delete()
                    error = failure
                }
                done?.invoke(retry)
            }
            changed()
        }
    }
}
