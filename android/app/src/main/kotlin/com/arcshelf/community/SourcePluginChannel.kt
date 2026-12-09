package com.arcshelf.community

import android.app.Activity
import android.content.*
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.*
import android.provider.Settings
import android.util.Base64
import androidx.core.content.FileProvider
import com.arcshelf.plugin.sdk.PluginWire
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.*
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipFile

/** Installed APKs execute under their own UID; no plugin class enters the Flutter process. */
class SourcePluginChannel(private val activity: Activity, messenger: BinaryMessenger, private val featureMode: Boolean = false) {
    companion object {
        const val PICK_REQUEST = 9011
        const val ACTIVATE_REQUEST = 9012
        const val MAX_APK = 32L * 1024 * 1024
        private const val FLAGS = PackageManager.GET_META_DATA or PackageManager.GET_SERVICES or
            PackageManager.GET_PERMISSIONS or PackageManager.GET_SIGNATURES
        private val pool = ThreadPoolExecutor(6, 6, 30, TimeUnit.SECONDS, ArrayBlockingQueue(32))
        private val timer = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
    }
    private val pickRequest = if(featureMode) 9031 else PICK_REQUEST
    private val activateRequest = if(featureMode) 9032 else ACTIVATE_REQUEST
    private val cacheName = if(featureMode) "feature-plugins" else "source-plugins"
    private val serviceAction = if(featureMode) "com.arcshelf.plugin.FEATURE_V1" else PluginWire.ACTION
    private val maxApk = if(featureMode) 96L * 1024 * 1024 else MAX_APK
    private val context = activity.applicationContext
    private val pm = context.packageManager
    private val inputFiles by lazy { FeatureInputFiles(context) }
    private val main = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, if(featureMode) "arcshelf/feature_plugins" else "arcshelf/source_plugins")
    private var pendingPick: MethodChannel.Result? = null
    private var pendingActivation: MethodChannel.Result? = null
    private val installedHashes = java.util.concurrent.ConcurrentHashMap<String, String>()
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) { installedHashes.clear(); channel.invokeMethod("installedChanged", null) }
    }

    init {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_PACKAGE_ADDED); addAction(Intent.ACTION_PACKAGE_REMOVED)
            addAction(Intent.ACTION_PACKAGE_REPLACED); addDataScheme("package")
        }
        if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        else context.registerReceiver(receiver, filter)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "cacheUsage" -> if(featureMode) background(result) { File(context.cacheDir, cacheName).listFiles()?.filter { it.isFile && it.extension == "apk" }?.sumOf { it.length() } ?: 0L } else result.notImplemented()
                "clearCache" -> if(featureMode) background(result) {
                    require(pendingPick == null) { "请先完成插件文件选择" }
                    val directory = File(context.cacheDir, cacheName).canonicalFile
                    require(directory.parentFile == context.cacheDir.canonicalFile) { "缓存目录无效" }
                    directory.listFiles()?.filter { it.isFile && it.canonicalFile.parentFile == directory && it.extension == "apk" }?.forEach { require(it.delete()) { "部分安装缓存清理失败" } }
                    true
                } else result.notImplemented()
                "cleanInputs" -> if(featureMode) background(result) { inputFiles.clean(); true } else result.notImplemented()
                "releaseInput" -> if(featureMode) background(result) { inputFiles.release(call.argument<String>("lease").orEmpty()); true } else result.notImplemented()
                "prepareInput" -> if(featureMode) background(result) {
                    val name = call.argument<String>("package").orEmpty()
                    val p = describe(packageInfo(name))
                    require(p["signer_sha256"] == call.argument<String>("certificate") && p["apk_sha256"] == call.argument<String>("sha256") && p["version_code"] == call.argument<Number>("version")?.toLong()) { "插件身份已改变" }
                    inputFiles.prepare(call.argument<String>("name").orEmpty(), call.argument<String>("mime").orEmpty(), call.argument<ByteArray>("bytes") ?: error("缺少文件"), name)
                } else result.notImplemented()
                "scan" -> background(result) { scan() }
                "inspect" -> background(result) { inspectFile(File(call.argument<String>("path").orEmpty())) }
                "pick" -> {
                    if (pendingPick != null) result.error("BUSY", "正在选择插件", null)
                    else try {
                        pendingPick = result
                        activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE); type = "application/vnd.android.package-archive"
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }, pickRequest)
                    } catch (e: Exception) { pendingPick = null; result.error("PICK_FAILED", e.message, null) }
                }
                "install" -> background(result) {
                    val file = checkedCacheFile(call.argument<String>("path").orEmpty())
                    val info = inspectFile(file)
                    require(info["package_name"] == call.argument<String>("package")) { "插件包名不匹配" }
                    require(info["signer_sha256"] == call.argument<String>("certificate")) { "插件签名不匹配" }
                    require(info["apk_sha256"] == call.argument<String>("sha256")) { "插件文件校验失败" }
                    require((info["version_code"] as Long) == call.argument<Number>("version")?.toLong()) { "插件版本不匹配" }
                    val installed = runCatching { packageInfo(info["package_name"] as String) }.getOrNull()
                    if (installed != null) {
                        require(certificate(installed) == info["signer_sha256"]) { "更新插件的签名与已安装版本不同" }
                        require(version(installed) <= info["version_code"] as Long) { "不能安装旧版插件" }
                    }
                    main.post {
                        try {
                            if (Build.VERSION.SDK_INT >= 26 && !pm.canRequestPackageInstalls()) {
                                activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:${context.packageName}")))
                                result.error("INSTALL_PERMISSION", "请允许安装应用，然后再次点击安装", null)
                            } else {
                                val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                                activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                })
                                result.success(true)
                            }
                        } catch (e: Exception) { result.error("INSTALL_FAILED", e.message, null) }
                    }
                    PendingResult
                }
                "uninstall" -> {
                    try {
                        val name = call.argument<String>("package").orEmpty()
                        describe(packageInfo(name)) // Never let this endpoint uninstall arbitrary applications.
                        activity.startActivity(Intent(Intent.ACTION_DELETE, Uri.parse("package:$name")))
                        result.success(true)
                    } catch (e: Exception) { result.error("UNINSTALL_FAILED", e.message, null) }
                }
                "activate" -> {
                    try {
                        require(pendingActivation == null) { "正在激活其他插件" }
                        val name = call.argument<String>("package").orEmpty()
                        val info = packageInfo(name)
                        val inspected = describe(info)
                        require(inspected["signer_sha256"] == call.argument<String>("certificate") &&
                            inspected["apk_sha256"] == call.argument<String>("sha256")) { "插件校验已改变" }
                        val intent = Intent("com.arcshelf.plugin.ACTIVATE_V1").setPackage(name)
                        val resolved = pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                            ?: error("此插件缺少 SDK 激活入口，请更新插件")
                        require(resolved.activityInfo.packageName == name && resolved.activityInfo.exported) { "插件激活入口无效" }
                        intent.component = ComponentName(name, resolved.activityInfo.name)
                        pendingActivation = result
                        activity.startActivityForResult(intent, activateRequest)
                    } catch (e: Exception) { pendingActivation = null; result.error("ACTIVATE_FAILED", e.message, null) }
                }
                "execute" -> execute(call.arguments as? Map<*, *> ?: emptyMap<Any, Any>(), result)
                "cacheDirectory" -> result.success(File(context.cacheDir, cacheName).apply { mkdirs() }.path)
                else -> result.notImplemented()
            }
        }
    }
    private object PendingResult
    private fun background(result: MethodChannel.Result, action: () -> Any?) {
        try { pool.execute {
            try { val value = action(); if (value !== PendingResult) main.post { result.success(value) } }
            catch (e: Exception) { main.post { result.error("PLUGIN_ERROR", e.message ?: "插件操作失败", null) } }
        } } catch (_: RejectedExecutionException) { result.error("PLUGIN_BUSY", "插件任务过多，请稍后重试", null) }
    }

    fun onActivityResult(request: Int, code: Int, intent: Intent?): Boolean {
        if (request == activateRequest) {
            pendingActivation?.success(code == Activity.RESULT_OK); pendingActivation = null
            channel.invokeMethod("installedChanged", null)
            return true
        }
        if (request != pickRequest) return false
        val result = pendingPick ?: return true
        pendingPick = null
        val uri = intent?.data
        if (code != Activity.RESULT_OK || uri == null) { result.success(null); return true }
        background(result) {
            val directory = File(context.cacheDir, cacheName).apply { mkdirs() }
            val target = File(directory, "import-${UUID.randomUUID()}.apk")
            try {
                context.contentResolver.openInputStream(uri).use { input ->
                    require(input != null) { "无法读取插件文件" }
                    target.outputStream().use { out ->
                        val buffer = ByteArray(65536); var total = 0L
                        while (true) {
                            val count = input.read(buffer); if (count < 0) break
                            total += count; require(total <= maxApk) { "插件 APK 不能超过 ${maxApk / 1024 / 1024} MB" }; out.write(buffer, 0, count)
                        }
                    }
                }
                inspectFile(target)
            } catch (e: Exception) { target.delete(); throw e }
        }
        return true
    }

    private fun checkedCacheFile(path: String): File {
        val root = File(context.cacheDir, cacheName).canonicalFile
        val file = File(path).canonicalFile
        require(file.parentFile == root && file.isFile && file.length() in 1..maxApk) { "无效的插件缓存路径" }
        return file
    }
    @Suppress("DEPRECATION") private fun packageInfo(name: String): PackageInfo =
        pm.getPackageInfo(name, FLAGS or if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else 0)
    @Suppress("DEPRECATION") private fun version(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    @Suppress("DEPRECATION") private fun certificate(info: PackageInfo): String {
        val signatures = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures
        require(signatures?.size == 1) { "插件必须由单一作者证书签名" }
        return digest(signatures!![0].toByteArray())
    }
    private fun digest(value: ByteArray): String = MessageDigest.getInstance("SHA-256")
        .digest(value).joinToString("") { "%02x".format(it.toInt() and 255) }
    private fun fileDigest(file: File): String {
        val key = "${file.absolutePath}:${file.length()}:${file.lastModified()}"
        val immutable = featureMode && file.absolutePath.startsWith("/data/app/")
        if(immutable) installedHashes[key]?.let { return it }
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input -> val buffer = ByteArray(65536)
            while (true) { val n = input.read(buffer); if (n < 0) break; hash.update(buffer, 0, n) } }
        val value = hash.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
        if(immutable) installedHashes[key] = value
        return value
    }
    private fun descriptor(file: File): Map<String, Any?> {
        val text = ZipFile(file).use { zip ->
            val entry = zip.getEntry(if(featureMode) "assets/arcshelf-feature.json" else "assets/arcshelf-plugin.json") ?: error("不是 ArcShelf APK 插件")
            require(entry.size in 1..65536) { "插件描述过大" }
            zip.getInputStream(entry).use { input ->
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(4096)
                while (true) { val n = input.read(buffer); if (n < 0) break
                    require(out.size() + n <= 65536); out.write(buffer, 0, n) }
                out.toString("UTF-8")
            }
        }
        return jsonMap(JSONObject(text))
    }
    private fun describe(info: PackageInfo, archive: File? = null): Map<String, Any?> {
        val name = info.packageName
        require(name != context.packageName && !name.startsWith("com.arcshelf.preview") &&
            !name.startsWith("com.arcshelf.community")) { "不是独立的来源插件" }
        val apk = archive ?: File(info.applicationInfo!!.sourceDir)
        val desc = descriptor(apk)
        require(desc["package_name"] == name && desc["api_version"] == 1) { "插件包名或 API 不兼容" }
        val service = desc["service"] as? String ?: error("缺少插件服务")
        require(info.services?.any { it.name == service && it.exported && it.enabled } == true) { "缺少公开的插件服务" }
        val permissions = info.requestedPermissions.orEmpty().toSet()
        require(featureMode || permissions.all { it in setOf("android.permission.INTERNET", "android.permission.ACCESS_NETWORK_STATE") }) {
            "来源插件只能申请网络权限"
        }
        return mapOf("package_name" to name, "version_code" to version(info), "version_name" to info.versionName,
            "signer_sha256" to certificate(info), "descriptor" to desc, "apk_sha256" to fileDigest(apk),
            "apk_size" to apk.length(), "path" to (archive?.path ?: ""),
            "requested_permissions" to permissions.toList(), "stopped" to (archive == null && (info.applicationInfo!!.flags and android.content.pm.ApplicationInfo.FLAG_STOPPED) != 0)) + icon(apk, desc)
    }
    private fun icon(apk: File, desc: Map<String, Any?>): Map<String, String> {
        if (!desc.containsKey("icon")) return emptyMap()
        require(desc["icon"] == "assets/arcshelf-plugin-icon.png") { "插件图标路径无效" }
        val bytes = ZipFile(apk).use { zip ->
            val entry = zip.getEntry("assets/arcshelf-plugin-icon.png") ?: error("插件缺少图标")
            require(entry.size in 57..32768) { "插件图标过大" }
            zip.getInputStream(entry).use { input ->
                val out = ByteArrayOutputStream(); val buffer = ByteArray(4096)
                while (true) { val n = input.read(buffer); if (n < 0) break
                    require(out.size()+n <= 32768) { "插件图标过大" }; out.write(buffer,0,n) }
                out.toByteArray()
            }
        }
        val magic = byteArrayOf(137.toByte(),80,78,71,13,10,26,10,0,0,0,13,73,72,68,82)
        require(bytes.size >= 57 && bytes.copyOfRange(0,16).contentEquals(magic)) { "插件图标不是 PNG" }
        val header = ByteBuffer.wrap(bytes)
        require(header.getInt(16) in 32..256 && header.getInt(20) in 32..256 && bytes[24].toInt() == 8 && bytes[28].toInt() == 0) { "插件图标尺寸无效" }
        require(String(bytes,bytes.size-8,4,Charsets.US_ASCII)=="IEND") { "插件图标不完整" }
        return mapOf("icon_base64" to Base64.encodeToString(bytes,Base64.NO_WRAP),"icon_sha256" to digest(bytes))
    }
    @Suppress("DEPRECATION") private fun inspectFile(raw: File): Map<String, Any?> {
        val file = checkedCacheFile(raw.path)
        val info = pm.getPackageArchiveInfo(file.path, FLAGS or
            if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else 0) ?: error("无法识别 APK")
        return describe(info, file)
    }
    @Suppress("DEPRECATION") private fun scan(): List<Map<String, Any?>> {
        val names = pm.queryIntentServices(Intent(serviceAction), PackageManager.GET_META_DATA)
            .map { it.serviceInfo.packageName }.distinct()
        return names.mapNotNull { name -> runCatching { describe(packageInfo(name)) }.getOrNull() }
    }

    private fun execute(args: Map<*, *>, result: MethodChannel.Result) {
        val finished = AtomicBoolean(false)
        val descriptor = AtomicReference<android.content.res.AssetFileDescriptor?>()
        val cancellation = CancellationSignal()
        fun finish(value: String?, error: String?) {
            if (!finished.compareAndSet(false, true)) return
            runCatching { descriptor.getAndSet(null)?.close() }
            main.post {
                if (error != null) result.error("PLUGIN_REQUEST", error, null) else result.success(value)
            }
        }
        val deadline = timer.schedule({
            finish(null, "插件请求超时，请重试或切换线路")
            runCatching { cancellation.cancel() }
        }, 40, TimeUnit.SECONDS)
        try { pool.execute task@{
            try {
                val name = args["package"] as? String ?: error("缺少插件包名")
                val info = packageInfo(name)
                require(certificate(info) == args["certificate"] && version(info) == (args["version"] as? Number)?.toLong()) { "插件签名或版本已改变，请重新验证" }
                val inspected = describe(info)
                require(inspected["apk_sha256"] == args["sha256"]) { "插件 APK 已改变，请重新验证" }
                val desc = inspected["descriptor"] as Map<*, *>
                val localSource = args["source"] as? String ?: error("缺少插件来源")
                val method = args["method"] as? String ?: error("缺少操作")
                if (featureMode) {
                    require(desc["kind"] == "feature" && localSource == "feature" && method in setOf("start", "poll", "cancel")) { "不支持的功能操作" }
                    if(method == "start") {
                        val action = (args["args"] as? Map<*, *>)?.get("action")
                        require((desc["actions"] as? List<*>)?.any { (it as? Map<*, *>)?.get("id") == action } == true) { "插件没有此功能" }
                    }
                } else {
                    require((desc["sources"] as? List<*>)?.any { (it as? Map<*, *>)?.get("id") == localSource } == true) { "插件没有此来源" }
                    require(method in setOf("search", "discover", "work", "chapter")) { "不支持的插件操作" }
                }
                val authority = if(featureMode) "$name.arcshelf.feature" else "$name.arcshelf.plugin"
                val provider = pm.resolveContentProvider(authority, 0) ?: error("插件缺少 SDK 通信入口，请更新插件")
                require(provider.packageName == name && provider.exported && provider.applicationInfo.uid != context.applicationInfo.uid) { "插件通信入口不安全" }
                val request = JSONObject().put("api", 1).put("request_id", UUID.randomUUID().toString()).put("source", localSource)
                    .put("method", method).put("args", JSONObject(args["args"] as? Map<*, *> ?: emptyMap<Any, Any>())).toString()
                require(request.length <= (if(featureMode) 196608 else 16384)) { "插件请求过大" }
                if (finished.get()) return@task
                val stream = context.contentResolver.openTypedAssetFileDescriptor(
                    Uri.parse("content://$authority/request"), if(featureMode) "application/vnd.arcshelf.feature+json" else "application/vnd.arcshelf.source+json",
                    Bundle().apply { putString("request", request) }, cancellation,
                ) ?: error("插件没有返回数据")
                descriptor.set(stream)
                if (finished.get()) { descriptor.getAndSet(null)?.close(); return@task }
                val bytes = ByteArrayOutputStream()
                stream.createInputStream().use { input ->
                    val buffer = ByteArray(65536)
                    while (true) {
                        val n = input.read(buffer); if (n < 0) break
                        require(bytes.size() + n <= PluginWire.MAX_RESPONSE_BYTES) { "插件结果超过 8 MB" }
                        bytes.write(buffer, 0, n)
                    }
                }
                descriptor.compareAndSet(stream, null)
                val current = packageInfo(name)
                require(certificate(current) == args["certificate"] && version(current) == version(info) &&
                    fileDigest(File(current.applicationInfo!!.sourceDir)) == args["sha256"]) { "插件已变化，结果已丢弃" }
                finish(bytes.toString("UTF-8"), null)
            } catch (e: Exception) { finish(null, e.message ?: "插件请求失败") }
            finally { deadline.cancel(false) }
        } } catch (_: RejectedExecutionException) { deadline.cancel(false); finish(null, "插件繁忙，请稍后重试") }
    }
    private fun jsonMap(value: JSONObject): Map<String, Any?> = value.keys().asSequence().associateWith { key -> jsonValue(value.get(key)) }
    private fun jsonValue(value: Any?): Any? = when (value) {
        is JSONObject -> jsonMap(value)
        is org.json.JSONArray -> (0 until value.length()).map { jsonValue(value.get(it)) }
        JSONObject.NULL -> null
        else -> value
    }
    fun close() { runCatching { context.unregisterReceiver(receiver) }; pendingPick?.success(null); pendingPick = null
        pendingActivation?.success(false); pendingActivation = null }
}
