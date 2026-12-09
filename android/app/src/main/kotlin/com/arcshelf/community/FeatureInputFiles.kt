package com.arcshelf.community

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** One explicitly selected, bounded file per task. No directory or persistable grants. */
class FeatureInputFiles(private val context: Context) {
    private val root = File(context.cacheDir, "feature-inputs")
    private val preferences = context.getSharedPreferences("feature_input_leases", Context.MODE_PRIVATE)
    private val idPattern = Regex("[a-f0-9-]{36}")
    @Synchronized fun clean() {
        val entries = runCatching { JSONObject(preferences.getString("leases", "{}")!!) }.getOrDefault(JSONObject())
        for (key in entries.keys()) runCatching { release(key) }
        root.listFiles()?.filter { it.isFile && it.name.endsWith(".bin") && idPattern.matches(it.name.removeSuffix(".bin")) }?.forEach { it.delete() }
        check(preferences.edit().putString("leases", "{}").commit()) { "无法清理文件授权记录" }
    }
    @Synchronized fun prepare(name: String, mime: String, bytes: ByteArray, target: String): Map<String, Any> {
        require(bytes.isNotEmpty() && bytes.size <= 1024 * 1024 && name.length in 1..100 && name.none { it == '/' || it == '\\' || it.code < 32 }) { "请选择不超过 1 MB 的文件" }
        require(Regex("[a-zA-Z0-9.+-]+/[a-zA-Z0-9.+-]+").matches(mime)) { "文件类型无效" }
        val entries = JSONObject(preferences.getString("leases", "{}")!!)
        require(entries.length() < 18) { "文件任务过多，请等待完成" }
        val id = UUID.randomUUID().toString()
        root.mkdirs()
        val file = File(root, "$id.bin")
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        try {
            file.outputStream().use { it.write(bytes) }
            entries.put(id, target)
            check(preferences.edit().putString("leases", entries.toString()).commit()) { "无法记录文件授权" }
            context.grantUriPermission(target, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            return mapOf("uri" to uri.toString(), "name" to name, "mime" to mime, "size" to bytes.size, "lease" to id)
        } catch (e: Exception) { runCatching { release(id) }; file.delete(); throw e }
    }
    @Synchronized fun release(id: String) {
        require(idPattern.matches(id)) { "文件授权标识无效" }
        val entries = JSONObject(preferences.getString("leases", "{}")!!)
        val target = entries.optString(id)
        val file = File(root, "$id.bin")
        val uri: Uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        if(target.isNotEmpty()) {
            if(Build.VERSION.SDK_INT >= 26) context.revokeUriPermission(target, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            else context.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        file.delete(); entries.remove(id)
        check(preferences.edit().putString("leases", entries.toString()).commit()) { "无法清理文件授权" }
    }
}
