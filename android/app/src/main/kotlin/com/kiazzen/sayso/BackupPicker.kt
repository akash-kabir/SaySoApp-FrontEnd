package com.kiazzen.sayso

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/** SAF streams binary archives without putting an entire video backup on the platform channel. */
internal class BackupPicker(private val activity: Activity) {
    private val open = 7631
    private val save = 7632
    private var pending: MethodChannel.Result? = null
    private var archive: File? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "available") {
            result.success(activity.filesDir.usableSpace)
            return
        }
        if (pending != null) {
            result.error("busy", "Finish the current file selection.", null)
            return
        }
        val exporting = call.method == "export"
        if (!exporting && call.method != "import") { result.notImplemented(); return }
        try {
            val root = File(activity.cacheDir, "sayso_archives").canonicalFile
            val file = File(requireNotNull(call.argument<String>("path"))).canonicalFile
            require(file.parentFile == root && file.name.endsWith(".sayso"))
            if (exporting) require(file.isFile)
            val intent = Intent(if (exporting) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(if (exporting) "application/octet-stream" else "*/*")
            if (exporting) intent.putExtra(Intent.EXTRA_TITLE, file.name)
            pending = result
            archive = file
            activity.startActivityForResult(intent, if (exporting) save else open)
        } catch (_: Exception) {
            pending = null
            archive = null
            result.error("picker", "Cannot open the file picker.", null)
        }
    }

    fun complete(code: Int, status: Int, data: Intent?): Boolean {
        if (code != open && code != save) return false
        val result = pending ?: return true
        val file = archive ?: return true
        pending = null
        archive = null
        val uri = data?.data
        if (status != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return true
        }
        val resolver = activity.contentResolver
        Thread {
            try {
                require(uri.scheme == "content")
                if (code == save) {
                    val hash = MessageDigest.getInstance("SHA-256")
                    requireNotNull(resolver.openOutputStream(uri, "wt")).use { output ->
                        file.inputStream().use { src ->
                            java.security.DigestInputStream(src,hash).copyTo(output, 128*1024)
                        }
                    }
                    val check = MessageDigest.getInstance("SHA-256")
                    requireNotNull(resolver.openInputStream(uri)).use { src ->
                        val buffer = ByteArray(128*1024)
                        while(true) {
                            val n = src.read(buffer)
                            if(n < 0) break
                            check.update(buffer,0,n)
                        }
                    }
                    check(MessageDigest.isEqual(hash.digest(),check.digest()))
                } else {
                    val budget = activity.cacheDir.usableSpace / 4
                    requireNotNull(resolver.openInputStream(uri)).use { src ->
                        file.outputStream().use { dst ->
                            val buffer = ByteArray(128*1024)
                            var total = 0L
                            while(true){
                                val n=src.read(buffer)
                                if(n<0) break
                                total+=n
                                require(total<=budget)
                                dst.write(buffer,0,n)
                            }
                            dst.fd.sync()
                        }
                    }
                }
                activity.runOnUiThread { result.success(true) }
            } catch (_: Exception) {
                if (code == open) file.delete()
                activity.runOnUiThread { result.error("io", "File transfer could not be verified. Check storage space.", null) }
            }
        }.start()
        return true
    }
}
