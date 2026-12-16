package io.jeph.grphoto.updates

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.URI
import java.security.MessageDigest
import org.json.JSONException
import org.json.JSONObject
import org.json.JSONTokener

private const val MAX_METADATA_BYTES = 1024 * 1024
private const val MAX_APK_BYTES = 512L * 1024 * 1024
private val digestPattern = Regex("sha256:[0-9a-f]{64}")

internal data class Release(val code: Int, val size: Long, val sha256: String) {
    val version get() = "0.0.$code"
}

// release.yml publishes one universal APK, alongside checksums and the R8 mapping.
private fun apkName(code: Int) = "gr-photo-v0.0.$code.apk"

internal fun apkUrl(code: Int) = URI("https://github.com/jeph/gr-photo/releases/download/v0.0.$code/${apkName(code)}")

/** A missing or unusable asset is a failed check, not evidence that we're up to date. */
internal fun readLatestRelease(body: InputStream, installedCode: Int): Release? {
    val bytes = ByteArrayOutputStream()
    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
    while (true) {
        val count = body.read(buffer)
        if (count == -1) break
        if (bytes.size() + count > MAX_METADATA_BYTES) throw IOException("Release metadata too large")
        bytes.write(buffer, 0, count)
    }
    try {
        val json = JSONTokener(bytes.toByteArray().decodeToString(throwOnInvalidSequence = true))
        val release = json.nextValue() as? JSONObject ?: throw IOException("Expected a GitHub release")
        if (json.nextClean() != '\u0000' || release.get("draft") != false || release.get("prerelease") != false) {
            throw IOException("Expected a published release")
        }
        val tag = release.getString("tag_name")
        val code = tag.removePrefix("v0.0.").toIntOrNull()
        if (code == null || code <= 0 || tag != "v0.0.$code") throw IOException("Invalid release tag")

        val assets = release.getJSONArray("assets")
        val name = apkName(code)
        var apk: JSONObject? = null
        for (i in 0 until assets.length()) {
            val asset = assets.getJSONObject(i)
            if (asset.get("name") != name) continue
            if (apk != null) throw IOException("Duplicate release APK")
            apk = asset
        }
        if (apk == null || apk.get("state") != "uploaded" || apk.get("browser_download_url") != apkUrl(code).toString()) {
            throw IOException("Missing or invalid release APK")
        }
        // getLong would also accept strings and silently truncate fractions.
        val size = when (val value = apk.get("size")) {
            is Int -> value.toLong()
            is Long -> value
            else -> throw IOException("Invalid APK size")
        }
        val digest = apk.getString("digest")
        if (size !in 1..MAX_APK_BYTES || !digestPattern.matches(digest)) throw IOException("Invalid APK metadata")
        if (code <= installedCode) return null
        return Release(code, size, digest.removePrefix("sha256:"))
    } catch (e: JSONException) {
        throw IOException("Invalid GitHub release", e)
    }
}

/** Hash the bytes while saving them, or read them back for a fresh check before installation. */
internal fun Release.verifyBytes(input: InputStream, output: OutputStream? = null, progress: ((Int) -> Unit)? = null) {
    if (size !in 1..MAX_APK_BYTES) throw SecurityException("Invalid APK size")
    val hash = MessageDigest.getInstance("SHA-256")
    val buffer = ByteArray(64 * 1024)
    var received = 0L
    var percent = 0
    while (true) {
        val count = input.read(buffer)
        if (count == -1) break
        received += count
        if (received > size) throw SecurityException("APK exceeds its published size")
        hash.update(buffer, 0, count)
        output?.write(buffer, 0, count)
        if (progress != null) {
            val current = (received * 100 / size).toInt()
            // The client reports 100 only after Android has also checked the APK.
            if (current > percent && current < 100) {
                percent = current
                progress(current)
            }
        }
    }
    if (received != size || hash.digest().toHexString() != sha256) throw SecurityException("APK integrity check failed")
}

/** Only the current APK signers count. release.yml signs with exactly one certificate. */
internal class ApkIdentity<Signer : Any>(
    private val packageName: String,
    private val code: Long,
    private val version: String?,
    private val signers: Array<out Signer>?,
) {
    fun verifyUpdateOf(installed: ApkIdentity<Signer>, release: Release) {
        if (packageName != installed.packageName || code <= installed.code ||
            code != release.code.toLong() || version != release.version
        ) {
            throw SecurityException("Unexpected APK package or version")
        }
        val signer = signers?.singleOrNull()
        if (signer == null || signer != installed.signers?.singleOrNull()) {
            throw SecurityException("APK signing certificate does not match the installed app")
        }
    }
}
