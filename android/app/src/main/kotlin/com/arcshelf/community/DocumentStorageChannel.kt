package com.arcshelf.community

import android.app.Activity
import android.content.Intent
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract as Docs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** All document I/O stays on a worker. Only explicitly granted trees are used. */
class DocumentStorageChannel(private val activity: Context, messenger: BinaryMessenger) {
    companion object { const val REQUEST = 9051; private val pool = Executors.newSingleThreadExecutor() }
    private val channel = MethodChannel(messenger, "arcshelf/document_storage")
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var exportBytes: ByteArray? = null
    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "saveUiPackage" || call.method == "saveFeatureFile") {
                if (pending != null) result.error("BUSY", "文件选择器已打开", null)
                else try {
                    val bytes = call.argument<ByteArray>("bytes") ?: error("缺少界面包")
                    val name = call.argument<String>("name").orEmpty()
                    if(call.method == "saveUiPackage") {
                        require(bytes.isNotEmpty() && bytes.size <= 512 * 1024 && Regex("[a-z][a-z0-9_-]{0,63}\\.(zip|arcshelf-ui)").matches(name))
                    } else {
                        require(bytes.isNotEmpty() && bytes.size <= 1024 * 1024 && name.length <= 100 && !name.startsWith(".") && name.none { it == '/' || it == '\\' || it.code < 32 } && name.substringAfterLast('.').lowercase() in setOf("txt","md","json","epub","csv")) { "导出文件无效" }
                    }
                    pending = result; exportBytes = bytes
                    (activity as? Activity ?: error("请在前台导出")).startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = if(call.method == "saveUiPackage") { if(name.endsWith(".zip")) "application/zip" else "application/octet-stream" } else when(name.substringAfterLast('.').lowercase()) { "epub" -> "application/epub+zip"; "json" -> "application/json"; "md" -> "text/markdown"; "csv" -> "text/csv"; else -> "text/plain" }
                        putExtra(Intent.EXTRA_TITLE, name)
                    }, REQUEST + 1)
                } catch (e: Exception) { pending = null; exportBytes = null; result.error("EXPORT", "无法打开系统文件保存器", null) }
            } else if (call.method == "pick") {
                if (pending != null) result.error("BUSY", "目录选择器已打开", null)
                else try {
                    pending = result
                    (activity as? Activity ?: error("请在前台选择目录")).startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                    }, REQUEST)
                } catch (e: Exception) { pending = null; result.error("PICK", "无法打开系统目录选择器", null) }
            } else pool.execute {
                try {
                    val tree = Uri.parse(call.argument<String>("tree") ?: error("缺少目录授权"))
                    require(activity.contentResolver.persistedUriPermissions.any { it.uri == tree && it.isReadPermission && it.isWritePermission }) { "目录授权已失效，请重新选择文件夹" }
                    val path = call.argument<String>("path").orEmpty()
                    val value: Any? = when (call.method) {
                        "revoke" -> {
                            activity.contentResolver.releasePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                            true
                        }
                        "check" -> info(tree, locate(tree, "", false))
                        "list" -> children(tree, locate(tree, path, false)).map { it.second }
                        "exists" -> runCatching { locate(tree, path, false); true }.getOrDefault(false)
                        "mkdir" -> { locate(tree, path, true); true }
                        "readToFile" -> {
                            val target = privateFile(call.argument<String>("file").orEmpty())
                            target.parentFile?.mkdirs()
                            val partial = File(target.path + ".partial")
                            try {
                                activity.contentResolver.openInputStream(locate(tree, path, false))!!.use { input -> partial.outputStream().use { input.copyTo(it, 64 * 1024) } }
                                check(partial.renameTo(target)) { "缓存写入失败" }
                            } finally { partial.delete() }
                            target.length()
                        }
                        "writeFromFile" -> {
                            val source = privateFile(call.argument<String>("file").orEmpty())
                            require(source.isFile) { "暂存文件不存在" }
                            val parts = parts(path); require(parts.isNotEmpty())
                            val parent = locate(tree, parts.dropLast(1).joinToString("/"), true)
                            require(children(tree, parent).none { it.second["name"] == parts.last() }) { "目标文件已存在" }
                            val temp = Docs.createDocument(activity.contentResolver, parent, "application/octet-stream", ".partial-${UUID.randomUUID()}") ?: error("无法创建文件")
                            var completed = false
                            try {
                                activity.contentResolver.openOutputStream(temp, "w")!!.use { output -> source.inputStream().use { it.copyTo(output, 64 * 1024) } }
                                val named = runCatching { Docs.renameDocument(activity.contentResolver, temp, parts.last()) }.getOrNull()
                                if (named == null) {
                                    val finalDoc = Docs.createDocument(activity.contentResolver, parent, "application/octet-stream", parts.last()) ?: error("无法保存文件")
                                    try {
                                        activity.contentResolver.openInputStream(temp)!!.use { input -> activity.contentResolver.openOutputStream(finalDoc, "w")!!.use { input.copyTo(it, 64 * 1024) } }
                                    } catch (e: Exception) { Docs.deleteDocument(activity.contentResolver, finalDoc); throw e }
                                    Docs.deleteDocument(activity.contentResolver, temp)
                                }
                                completed = true
                            } finally { if (!completed) runCatching { Docs.deleteDocument(activity.contentResolver, temp) } }
                            source.length()
                        }
                        "delete" -> { require(parts(path).isNotEmpty()) { "不能删除授权目录" }; Docs.deleteDocument(activity.contentResolver, locate(tree, path, false)) }
                        else -> error("未知存储操作")
                    }
                    main.post { result.success(value) }
                } catch (e: Exception) { main.post { result.error("STORAGE", e.message ?: "目录操作失败", null) } }
            }
        }
    }
    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request == REQUEST + 1) {
            val result = pending; pending = null
            val bytes = exportBytes; exportBytes = null
            val uri = data?.data
            if (code != Activity.RESULT_OK || uri == null || bytes == null) { result?.success(null); return true }
            pool.execute {
                try {
                    activity.contentResolver.openOutputStream(uri, "w")!!.use { it.write(bytes) }
                    main.post { result?.success(uri.toString()) }
                } catch (e: Exception) {
                    runCatching { Docs.deleteDocument(activity.contentResolver, uri) }
                    main.post { result?.error("EXPORT", "文件保存失败，请检查剩余空间", null) }
                }
            }
            return true
        }
        if (request != REQUEST) return false
        val result = pending; pending = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) { result?.success(null); return true }
        try {
            val flags = (data?.flags ?: 0) and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            activity.contentResolver.takePersistableUriPermission(uri, flags)
            val root = Docs.buildDocumentUriUsingTree(uri, Docs.getTreeDocumentId(uri))
            result?.success(mapOf("uri" to uri.toString(), "name" to info(uri, root)["name"]))
        } catch (e: Exception) { result?.error("GRANT", "无法保留目录授权，请选择其他文件夹", null) }
        return true
    }
    private fun parts(path: String): List<String> {
        require(!path.startsWith("/") && !path.contains('\\') && !path.contains('\u0000')) { "无效目录路径" }
        return if (path.isEmpty()) emptyList() else path.split('/').also { require(it.none { s -> s.isEmpty() || s == "." || s == ".." }) { "目录路径越界" } }
    }
    private fun locate(tree: Uri, path: String, create: Boolean): Uri {
        var current = Docs.buildDocumentUriUsingTree(tree, Docs.getTreeDocumentId(tree))
        for (name in parts(path)) {
            current = children(tree, current).firstOrNull { it.second["name"] == name }?.first
                ?: if (create) Docs.createDocument(activity.contentResolver, current, Docs.Document.MIME_TYPE_DIR, name) ?: error("无法创建目录")
                else error("目录或文件不存在")
        }
        return current
    }
    private fun info(tree: Uri, doc: Uri): Map<String, Any?> = activity.contentResolver.query(doc, arrayOf(Docs.Document.COLUMN_DISPLAY_NAME, Docs.Document.COLUMN_SIZE, Docs.Document.COLUMN_MIME_TYPE), null, null, null)!!.use {
        check(it.moveToFirst()) { "目录不可用" }
        mapOf("name" to it.getString(0), "size" to it.getLong(1), "directory" to (it.getString(2) == Docs.Document.MIME_TYPE_DIR))
    }
    private fun children(tree: Uri, doc: Uri): List<Pair<Uri, Map<String, Any?>>> {
        val target = Docs.buildChildDocumentsUriUsingTree(tree, Docs.getDocumentId(doc))
        val rows = mutableListOf<Pair<Uri, Map<String, Any?>>>()
        activity.contentResolver.query(target, arrayOf(Docs.Document.COLUMN_DOCUMENT_ID, Docs.Document.COLUMN_DISPLAY_NAME, Docs.Document.COLUMN_MIME_TYPE, Docs.Document.COLUMN_SIZE), null, null, null)!!.use { cursor ->
            while (cursor.moveToNext()) rows.add(Docs.buildDocumentUriUsingTree(tree, cursor.getString(0)) to mapOf("name" to cursor.getString(1), "directory" to (cursor.getString(2) == Docs.Document.MIME_TYPE_DIR), "size" to cursor.getLong(3)))
        }
        return rows
    }
    private fun privateFile(path: String): File {
        val file = File(path).canonicalFile
        val roots = listOfNotNull(File(activity.applicationInfo.dataDir), activity.getExternalFilesDir(null))
        require(roots.any { file.path.startsWith(it.canonicalPath + File.separator) }) { "暂存文件路径越界" }
        return file
    }
    fun close() { pending?.error("CLOSED", "文件选择已关闭", null); pending = null; exportBytes = null; channel.setMethodCallHandler(null) }
}
