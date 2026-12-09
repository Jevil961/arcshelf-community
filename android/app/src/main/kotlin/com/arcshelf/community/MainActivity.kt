package com.arcshelf.community

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import android.view.KeyEvent
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetAddress
import java.net.CookieHandler
import java.net.CookieManager
import java.net.CookiePolicy
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.charset.Charset
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream

/**
 * 原生通道：
 * - arcshelf/native_http：系统 TLS 栈，绕过 CF 对 dart:io 的拦截
 * - arcshelf/security：签名证书指纹 + 验包后安全安装 APK
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val HTTP_CHANNEL = "arcshelf/native_http"
        private const val SECURITY_CHANNEL = "arcshelf/security"
        private const val VOLUME_CHANNEL = "arcshelf/volume_keys"
        private const val DOWNLOAD_CHANNEL = "arcshelf/background_download"
        private const val DEVICE_CONDITIONS_CHANNEL = "arcshelf/device_conditions"
        private const val REQUEST_PICK_APK = 9001
        private const val REQUEST_NOTIFICATIONS = 9002
        private const val MAX_APK_BYTES = 512L * 1024 * 1024
        private const val ENGINE_ID = "arcshelf-main"
        private var ruleScripts: RuleScriptChannel? = null
        private val executor = Executors.newFixedThreadPool(8)
        private val httpDeadlines = ScheduledThreadPoolExecutor(1).apply {
            removeOnCancelPolicy = true
        }
        private val cookieManager: CookieManager by lazy {
            CookieManager().also {
                it.setCookiePolicy(CookiePolicy.ACCEPT_ORIGINAL_SERVER)
                CookieHandler.setDefault(it)
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var captureVolumeKeys = false
    private var volumeChannel: MethodChannel? = null
    private var downloadChannel: MethodChannel? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var sourcePlugins: SourcePluginChannel? = null
    private var featurePlugins: SourcePluginChannel? = null
    private var localBooks: LocalBookChannel? = null
    private var documentStorage: DocumentStorageChannel? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(ENGINE_ID)

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FlutterEngineCache.getInstance().put(ENGINE_ID, flutterEngine)
        cookieManager
        if (ruleScripts == null) ruleScripts = RuleScriptChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        sourcePlugins?.close()
        sourcePlugins = SourcePluginChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        featurePlugins?.close()
        featurePlugins = SourcePluginChannel(this, flutterEngine.dartExecutor.binaryMessenger, true)
        localBooks?.close()
        localBooks = LocalBookChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        documentStorage?.close()
        documentStorage = DocumentStorageChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        BackupScheduler.attach(applicationContext, flutterEngine)

        volumeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VOLUME_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setCapture" -> {
                        captureVolumeKeys = call.argument<Boolean>("enabled") == true
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        downloadChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DOWNLOAD_CHANNEL,
        ).also { channel ->
            DownloadForegroundService.actionListener = { action, taskId ->
                mainHandler.post {
                    val method = when (action) {
                        "pause" -> "pauseDownload"
                        "resume" -> "resumeDownload"
                        else -> "cancelDownload"
                    }
                    channel.invokeMethod(method, mapOf("taskId" to taskId))
                }
            }
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "prepare" -> prepareDownloadNotifications(result)
                    "startOrUpdate" -> {
                        try {
                            DownloadForegroundService.startOrUpdate(
                                context = this,
                                taskId = call.argument<String>("taskId").orEmpty(),
                                title = call.argument<String>("title").orEmpty(),
                                detail = call.argument<String>("detail").orEmpty(),
                                progress = call.argument<Int>("progress") ?: 0,
                                indeterminate =
                                    call.argument<Boolean>("indeterminate") ?: false,
                                activeCount = call.argument<Int>("activeCount") ?: 1,
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error(
                                "FOREGROUND_START_ERROR",
                                e.message ?: e.toString(),
                                null,
                            )
                        }
                    }
                    "stop" -> {
                        try {
                            DownloadForegroundService.stop(
                                context = this,
                                title = call.argument<String>("title").orEmpty(),
                                detail = call.argument<String>("detail").orEmpty(),
                                success = call.argument<Boolean>("success") ?: false,
                                taskId = call.argument<String>("taskId").orEmpty(),
                                paused = call.argument<Boolean>("paused") ?: false,
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error(
                                "FOREGROUND_STOP_ERROR",
                                e.message ?: e.toString(),
                                null,
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HTTP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "encodeQueryComponent" -> {
                        try {
                            val value = call.argument<String>("value") ?: ""
                            val charset = call.argument<String>("charset") ?: "UTF-8"
                            result.success(
                                URLEncoder.encode(value, charset).replace("+", "%20"),
                            )
                        } catch (e: Exception) {
                            result.error("ENCODE_ERROR", e.message ?: e.toString(), null)
                        }
                    }
                    "getString", "getBytes", "request" -> {
                        val url = call.argument<String>("url") ?: ""
                        @Suppress("UNCHECKED_CAST")
                        val headers =
                            call.argument<Map<String, Any?>>("headers")
                                ?.mapValues { it.value?.toString() ?: "" }
                                ?: emptyMap()
                        val timeoutMs = call.argument<Int>("timeoutMs") ?: 25000
                        val method = (call.argument<String>("method")
                            ?: if (call.method == "request") "GET" else "GET")
                            .uppercase()
                        val bodyStr = call.argument<String>("body")
                        val bodyBytes = call.argument<ByteArray>("bodyBytes")
                        val allowedHosts = call.argument<List<*>>("allowedHosts")
                            ?.mapNotNull { it?.toString()?.trim()?.lowercase() }
                            ?.filter { it.isNotEmpty() }
                            ?.toSet()
                            ?: emptySet()
                        val allowLegacyHttp =
                            call.argument<Boolean>("allowLegacyHttp") == true
                        val asBytes = call.method == "getBytes" ||
                            call.argument<Boolean>("asBytes") == true
                        executor.execute {
                            try {
                                val resp = httpRequest(
                                    url = url,
                                    method = method,
                                    headers = headers,
                                    timeoutMs = timeoutMs,
                                    asBytes = asBytes,
                                    body = bodyBytes
                                        ?: bodyStr?.toByteArray(Charsets.UTF_8),
                                    allowedHosts = allowedHosts,
                                    allowLegacyHttp = allowLegacyHttp,
                                    allowPublicHosts = call.argument<Boolean>("allowPublicHosts") == true,
                                )
                                mainHandler.post { result.success(resp) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "HTTP_ERROR",
                                        e.message ?: e.toString(),
                                        null,
                                    )
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SECURITY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getUpdateAbi" -> result.success(
                        if (android.os.Process.is64Bit()) {
                            Build.SUPPORTED_64_BIT_ABIS.firstOrNull()
                        } else {
                            Build.SUPPORTED_32_BIT_ABIS.firstOrNull()
                        }.orEmpty(),
                    )
                    "getSigningCertSha256" -> {
                        try {
                            result.success(signingCertSha256Hex())
                        } catch (e: Exception) {
                            result.error(
                                "CERT_ERROR",
                                e.message ?: e.toString(),
                                null,
                            )
                        }
                    }
                    "canRequestPackageInstalls" -> {
                        result.success(
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                packageManager.canRequestPackageInstalls()
                            } else {
                                true
                            },
                        )
                    }
                    "openInstallPermissionSettings" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                )
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error(
                                "SETTINGS_ERROR",
                                e.message ?: e.toString(),
                                null,
                            )
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (path.isBlank()) {
                            result.error("BAD_PATH", "path 为空", null)
                            return@setMethodCallHandler
                        }
                        installApkFile(File(path)) { error ->
                            if (error == null) {
                                result.success(true)
                            } else {
                                result.error("INSTALL_ERROR", error.message, null)
                            }
                        }
                    }
                    "pickAndInstallApk" -> {
                        try {
                            pickApkAndInstall()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error(
                                "PICK_INSTALL_ERROR",
                                e.message ?: e.toString(),
                                null,
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_CONDITIONS_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method != "getConditions") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                result.success(deviceConditions(call.argument<String>("path").orEmpty()))
            } catch (e: Exception) {
                result.error("DEVICE_CONDITIONS_ERROR", e.message ?: e.toString(), null)
            }
        }
    }

    private fun deviceConditions(requestedPath: String): Map<String, Any> {
        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = connectivity.activeNetwork
        val capabilities = network?.let { connectivity.getNetworkCapabilities(it) }
        val connected = capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        val wifi = capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        val metered = connectivity.isActiveNetworkMetered

        val battery = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val batteryPercent = if (level >= 0 && scale > 0) level * 100 / scale else -1
        val status = battery?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL

        var storage = if (requestedPath.isBlank()) filesDir else File(requestedPath)
        while (!storage.exists() && storage.parentFile != null) storage = storage.parentFile!!
        val availableBytes = StatFs(storage.absolutePath).availableBytes
        return mapOf(
            "connected" to connected,
            "wifi" to wifi,
            "metered" to metered,
            "batteryPercent" to batteryPercent,
            "charging" to charging,
            "availableBytes" to availableBytes,
            "lowRam" to (getSystemService(android.content.Context.ACTIVITY_SERVICE) as android.app.ActivityManager).isLowRamDevice,
        )
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val isVolume = event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
            event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN
        if (captureVolumeKeys && isVolume) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                volumeChannel?.invokeMethod(
                    "volumeKey",
                    if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down",
                )
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onDestroy() {
        featurePlugins?.close()
        sourcePlugins?.close()
        localBooks?.close()
        captureVolumeKeys = false
        pendingNotificationPermissionResult?.success(false)
        pendingNotificationPermissionResult = null
        // Keep the cached engine and its native HTTP/download handlers alive
        // while a user-initiated foreground download outlives the task card.
        super.onDestroy()
    }

    private fun prepareDownloadNotifications(result: MethodChannel.Result) {
        DownloadForegroundService.ensureChannels(this)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (pendingNotificationPermissionResult != null) {
            result.success(false)
            return
        }
        pendingNotificationPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_NOTIFICATIONS,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotificationPermissionResult?.success(granted)
            pendingNotificationPermissionResult = null
        }
    }

    /** 当前安装包签名证书 SHA-256（小写 hex，无冒号）— 防重打包冒充 */
    private fun signingCertSha256Hex(): String {
        @Suppress("DEPRECATION")
        val info = packageManager.getPackageInfo(packageName, signingInfoFlags())
        return actualSigningCertificates(info).singleOrNull()
            ?: throw IllegalStateException("Expected exactly one APK signer")
    }

    @Suppress("DEPRECATION")
    private fun signingInfoFlags(): Int = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        PackageManager.GET_SIGNATURES
    }

    private fun actualSigningCertificates(info: PackageInfo): Set<String> {
        val sigs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo
                ?: throw IllegalStateException("signingInfo null")
            // 只校验当前 APK 的实际签名者。密钥轮换时 history[0] 是旧证书，
            // 若取 history 会把已轮换到正式证书的安装错误识别为 debug 证书。
            signingInfo.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            info.signatures ?: emptyArray()
        }
        return sigs.map { signature ->
            MessageDigest.getInstance("SHA-256").digest(signature.toByteArray())
                .joinToString("") { byte -> "%02x".format(byte) }
        }.toSet()
    }

    /**
     * Flutter verifies the signed update SHA-256; native code independently
     * verifies the package and actual signer for downloads and manually picked APKs.
     * Parsing large archives runs off the UI thread. Android verifies the full APK
     * signature again when the user confirms installation.
     */
    private fun installApkFile(file: File, onComplete: (Exception?) -> Unit = {}) {
        executor.execute {
            val verified = try {
                verifyApkForInstall(file)
            } catch (error: Exception) {
                mainHandler.post { onComplete(error) }
                return@execute
            }
            mainHandler.post {
                try {
                    launchVerifiedApkInstaller(verified)
                    onComplete(null)
                } catch (error: Exception) {
                    onComplete(error)
                }
            }
        }
    }

    private fun verifyApkForInstall(file: File): File {
        val canonical = file.canonicalFile
        val allowedRoots = listOf(cacheDir.canonicalFile, filesDir.canonicalFile)
        require(allowedRoots.any { root ->
            canonical.path.startsWith(root.path + File.separator)
        }) { "安装路径不受信任" }
        require(canonical.isFile && canonical.canRead()) { "APK 不可读" }
        require(canonical.length() in 1024L..MAX_APK_BYTES) { "安装包大小无效或超过 512 MB" }
        @Suppress("DEPRECATION")
        val archive = packageManager.getPackageArchiveInfo(canonical.path, signingInfoFlags())
            ?: throw IllegalArgumentException("文件不是可识别的 Android 安装包")
        ApkInstallPolicy.verify(
            installedPackage = packageName,
            archivePackage = archive.packageName,
            installedSigners = setOf(signingCertSha256Hex()),
            archiveSigners = actualSigningCertificates(archive),
        )
        return canonical
    }

    private fun launchVerifiedApkInstaller(file: File) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            throw IllegalStateException("NEED_INSTALL_PERMISSION")
        }
        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
    }

    /** 弹出系统文件选择器，让用户选已下载的 APK */
    private fun pickApkAndInstall() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            throw IllegalStateException("NEED_INSTALL_PERMISSION")
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/vnd.android.package-archive"
        }
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQUEST_PICK_APK)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (documentStorage?.onActivityResult(requestCode, resultCode, data) == true) return
        if (localBooks?.onActivityResult(requestCode, resultCode, data) == true) return
        if (featurePlugins?.onActivityResult(requestCode, resultCode, data) == true) return
        if (sourcePlugins?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_PICK_APK) {
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                installApkFromUri(data.data!!)
            }
        }
    }

    /** 将 content URI 指向的 APK 复制到缓存目录后调起安装 */
    private fun installApkFromUri(uri: Uri) {
        executor.execute {
            val outFile = File(cacheDir, "arcshelf_user_picked.apk")
            try {
                if (outFile.exists()) outFile.delete()
                contentResolver.openInputStream(uri)?.use { input ->
                    outFile.outputStream().use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var total = 0L
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            total += read
                            require(total <= MAX_APK_BYTES) { "安装包超过 512 MB" }
                            output.write(buffer, 0, read)
                        }
                    }
                } ?: throw IllegalStateException("无法读取所选文件")
                installApkFile(outFile) { error ->
                    if (error != null) {
                        executor.execute { outFile.delete() }
                        Toast.makeText(this, error.message ?: "安装包验证失败", Toast.LENGTH_LONG).show()
                    }
                }
            } catch (e: Exception) {
                outFile.delete()
                mainHandler.post {
                    Toast.makeText(this, e.message ?: "无法读取安装包", Toast.LENGTH_LONG).show()
                }
            }
        }
    }

    /**
     * @return map: status(Int), body(String|ByteArray), finalUrl(String), headers(Map)
     * 支持 GET/HEAD/POST（POST 用于笔趣阁等 form 搜索）
     */
    private fun httpRequest(
        url: String,
        method: String = "GET",
        headers: Map<String, String> = emptyMap(),
        timeoutMs: Int = 25000,
        asBytes: Boolean = false,
        body: ByteArray? = null,
        allowedHosts: Set<String> = emptySet(),
        allowLegacyHttp: Boolean = false,
        allowPublicHosts: Boolean = false,
    ): Map<String, Any?> {
        val upper = method.uppercase()
        if (upper !in setOf("GET", "HEAD", "POST")) {
            throw IllegalArgumentException("Unsupported method: $method")
        }
        var current = url
        var redirects = 0
        var useMethod = upper
        var useBody = body
        var useHeaders = headers
        val budget = NativeHttpPolicy(timeoutMs)
        while (redirects < 6) {
            val target = validateNativeRequestUrl(
                current,
                allowedHosts,
                allowLegacyHttp,
                allowPublicHosts,
            )
            val conn = target.openConnection() as HttpURLConnection
            // Also disconnect writes/headers at the total deadline. Per-read
            // timeouts alone allow a slow endless response to hold a worker.
            val deadlineTask = httpDeadlines.schedule(
                { conn.disconnect() }, budget.remainingTimeoutMs().toLong(), TimeUnit.MILLISECONDS,
            )
            try {
                conn.apply {
                    requestMethod = useMethod
                    connectTimeout = budget.remainingTimeoutMs().coerceAtMost(60000)
                    readTimeout = budget.remainingTimeoutMs()
                    instanceFollowRedirects = false
                    useCaches = false
                    doInput = true
                    setRequestProperty("Accept-Encoding", "gzip")
                    useHeaders.forEach { (k, v) ->
                        if (!k.equals("Accept-Encoding", ignoreCase = true) &&
                            !k.equals("content-length", ignoreCase = true)
                        ) {
                            setRequestProperty(k, v)
                        }
                    }
                    if (useMethod == "POST" && useBody != null) {
                        doOutput = true
                        if (!useHeaders.keys.any { it.equals("Content-Type", ignoreCase = true) }) {
                            setRequestProperty(
                                "Content-Type",
                                "application/x-www-form-urlencoded; charset=UTF-8",
                            )
                        }
                        outputStream.use { it.write(useBody!!) }
                    }
                }

                val code = conn.responseCode
                budget.remainingTimeoutMs()
                // POST 后 301/302/303 按浏览器习惯改为 GET 且清空 body。
                if (code in setOf(301, 302, 303, 307, 308)) {
                    val loc = conn.getHeaderField("Location")
                    if (loc.isNullOrBlank()) {
                        throw RuntimeException("Redirect without Location: $code")
                    }
                    val next = URL(target, loc)
                    useHeaders = NativeHttpPolicy.redirectHeaders(useHeaders, target, next)
                    current = next.toString()
                    if (useMethod == "POST" && (code == 301 || code == 302 || code == 303)) {
                        useMethod = "GET"
                        useBody = null
                    }
                    redirects++
                    continue
                }

                // Refuse an oversized wire response before allocation, then
                // enforce the same bound after gzip decompression as well.
                budget.checkLength(conn.contentLengthLong)
                val rawStream = if (code >= 400) conn.errorStream else conn.inputStream
                val responseBytes = rawStream?.use { raw ->
                    conn.readTimeout = budget.remainingTimeoutMs()
                    val stream = if (conn.contentEncoding.orEmpty().contains("gzip", ignoreCase = true)) {
                        GZIPInputStream(raw)
                    } else raw
                    stream.use { input ->
                        budget.readBounded(input) { remaining -> conn.readTimeout = remaining }
                    }
                } ?: ByteArray(0)

                val headerMap = HashMap<String, String>()
                conn.headerFields?.forEach { (k, v) ->
                    if (k != null && v != null) {
                        headerMap[k] = v.joinToString(",")
                    }
                }

                val payload: Any = if (asBytes) {
                    responseBytes
                } else {
                    decodeHtmlResponse(responseBytes, conn.contentType)
                }
                return mapOf(
                    "status" to code,
                    "body" to payload,
                    "finalUrl" to current,
                    "headers" to headerMap,
                )
            } finally {
                deadlineTask.cancel(false)
                conn.disconnect()
            }
        }
        throw RuntimeException("Too many source redirects")
    }

    private fun validateNativeRequestUrl(rawUrl:String,allowedHosts:Set<String>,allowLegacyHttp:Boolean,allowPublicHosts:Boolean):URL {
        val target=URL(rawUrl)
        val scheme=target.protocol.lowercase()
        if(scheme!="https" && !(scheme=="http" && allowLegacyHttp)) throw SecurityException("Blocked source URL scheme")
        if(target.userInfo!=null || (target.port!=-1 && target.port!=(if(scheme=="https")443 else 80))) throw SecurityException("Blocked source URL authority")
        val host=target.host.trim('.').lowercase()
        if(host.isEmpty() || !host.contains('.') || host=="localhost" || host.endsWith(".local") || host.endsWith(".internal") || host.matches(Regex("[0-9.]+"))) throw SecurityException("Blocked non-public source host")
        if(!allowPublicHosts && !allowedHosts.any{ val declared=it.trim('.').lowercase();declared.isNotEmpty()&&(host==declared||host.endsWith(".$declared")) }) throw SecurityException("Blocked undeclared source host")
        val addresses=InetAddress.getAllByName(host)
        if(addresses.isEmpty() || addresses.any { address ->
            val b=address.address
            address.isAnyLocalAddress||address.isLoopbackAddress||address.isLinkLocalAddress||address.isSiteLocalAddress||address.isMulticastAddress||
            (b.size==16&&((b[0].toInt()and 255)==252||(b[0].toInt()and 255)==253))||
            (b.size==4&&(b[0].toInt()and 255)==100&&(b[1].toInt()and 255)in 64..127)
        }) throw SecurityException("Blocked private source address")
        return target
    }

    private fun decodeHtmlResponse(bytes: ByteArray, contentType: String?): String {
        if (bytes.isEmpty()) return ""
        val headerCharset = Regex(
            "charset\\s*=\\s*['\\\"]?([A-Za-z0-9._-]+)",
            RegexOption.IGNORE_CASE,
        ).find(contentType.orEmpty())?.groupValues?.getOrNull(1)
        val head = String(bytes, 0, minOf(bytes.size, 8192), Charsets.ISO_8859_1)
        val metaCharset = Regex(
            "charset\\s*=\\s*['\\\"]?([A-Za-z0-9._-]+)",
            RegexOption.IGNORE_CASE,
        ).find(head)?.groupValues?.getOrNull(1)
        val declared = (headerCharset ?: metaCharset ?: "UTF-8").uppercase()
        val charset = try {
            when (declared) {
                "GBK", "GB2312", "GB_2312-80", "GB18030" ->
                    Charset.forName("GB18030")
                else -> Charset.forName(declared)
            }
        } catch (_: Exception) {
            Charsets.UTF_8
        }
        return String(bytes, charset)
    }
}
