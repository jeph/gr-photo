package io.jeph.grphoto.updates

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InterruptedIOException
import java.net.URI
import org.json.JSONArray
import org.json.JSONObject
import org.testng.Assert.assertEquals
import org.testng.Assert.assertNull
import org.testng.Assert.assertThrows
import org.testng.Assert.assertTrue
import org.testng.annotations.Test

class ReleaseClientTest {
    private val digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" // SHA-256 of abc
    private val release = Release(10, 3, digest)
    private val url = "https://github.com/jeph/gr-photo/releases/download/v0.0.10/gr-photo-v0.0.10.apk"

    private fun apk() = JSONObject()
        .put("name", "gr-photo-v0.0.10.apk")
        .put("browser_download_url", url)
        .put("state", "uploaded")
        .put("size", 3)
        .put("digest", "sha256:$digest")

    private fun metadata(asset: JSONObject = apk()) = JSONObject()
        .put("tag_name", "v0.0.10")
        .put("draft", false)
        .put("prerelease", false)
        .put("assets", JSONArray().put(asset))

    private fun check(json: JSONObject, installed: Int = 9) = readLatestRelease(json.toString().byteInputStream(), installed)

    @Test
    fun selectsThePublishedUniversalApkAndComparesVersionCodesNumerically() {
        val assets = JSONArray()
            .put(JSONObject().put("name", "gr-photo-v0.0.10-mapping.txt.gz"))
            .put(apk().put("name", "other.apk"))
            .put(apk())
            .put(JSONObject().put("name", "SHA256SUMS"))
        val json = metadata().put("assets", assets)
        assertEquals(check(json), release)
        assertNull(check(json, 10))
        assertNull(check(json, 11))
    }

    @Test
    fun badMetadataCannotBeReportedAsUpToDate() {
        for (text in listOf("{", "[]", "${metadata()} false", " ".repeat(1024 * 1024) + metadata())) {
            assertThrows(IOException::class.java) { readLatestRelease(text.byteInputStream(), 10) }
        }
        val invalidUtf8 = metadata().put("body", "#").toString().encodeToByteArray()
        invalidUtf8[invalidUtf8.indexOf('#'.code.toByte())] = -1
        assertThrows(IOException::class.java) { readLatestRelease(invalidUtf8.inputStream(), 10) }
        for (flag in listOf("draft", "prerelease")) {
            assertThrows(IOException::class.java) { check(metadata().put(flag, true)) }
            assertThrows(IOException::class.java) { check(metadata().put(flag, "false")) }
        }
        for (tag in listOf("0.0.10", "v0.1.10", "v0.0.010", "v0.0.10-beta", "v0.0.2147483648", "v0.0.11")) {
            assertThrows(IOException::class.java) { check(metadata().put("tag_name", tag)) }
        }
        for (assets in listOf(JSONArray(), JSONArray().put(apk()).put(apk()))) {
            assertThrows(IOException::class.java) { check(metadata().put("assets", assets)) }
        }
    }

    @Test
    fun requiresTheExactRepositoryAssetAndBoundedIntegralSizeAndDigest() {
        for (other in listOf(url.replace("https:", "http:"), url.replace("jeph/", "another/"), "$url?x=1")) {
            assertThrows(IOException::class.java) { check(metadata(apk().put("browser_download_url", other))) }
        }
        assertThrows(IOException::class.java) { check(metadata(apk().put("state", "starter"))) }
        for (bad in listOf(0, -1, 3.5, "3", 512L * 1024 * 1024 + 1, Long.MAX_VALUE)) {
            assertThrows(IOException::class.java) { check(metadata(apk().put("size", bad))) }
        }
        for (bad in listOf(JSONObject.NULL, digest, "sha1:$digest", "sha256:${digest.drop(1)}", "sha256:${"z".repeat(64)}")) {
            assertThrows(IOException::class.java) { check(metadata(apk().put("digest", bad))) }
        }
    }

    @Test
    fun followsOnlyHttpsRedirectsToGithubAssetServers() {
        val start = URI(url)
        val host = "release-assets.githubusercontent.com"
        val asset = URI("https://$host/download/1?value=a%2Bb")
        assertEquals(assetRedirect(start, asset.toString()), asset)
        assertEquals(assetRedirect(asset, "//objects.githubusercontent.com/2"), URI("https://objects.githubusercontent.com/2"))
        val invalid = listOf(
            null, "bad url", "http://$host/a", "https://$host.example.com/a", "https://example.com@$host/a",
            "https://$host@example.com/a", "https://$host:8080/a", "//example.com/a", "https://github.com/other/repo",
        )
        for (location in invalid) {
            assertThrows(IOException::class.java) { assetRedirect(asset, location) }
        }
    }

    @Test
    fun checksBothTheDownloadedBytesAndTheCachedCopy() {
        val target = ByteArrayOutputStream()
        release.verifyBytes("abc".byteInputStream(), target)
        assertEquals(target.toString("UTF-8"), "abc")
        release.verifyBytes(target.toByteArray().inputStream())
        assertThrows(SecurityException::class.java) { release.verifyBytes("abd".byteInputStream()) }
        assertThrows(SecurityException::class.java) { release.verifyBytes("ab".byteInputStream()) }
        assertThrows(SecurityException::class.java) { release.copy(size = 4).verifyBytes("abc".byteInputStream()) }
        val oversized = ByteArrayOutputStream()
        assertThrows(SecurityException::class.java) { release.verifyBytes("abcd".byteInputStream(), oversized) }
        assertTrue(oversized.size() <= release.size)
    }

    @Test
    fun cancellationFromProgressAbortsTheTransfer() {
        val bytes = ByteArray(256 * 1024)
        val target = ByteArrayOutputStream()
        assertThrows(InterruptedIOException::class.java) {
            release.copy(size = bytes.size.toLong()).verifyBytes(bytes.inputStream(), target) { percent ->
                assertTrue(percent in 1..99)
                throw InterruptedIOException()
            }
        }
        assertTrue(target.size() in 1 until bytes.size)
    }

    private fun identity(
        name: String = "io.jeph.grphoto",
        code: Long = 10,
        version: String? = "0.0.$code",
        signers: Array<String>? = arrayOf("release"),
    ) = ApkIdentity(name, code, version, signers)

    @Test
    fun refusesWrongPackageVersionOrDowngradeEvenWhenSignedByTheReleaseKey() {
        val installed = identity(code = 9)
        identity().verifyUpdateOf(installed, release)
        val wrong = listOf(
            identity(name = "io.jeph.grphoto.dev"), identity(code = 11, version = "0.0.10"),
            identity(code = (1L shl 32) + 10, version = "0.0.10"), identity(version = "0.0.11"), identity(version = null),
        )
        for (apk in wrong) {
            assertThrows(SecurityException::class.java) { apk.verifyUpdateOf(installed, release) }
        }
        for (code in listOf(10L, 11L)) {
            assertThrows(SecurityException::class.java) { identity().verifyUpdateOf(identity(code = code), release) }
        }
    }

    @Test
    fun bothPackagesMustHaveExactlyTheSameSingleSigner() {
        for (signers in listOf(null, emptyArray<String>(), arrayOf("debug"), arrayOf("release", "other"))) {
            val apk = identity(signers = signers)
            assertThrows(SecurityException::class.java) { apk.verifyUpdateOf(identity(code = 9), release) }
            val installed = identity(code = 9, signers = signers)
            assertThrows(SecurityException::class.java) { identity().verifyUpdateOf(installed, release) }
            if (signers?.size != 1) {
                assertThrows(SecurityException::class.java) { apk.verifyUpdateOf(installed, release) }
            }
        }
    }
}
