package io.jeph.grphoto

import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger

/** Optional channels contributed by the distribution's application. */
internal interface ActivityChannels {
    fun attach(activity: MainActivity, messenger: BinaryMessenger)
    fun detach(activity: MainActivity)
    fun receive(intent: Intent)
}

/**
 * The app's screen. It shows the UI of the app's one Flutter engine
 * ([AppEngine]), which may outlive this activity (a geotagging run is
 * held) and so may be running already when the user opens the app again.
 * The channels that need an activity live as long as it is attached.
 */
class MainActivity : FlutterActivity() {
    private var media: MediaChannel? = null
    private var downloads: DownloadChannel? = null
    private var cameraWifi: CameraWifiChannel? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        AppEngine.obtain(context, flutterEngineFlags.toTypedArray())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppEngine.attached(this)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        media = MediaChannel(this, messenger)
        downloads = DownloadChannel(this, messenger)
        cameraWifi = CameraWifiChannel(applicationContext, messenger)
        (application as? ActivityChannels)?.attach(this, messenger)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        (application as? ActivityChannels)?.receive(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        media?.dispose()
        media = null
        downloads?.dispose()
        downloads = null
        cameraWifi?.dispose()
        cameraWifi = null
        (application as? ActivityChannels)?.detach(this)
        AppEngine.detached(this)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (media?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        super.onDestroy()
        // Finished for good (swiped away, or the back button at the first
        // screen), not destroyed by Android to be created again.
        if (isFinishing) AppEngine.releaseIfUnused()
    }
}
