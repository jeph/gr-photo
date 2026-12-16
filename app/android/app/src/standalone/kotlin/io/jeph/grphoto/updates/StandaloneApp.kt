package io.jeph.grphoto.updates

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.edit
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.jeph.grphoto.ActivityChannels
import io.jeph.grphoto.MainActivity
import io.jeph.grphoto.R
import java.io.File

private const val OPEN = "io.jeph.grphoto.OPEN_UPDATES"
private const val CHANNEL = "updates"

class ApkProvider : FileProvider()

/** Only the standalone manifest selects this application. The job may run
 * without a Flutter engine, including after a restart. */
class StandaloneApp : Application(), ActivityChannels {
    private var activity: MainActivity? = null
    private var channel: MethodChannel? = null
    private var open = false
    internal val updates by lazy { Updates(this) { channel?.invokeMethod("changed", null) } }

    override fun attach(activity: MainActivity, messenger: BinaryMessenger) {
        channel?.setMethodCallHandler(null)
        this.activity = activity
        channel = MethodChannel(messenger, "io.jeph.grphoto/updates").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "resume" -> updates.resume(call.argument<String>("title")!!, call.argument<String>("message")!!)
                    "status" -> Unit
                    "seen" -> {
                        open = false
                        updates.seen()
                    }
                    "configure" -> updates.configure(call.argument<Boolean>("checks")!!, call.argument<Boolean>("downloads")!!)
                    "check" -> updates.check()
                    "download" -> updates.download()
                    "install" -> updates.install { install(activity, it) }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(updates.status() + ("open" to open))
            }
        }
        receive(activity.intent)
    }

    override fun receive(intent: Intent) {
        if (intent.action != OPEN) return
        intent.action = null
        open = true
        channel?.invokeMethod("changed", null)
    }

    override fun detach(activity: MainActivity) {
        if (this.activity !== activity) return
        this.activity = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun install(owner: MainActivity, file: File) {
        if (activity !== owner || !owner.hasWindowFocus()) {
            updates.report("INSTALL")
            return
        }
        try {
            if (!packageManager.canRequestPackageInstalls()) {
                updates.report("PERMISSION")
                owner.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
            owner.startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
        } catch (_: ActivityNotFoundException) {
            updates.report("INSTALL")
        } catch (_: SecurityException) {
            updates.report("INSTALL")
        }
    }
}

/** Reuse the permission the user may have granted for photo transfers.
 * Flutter also announces unseen releases in the app, even without it. */
internal class UpdateNotice(private val context: Context, private val prefs: SharedPreferences) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    fun cancel() = manager.cancel(CHANNEL, 1)

    fun show(release: Release) {
        if (prefs.getInt("seen", 0) >= release.code || prefs.getInt("notified", 0) >= release.code) return
        if (!manager.areNotificationsEnabled()) return
        val title = prefs.getString("title", null) ?: return
        val message = prefs.getString("message", null) ?: return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).setAction(OPEN), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_download)
            .setContentTitle(message.replace("{version}", release.version))
            .setContentText(title)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        manager.notify(CHANNEL, 1, notification)
        prefs.edit { putInt("notified", release.code) }
    }
}
