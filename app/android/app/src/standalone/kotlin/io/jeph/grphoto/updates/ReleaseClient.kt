package io.jeph.grphoto.updates

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Network
import android.os.Build
import io.jeph.grphoto.BuildConfig
import java.io.File
import java.io.IOException
import java.net.URI
import javax.net.ssl.HttpsURLConnection

private val latestRelease = URI("https://api.github.com/repos/jeph/gr-photo/releases/latest")
private val assetHosts = setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com")
private const val MAX_REDIRECTS = 5

/** Blocking. Open even redirected requests on the selected network, as the process may be on camera Wi-Fi. */
internal class ReleaseClient(context: Context) {
    private val packages = context.packageManager
    private val packageName = context.packageName

    fun latest(network: Network): Release? = network.fetch(latestRelease) { connection ->
        connection.inputStream.use { readLatestRelease(it, BuildConfig.VERSION_CODE) }
    }

    fun download(network: Network, release: Release, destination: File, progress: (Int) -> Unit) {
        progress(0)
        network.fetch(apkUrl(release.code)) { connection ->
            val length = connection.contentLengthLong
            if (length != -1L && length != release.size) throw SecurityException("Unexpected APK length")
            connection.inputStream.use { input ->
                destination.outputStream().use { output -> release.verifyBytes(input, output, progress) }
            }
        }
        verifyPackage(release, destination)
        progress(100)
    }

    fun verify(release: Release, file: File) {
        if (!file.isFile || file.length() != release.size) throw SecurityException("Missing or incomplete APK")
        file.inputStream().use { release.verifyBytes(it) }
        verifyPackage(release, file)
    }

    private fun verifyPackage(release: Release, file: File) {
        val installed: PackageInfo
        val apk: PackageInfo?
        val flags = PackageManager.GET_SIGNING_CERTIFICATES
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val options = PackageManager.PackageInfoFlags.of(flags.toLong())
                installed = packages.getPackageInfo(packageName, options)
                apk = packages.getPackageArchiveInfo(file.path, options)
            } else {
                // Android 12 has only the overloads that take int flags.
                @Suppress("DEPRECATION")
                installed = packages.getPackageInfo(packageName, flags)
                @Suppress("DEPRECATION")
                apk = packages.getPackageArchiveInfo(file.path, flags)
            }
        } catch (e: PackageManager.NameNotFoundException) {
            throw SecurityException("Cannot check the installed app's certificate", e)
        }
        if (apk == null) throw SecurityException("Invalid APK")
        apk.identity().verifyUpdateOf(installed.identity(), release)
    }

    private fun PackageInfo.identity() = ApkIdentity(
        this.packageName, longVersionCode, versionName, signingInfo?.apkContentsSigners,
    )
}

private inline fun <T> Network.fetch(url: URI, read: (HttpsURLConnection) -> T): T {
    var target = url
    repeat(MAX_REDIRECTS + 1) {
        val connection = openConnection(target.toURL()) as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            connection.setRequestProperty("User-Agent", "GR-Photo")
            connection.setRequestProperty("Accept-Encoding", "identity")
            when (val status = connection.responseCode) {
                200 -> return read(connection)
                301, 302, 303, 307, 308 -> {
                    if (url == latestRelease) throw IOException("Unexpected release API redirect")
                    target = assetRedirect(target, connection.getHeaderField("Location"))
                }
                else -> throw IOException("GitHub returned HTTP $status")
            }
        } finally {
            connection.disconnect()
        }
    }
    throw IOException("Too many GitHub redirects")
}

/** GitHub redirects the fixed download URL to a short-lived, signed URL on its asset service. */
internal fun assetRedirect(from: URI, location: String?): URI {
    if (location == null) throw IOException("Missing GitHub redirect URL")
    val target = try {
        from.resolve(location)
    } catch (e: IllegalArgumentException) {
        throw IOException("Malformed GitHub redirect URL", e)
    }
    // Match the entire authority to exclude credentials, extra subdomains and nonstandard ports.
    if (target.scheme != "https" || target.rawAuthority !in assetHosts || target.rawFragment != null) {
        throw IOException("Unexpected GitHub asset host")
    }
    return target
}
