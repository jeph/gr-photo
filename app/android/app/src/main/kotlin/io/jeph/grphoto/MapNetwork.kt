package io.jeph.grphoto

import android.content.Context
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.net.Socket
import java.net.SocketException
import java.net.UnknownHostException
import javax.net.SocketFactory
import okhttp3.Cache
import okhttp3.CacheControl
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Dispatcher
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/**
 * `io.jeph.grphoto/map`: fetches what the map draws over the phone's
 * internet connection.
 *
 * While GR Photo is on a camera's Wi-Fi its whole process is bound to that
 * network (`WifiChannel` in gr_camera), which leads to the camera and
 * nowhere else, so MapLibre's own requests for its tiles would go there and
 * fail. Dart therefore answers them itself, with what `fetch` gets here: its
 * client opens every connection and looks every name up on the phone's
 * default network instead: mobile data, or a Wi-Fi the phone keeps beside
 * the camera's. A socket made by a network's own factory is on that network
 * whatever the process is bound to. Android does not make the camera's
 * network the default one, as GR Photo asks for it without internet. With
 * no default network a request fails at once, and what was kept of the map
 * is all there is.
 */
object MapNetwork {
    /** So that a map's tiles load side by side. */
    private const val REQUESTS_PER_HOST = 20

    /** MapLibre keeps nothing it did not fetch itself; the privacy policy names this size. */
    private const val CACHE_BYTES = 50L * 1024 * 1024

    private val main = Handler(Looper.getMainLooper())

    private var client: OkHttpClient? = null

    /** The channel on [messenger], which answers as long as its engine lives. */
    fun register(context: Context, messenger: BinaryMessenger): MethodChannel {
        val channel = MethodChannel(messenger, "io.jeph.grphoto/map")
        channel.setMethodCallHandler { call, result ->
            if (call.method == "fetch") {
                val request = Request.Builder()
                    .url(call.argument<String>("url")!!)
                    .header("User-Agent", call.argument<String>("userAgent")!!)
                    .build()
                fetch(context.applicationContext, request, result)
            } else {
                result.notImplemented()
            }
        }
        return channel
    }

    /**
     * Answers [result] with the bytes [request] gets, or null when the server has none there. When
     * that fails, the copy kept from before is as good, however old: the list of tiles expires
     * within the hour, and without it the tiles kept for years are not drawn either. Without a
     * copy the error is `connection`, or `http` with the status as its details.
     */
    private fun fetch(context: Context, request: Request, result: MethodChannel.Result) {
        val client = client ?: newClient(context).also { client = it }
        client.newCall(request).enqueue(
            Fetched(result) { failure ->
                val kept = request.newBuilder().cacheControl(CacheControl.FORCE_CACHE).build()
                client.newCall(kept).enqueue(
                    Fetched(result) {
                        main.post { result.error(failure.code, failure.message, failure.status) }
                    },
                )
            },
        )
    }

    private class Failure(val code: String, val message: String, val status: Int? = null)

    /** Answers [result] unless the call failed, which [onFailed] hears of on OkHttp's thread. */
    private class Fetched(
        private val result: MethodChannel.Result,
        private val onFailed: (Failure) -> Unit,
    ) : Callback {
        override fun onFailure(call: Call, e: IOException) =
            onFailed(Failure("connection", e.toString()))

        override fun onResponse(call: Call, response: Response) {
            val bytes = try {
                response.use {
                    if (!it.isSuccessful && it.code != HTTP_NOT_FOUND) {
                        return onFailed(Failure("http", "HTTP ${it.code}", it.code))
                    }
                    if (it.isSuccessful) it.body.bytes() else null
                }
            } catch (e: IOException) {
                return onFailure(call, e)
            }
            main.post { result.success(bytes) }
        }
    }

    private fun newClient(context: Context): OkHttpClient {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        return OkHttpClient.Builder()
            .cache(Cache(File(context.cacheDir, "map"), CACHE_BYTES))
            .dispatcher(Dispatcher().apply { maxRequestsPerHost = REQUESTS_PER_HOST })
            .socketFactory(DefaultNetworkSockets(connectivity))
            .dns { host ->
                val network = connectivity.activeNetwork ?: throw UnknownHostException(NO_INTERNET)
                network.getAllByName(host).toList()
            }
            .build()
    }
}

private const val HTTP_NOT_FOUND = 404
private const val NO_INTERNET = "The phone has no internet connection"

/** Sockets on the phone's default network as it is when each is made. */
private class DefaultNetworkSockets(private val connectivity: ConnectivityManager) : SocketFactory() {
    private val current: SocketFactory
        get() = connectivity.activeNetwork?.socketFactory ?: throw SocketException(NO_INTERNET)

    override fun createSocket(): Socket = current.createSocket()

    override fun createSocket(host: String, port: Int): Socket = current.createSocket(host, port)

    override fun createSocket(host: String, port: Int, localHost: InetAddress, localPort: Int): Socket =
        current.createSocket(host, port, localHost, localPort)

    override fun createSocket(host: InetAddress, port: Int): Socket = current.createSocket(host, port)

    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress, localPort: Int): Socket =
        current.createSocket(address, port, localAddress, localPort)
}
