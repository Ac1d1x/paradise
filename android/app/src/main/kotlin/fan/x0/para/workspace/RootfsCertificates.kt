package fan.x0.para.workspace

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyStore
import java.util.Base64
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

/**
 * Bootstrap HTTPS before apk can install ca-certificates.
 *
 * Alpine's minirootfs already ships a bundle and points `/etc/ssl/cert.pem`
 * at it. Imported or partially patched trees may not, so both paths are
 * checked. BusyBox wget and apk do not always agree on which one they read.
 */
object RootfsCertificates {
    @Synchronized
    fun ensureInstalled(rootfsDir: File) {
        val root = rootfsDir.canonicalFile.toPath()
        val bundle = File(rootfsDir, "etc/ssl/certs/ca-certificates.crt").canonicalFile
        val pem = File(rootfsDir, "etc/ssl/cert.pem")
        require(bundle.toPath().startsWith(root)) { "certificate bundle escapes rootfs" }
        require(pem.canonicalFile.toPath().startsWith(root)) { "certificate PEM escapes rootfs" }
        val bundleReady = bundle.isFile && bundle.length() > 0L
        val pemReady = Files.isSymbolicLink(pem.toPath()) ||
            (pem.isFile && pem.length() > 0L)
        if (bundleReady && pemReady) return

        if (!bundleReady) {
            val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
            factory.init(null as KeyStore?)
            val certificates = factory.trustManagers.filterIsInstance<X509TrustManager>()
                .flatMap { it.acceptedIssuers.toList() }
            check(certificates.isNotEmpty()) { "system trust store has no CA certificates" }
            val encoder = Base64.getMimeEncoder(64, byteArrayOf(10))
            val contents = certificates.joinToString("") {
                "-----BEGIN CERTIFICATE-----\n" + encoder.encodeToString(it.encoded) +
                    "\n-----END CERTIFICATE-----\n"
            }
            bundle.parentFile!!.mkdirs()
            val temporary = Files.createTempFile(bundle.parentFile!!.toPath(), ".paradise-ca-", ".tmp")
            try {
                temporary.toFile().writeText(contents, Charsets.US_ASCII)
                check(temporary.toFile().setReadable(true, false)) { "cannot make CA bundle readable" }
                Files.move(temporary, bundle.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
            } finally {
                Files.deleteIfExists(temporary)
            }
        }

        if (!pemReady) {
            pem.parentFile?.mkdirs()
            try {
                Files.createSymbolicLink(pem.toPath(), File("certs/ca-certificates.crt").toPath())
            } catch (_: Exception) {
                // Some Android filesystems refuse symlink creation. A second
                // copy is harmless and keeps both TLS callers working.
                pem.writeText(bundle.readText(), Charsets.US_ASCII)
            }
        }
    }
}
