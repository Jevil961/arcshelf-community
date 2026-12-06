package com.arcshelf.community

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import org.json.JSONArray
import org.json.JSONObject

/** SAF grants read access only to the selected document or book directory. */
class LocalBookChannel(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val PICK_REQUEST = 9021
        const val TREE_REQUEST = 9022
        const val MAX_BYTES = 512L * 1024 * 1024
        private val pool = Executors.newSingleThreadExecutor()
    }
    private val channel = MethodChannel(messenger, "arcshelf/local_books")
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var active: AtomicBoolean? = null
    private val cache = File(activity.cacheDir, "local-book-imports").apply { mkdirs() }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "pick", "pickDirectory" -> {
                    if (pending != null || active != null) result.error("BUSY", "正在导入图书", null)
                    else try {
                        pending = result
                        val tree = call.method == "pickDirectory"
                        activity.startActivityForResult(Intent(if (tree) Intent.ACTION_OPEN_DOCUMENT_TREE else Intent.ACTION_OPEN_DOCUMENT).apply {
                            if (!tree) addCategory(Intent.CATEGORY_OPENABLE)
                            // File managers vary in their CBZ/EPUB MIME declarations.
                            if (!tree) type = "*/*"
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }, if (tree) TREE_REQUEST else PICK_REQUEST)
                    } catch (e: Exception) {
                        pending = null
                        result.error("PICK_FAILED", "无法打开系统文件选择器", null)
                    }
                }
                "decodeText" -> pool.execute {
                    try {
                        val file = checkedFile(call.argument<String>("path").orEmpty())
                        require(file.length() <= 32L * 1024 * 1024) { "TXT 超过 32 MB，请拆分后导入" }
                        val bytes = file.readBytes()
                        val text = decode(bytes)
                        main.post { result.success(text) }
                    } catch (e: Exception) { main.post { result.error("DECODE_FAILED", e.message, null) } }
                }
                "decodeBytes" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.size > 32 * 1024 * 1024) result.error("DECODE_FAILED", "正文章节超过 32 MB", null)
                    else pool.execute {
                        try { val text = decode(bytes); main.post { result.success(text) } }
                        catch (e: Exception) { main.post { result.error("DECODE_FAILED", "正文编码无法识别", null) } }
                    }
                }
                "cancel" -> { active?.set(true); result.success(true) }
                "discard" -> pool.execute {
                    try {
                        val file = checkedEntry(call.argument<String>("path").orEmpty())
                        if (file.isDirectory) file.deleteRecursively() else file.delete()
                        main.post { result.success(true) }
                    } catch (e: Exception) { main.post { result.error("CACHE_FAILED", e.message, null) } }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun checkedFile(path: String): File {
        val file = checkedEntry(path)
        require(file.isFile) { "导入缓存无效" }
        return file
    }

    private fun checkedEntry(path: String): File {
        val file = File(path).canonicalFile
        require(file.parentFile == cache.canonicalFile && file.exists()) { "导入缓存无效" }
        return file
    }

    private fun decode(bytes: ByteArray): String {
        val (charset, offset) = when {
            bytes.size >= 2 && bytes[0] == 0xff.toByte() && bytes[1] == 0xfe.toByte() -> Charsets.UTF_16LE to 2
            bytes.size >= 2 && bytes[0] == 0xfe.toByte() && bytes[1] == 0xff.toByte() -> Charsets.UTF_16BE to 2
            else -> Charsets.UTF_8 to 0
        }
        fun read(cs: Charset, skip: Int) = cs.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes, skip, bytes.size - skip)).toString()
        return runCatching { read(charset, offset) }.getOrElse {
            if (offset != 0) throw it
            read(Charset.forName("GB18030"), 0)
        }.removePrefix("\uFEFF")
    }

    private fun copyTree(tree: Uri, output: File, cancelled: AtomicBoolean): String {
        val resolver = activity.contentResolver
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        val projection = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE)
        var title = "本地图书"
        resolver.query(DocumentsContract.buildDocumentUriUsingTree(tree, rootId), projection, null, null, null)?.use {
            if (it.moveToFirst()) title = it.getString(1).orEmpty().take(240).ifBlank { title }
        }
        val files = JSONArray()
        val visited = HashSet<String>()
        val names = HashSet<String>()
        var count = 0
        var total = 0L
        var lastProgress = 0L
        var nameBytes = 0
        fun visit(id: String, prefix: String, depth: Int) {
            check(!cancelled.get()) { "已取消导入" }
            require(depth <= 24 && visited.add(id)) { "文件夹层级过深或包含循环引用" }
            val uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
            val cursor = resolver.query(uri, projection, null, null, null) ?: error("无法读取章节目录")
            cursor.use {
                while (it.moveToNext()) {
                    check(!cancelled.get()) { "已取消导入" }
                    require(++count <= 20000) { "文件夹超过 20000 个项目" }
                    val childId = it.getString(0) ?: error("文件编号无效")
                    val name = it.getString(1) ?: error("文件名无效")
                    require(name.isNotEmpty() && name.length <= 240 && name !in setOf(".", "..") &&
                        !name.any { c -> c == '/' || c == '\\' || c.code < 0x20 || c.code == 0x7f || c == ':' }) { "文件夹包含不安全名称" }
                    if (name.startsWith(".") || name == "__MACOSX") continue
                    val relative = if (prefix.isEmpty()) name else "$prefix/$name"
                    nameBytes += relative.toByteArray(Charsets.UTF_8).size
                    require(relative.length <= 2048 && nameBytes <= 4 * 1024 * 1024) { "文件夹名称过长" }
                    require(names.add(relative)) { "文件夹中存在重复名称" }
                    if (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        visit(childId, relative, depth + 1)
                        continue
                    }
                    val ext = name.substringAfterLast('.', "").lowercase()
                    require(ext !in setOf("epub", "cbz", "cbr", "rar", "zip", "pdf", "html", "htm", "xhtml", "md", "gif", "avif", "bmp", "tif", "tiff") ||
                        name.substringBeforeLast('.').lowercase() in setOf("readme", "license", "说明")) {
                        "含不支持的章节文件：$name；请分别导入该文件"
                    }
                    if (ext !in setOf("txt", "png", "jpg", "jpeg", "webp")) continue
                    val declared = if (it.isNull(3)) -1L else it.getLong(3)
                    require(declared <= 32L * 1024 * 1024) { "文件超过 32 MB：$name" }
                    val local = File(output, files.length().toString())
                    var size = 0L
                    resolver.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, childId))?.use { input ->
                        local.outputStream().use { target ->
                            val buffer = ByteArray(64 * 1024)
                            while (true) {
                                check(!cancelled.get()) { "已取消导入" }
                                val read = input.read(buffer)
                                if (read < 0) break
                                size += read; total += read
                                require(size <= 32L * 1024 * 1024 && total <= 1024L * 1024 * 1024) { "单文件超过 32 MB 或图书超过 1 GB" }
                                require(cache.usableSpace > read + 1024L * 1024) { "设备剩余空间不足" }
                                target.write(buffer, 0, read)
                                val now = android.os.SystemClock.elapsedRealtime()
                                if (now - lastProgress >= 200) {
                                    lastProgress = now
                                    val progress = mapOf("files" to files.length(), "bytes" to total)
                                    main.post { channel.invokeMethod("importProgress", progress) }
                                }
                            }
                        }
                    } ?: error("无法读取章节文件：$name")
                    require(size > 0 && (declared < 0 || declared == size)) { "文件为空或读取不完整：$name" }
                    files.put(JSONObject().put("name", relative).put("file", local.name).put("size", size))
                }
            }
        }
        visit(rootId, "", 0)
        require(files.length() > 0) { "文件夹内没有 TXT 或 PNG、JPEG、WebP 图片，请选择一本书的目录" }
        File(output, "manifest.json").writeText(JSONObject().put("files", files).toString(), Charsets.UTF_8)
        return title
    }

    fun onActivityResult(request: Int, resultCode: Int, data: Intent?): Boolean {
        if (request != PICK_REQUEST && request != TREE_REQUEST) return false
        val result = pending ?: return true
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { result.success(null); return true }
        val cancelled = AtomicBoolean(false)
        active = cancelled
        pool.execute {
            var output: File? = null
            try {
                if (request == TREE_REQUEST) {
                    output = File(cache, UUID.randomUUID().toString()).apply { mkdirs() }
                    val name = copyTree(uri, output, cancelled)
                    val path = output.absolutePath
                    main.post { if (active === cancelled) active = null; result.success(mapOf("path" to path, "name" to name, "kind" to "directory")) }
                    return@execute
                }
                var name = ""
                activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                    if (it.moveToFirst()) {
                        name = it.getString(0).orEmpty().take(240)
                        if (!it.isNull(1)) require(it.getLong(1) in 1..MAX_BYTES) { "图书大小需在 512 MB 以内" }
                    }
                }
                require(name.substringAfterLast('.', "").lowercase() in setOf("txt", "epub", "cbz", "zip")) {
                    "请选择 TXT、EPUB、CBZ 或 ZIP 文件"
                }
                output = File(cache, UUID.randomUUID().toString())
                activity.contentResolver.openInputStream(uri)?.use { input ->
                    output.outputStream().use { target ->
                        val buffer = ByteArray(64 * 1024)
                        var total = 0L
                        while (true) {
                            check(!cancelled.get()) { "已取消导入" }
                            val read = input.read(buffer)
                            if (read < 0) break
                            total += read
                            require(total <= MAX_BYTES) { "图书超过 512 MB" }
                            target.write(buffer, 0, read)
                        }
                        require(total > 0) { "图书文件为空" }
                    }
                } ?: error("无法读取选中的文件")
                val path = output.absolutePath
                main.post { if (active === cancelled) active = null; result.success(mapOf("path" to path, "name" to name)) }
            } catch (e: Exception) {
                output?.let { if (it.isDirectory) it.deleteRecursively() else it.delete() }
                main.post { if (active === cancelled) active = null; result.error("IMPORT_FAILED", e.message ?: "无法读取图书", null) }
            }
        }
        return true
    }

    fun close() {
        active?.set(true)
        pending?.success(null)
        pending = null
        channel.setMethodCallHandler(null)
    }
}
