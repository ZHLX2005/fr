package io.github.xiaodouzi.fr.native.appgate

import android.content.Context
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.BasicConstraints
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.asn1.x509.ExtendedKeyUsage
import org.bouncycastle.asn1.x509.GeneralName
import org.bouncycastle.asn1.x509.GeneralNames
import org.bouncycastle.asn1.x509.KeyPurposeId
import org.bouncycastle.asn1.x509.KeyUsage
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.jce.provider.BouncyCastleProvider
import org.bouncycastle.openssl.jcajce.JcaPEMWriter
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.File
import java.io.StringWriter
import java.math.BigInteger
import java.net.InetAddress
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.SecureRandom
import java.security.Security
import java.security.cert.X509Certificate
import java.util.Date
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext

/**
 * APPGate 进程内证书中心：一个 Root CA + 按主机名缓存的叶子证书。
 *
 * Root 私钥保存在应用私有目录的 PKCS#12 中，永不导出；只导出 PEM 公钥证书。
 * 这是个人调试工具，不是系统级 CA：用户证书不会默认被现代 Android 应用信任。
 * 叶子证书使用 IP SAN（直连 IP）或 DNS SAN（SNI），避免只设置 CN 的兼容性问题。
 */
class AppGateCertificateAuthority private constructor(private val context: Context) {
    private val lock = Any()
    private val leafContexts = LinkedHashMap<String, SSLContext>()
    private val random = SecureRandom()

    @Volatile
    private var rootCertificate: X509Certificate? = null

    @Volatile
    private var rootKey: java.security.PrivateKey? = null

    fun ensureCreated() {
        synchronized(lock) {
            if (rootCertificate != null && rootKey != null) return
            if (Security.getProvider(BouncyCastleProvider.PROVIDER_NAME) == null) {
                Security.addProvider(BouncyCastleProvider())
            }
            val file = File(context.filesDir, KEYSTORE_FILE)
            if (file.exists()) {
                runCatching { load(file) }.onFailure {
                    // 不静默轮换：用户可能已安装旧 CA，必须明确告知并允许重新生成。
                    throw IllegalStateException("CA 文件损坏，请先备份后清除 APPGate 数据重新生成", it)
                }
            } else {
                create(file)
            }
        }
    }

    fun rootPem(): String = synchronized(lock) {
        ensureCreated()
        StringWriter().also { writer ->
            JcaPEMWriter(writer).use { it.writeObject(requireNotNull(rootCertificate)) }
        }.toString()
    }

    /** Root CA 的 DER 编码（KeyChain 安装意图用；PEM 供文件导出/分享）。 */
    fun rootDer(): ByteArray = synchronized(lock) {
        ensureCreated()
        requireNotNull(rootCertificate).encoded
    }

    fun fingerprintSha256(): String = synchronized(lock) {
        ensureCreated()
        val digest = java.security.MessageDigest.getInstance("SHA-256")
            .digest(requireNotNull(rootCertificate).encoded)
        val hex = digest.joinToString("") { "%02X".format(it) }
        return hex.chunked(2).joinToString(":")
    }

    fun sslContextFor(host: String): SSLContext = synchronized(lock) {
        ensureCreated()
        val normalized = host.removeSuffix(".").lowercase()
        leafContexts[normalized]?.let { return it }
        if (leafContexts.size >= MAX_LEAF_CERTS) {
            val oldest = leafContexts.keys.first()
            leafContexts.remove(oldest)
        }
        val keyPair = newRsaKeyPair()
        val now = System.currentTimeMillis()
        val name = X500Name("CN=$normalized, OU=APPGate Local MITM, O=APPGate")
        val sanType = if (normalized.matches(Regex("[0-9a-fA-F:.]+"))) {
            GeneralName.iPAddress
        } else {
            GeneralName.dNSName
        }
        val builder = JcaX509v3CertificateBuilder(
            requireNotNull(rootCertificate),
            serialNumber(),
            Date(now - FIVE_MINUTES),
            Date(now + LEAF_VALIDITY_MS),
            name,
            keyPair.public,
        )
            .addExtension(Extension.basicConstraints, true, BasicConstraints(false))
            .addExtension(Extension.keyUsage, true, KeyUsage(KeyUsage.digitalSignature or KeyUsage.keyEncipherment))
            .addExtension(Extension.extendedKeyUsage, false, ExtendedKeyUsage(KeyPurposeId.id_kp_serverAuth))
            .addExtension(
                Extension.subjectAlternativeName,
                false,
                GeneralNames(GeneralName(sanType, normalized)),
            )
        val signer = JcaContentSignerBuilder("SHA256withRSA").build(requireNotNull(rootKey))
        val chain = arrayOf<java.security.cert.Certificate>(
            JcaX509CertificateConverter().getCertificate(builder.build(signer)),
            requireNotNull(rootCertificate),
        )
        val keyStore = KeyStore.getInstance("PKCS12").apply {
            load(null, null)
            setKeyEntry("leaf", keyPair.private, CharArray(0), chain)
        }
        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply {
            init(keyStore, CharArray(0))
        }
        val ssl = SSLContext.getInstance("TLS").apply { init(kmf.keyManagers, null, random) }
        leafContexts[normalized] = ssl
        ssl
    }

    /** 在已完成 CONNECT 的纯 TCP socket 上建立 HTTPS 客户端隧道，保留系统 CA 与主机名校验。 */
    fun sslSocketOver(plain: java.net.Socket, host: String): javax.net.ssl.SSLSocket {
        val factory = javax.net.ssl.SSLSocketFactory.getDefault() as javax.net.ssl.SSLSocketFactory
        // 默认工厂会按 host 自动设置 SNI；这里补上 HTTPS 主机名校验（含通配符规则）。
        val socket = factory.createSocket(plain, host, plain.port, true) as javax.net.ssl.SSLSocket
        socket.enabledProtocols = arrayOf("TLSv1.2", "TLSv1.3")
        socket.sslParameters = socket.sslParameters.apply {
            endpointIdentificationAlgorithm = "HTTPS"
        }
        socket.startHandshake()
        return socket
    }

    private fun create(file: File) {
        val rootPair = newRsaKeyPair()
        val now = System.currentTimeMillis()
        val subject = X500Name("CN=APPGate Local Root CA, OU=APPGate, O=Local Debugging")
        val holder = JcaX509v3CertificateBuilder(
            subject,
            serialNumber(),
            Date(now - FIVE_MINUTES),
            Date(now + ROOT_VALIDITY_MS),
            subject,
            rootPair.public,
        )
            .addExtension(Extension.basicConstraints, true, BasicConstraints(true))
            .addExtension(Extension.keyUsage, true, KeyUsage(KeyUsage.keyCertSign or KeyUsage.cRLSign))
            .build(JcaContentSignerBuilder("SHA256withRSA").build(rootPair.private))
        val cert = JcaX509CertificateConverter().getCertificate(holder)
        rootKey = rootPair.private
        rootCertificate = cert
        writeKeyStore(file, rootPair.private, cert)
    }

    private fun writeKeyStore(file: File, key: java.security.PrivateKey, cert: X509Certificate) {
        val tmp = File(file.parentFile, "$KEYSTORE_FILE.tmp")
        val keyStore = KeyStore.getInstance("PKCS12").apply {
            load(null, null)
            setKeyEntry(ROOT_ALIAS, key, CharArray(0), arrayOf(cert))
        }
        tmp.outputStream().use { keyStore.store(it, CharArray(0)) }
        if (!tmp.renameTo(file)) {
            tmp.copyTo(file, overwrite = true)
            tmp.delete()
        }
    }

    private fun load(file: File) {
        val keyStore = KeyStore.getInstance("PKCS12").apply { file.inputStream().use { load(it, CharArray(0)) } }
        rootKey = keyStore.getKey(ROOT_ALIAS, CharArray(0)) as java.security.PrivateKey
        rootCertificate = keyStore.getCertificate(ROOT_ALIAS) as X509Certificate
        require(rootCertificate!!.basicConstraints >= 0) { "CA basicConstraints 无效" }
    }

    private fun newRsaKeyPair() = KeyPairGenerator.getInstance("RSA").apply {
        initialize(2048, random)
    }.generateKeyPair()

    private fun serialNumber() = BigInteger(128, random).setBit(127).abs().let {
        if (it.signum() == 0) BigInteger.ONE else it
    }

    companion object {
        private const val KEYSTORE_FILE = "appgate_ca.p12"
        private const val ROOT_ALIAS = "appgate-root"
        private const val MAX_LEAF_CERTS = 64
        private const val FIVE_MINUTES = 5 * 60 * 1000L
        private const val LEAF_VALIDITY_MS = 397L * 24 * 60 * 60 * 1000
        private const val ROOT_VALIDITY_MS = 3650L * 24 * 60 * 60 * 1000

        @Volatile
        private var instance: AppGateCertificateAuthority? = null

        fun get(context: Context): AppGateCertificateAuthority = instance ?: synchronized(this) {
            instance ?: AppGateCertificateAuthority(context.applicationContext).also { instance = it }
        }
    }
}
