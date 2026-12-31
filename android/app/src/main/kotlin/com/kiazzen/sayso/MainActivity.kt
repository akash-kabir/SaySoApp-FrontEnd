package com.kiazzen.sayso

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import android.view.WindowManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors
import android.telephony.TelephonyManager
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.kiazzen.notifications.ChatNotificationsPlugin

class MainActivity : FlutterActivity() {
    private val backupPicker = BackupPicker(this)
    private val mediaExecutor = Executors.newFixedThreadPool(2)
    private val DEVICE_CHANNEL = "com.kiazzen.sayso/device"

    private var pendingAuth: MethodChannel.Result? = null
    private var cancellation: CancellationSignal? = null
    private val credentialRequest = 48321

    private fun completeAuth(ok: Boolean) {
        val reply = pendingAuth
        pendingAuth = null
        cancellation = null
        reply?.success(ok)
    }

    @Suppress("DEPRECATION")
    private fun authenticate(result: MethodChannel.Result) {
        if (pendingAuth != null) {
            result.success(false)
            return
        }
        pendingAuth = result
        try {
            val manager = getSystemService(KeyguardManager::class.java)
            if (!manager.isDeviceSecure) {
                pendingAuth = null
                result.error("NO_LOCK", "Set up a device screen lock first.", null)
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val signal = CancellationSignal()
                cancellation = signal
                BiometricPrompt.Builder(this)
                    .setTitle("Verify your identity for SaySo")
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    .build().authenticate(signal, mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                            if (pendingAuth === result) completeAuth(true)
                        }
                        override fun onAuthenticationError(code: Int, message: CharSequence) {
                            if (pendingAuth === result) completeAuth(false)
                        }
                    })
            } else {
                val intent = manager.createConfirmDeviceCredentialIntent("Unlock SaySo", null)
                if (intent == null) completeAuth(false)
                else startActivityForResult(intent, credentialRequest)
            }
        } catch (_: Exception) {
            completeAuth(false)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (backupPicker.complete(requestCode, resultCode, data)) return
        if (requestCode == credentialRequest) {
            completeAuth(resultCode == RESULT_OK)
        } else super.onActivityResult(requestCode, resultCode, data)
    }

    // FlutterFire validates the notification and resolves the chat. This flag
    // only decides whether to focus the composer after normal navigation.
    private var replyChat: String? = null
    private var warmedForReply = false

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        ChatNotificationsPlugin.takeWarmEngine()?.also { warmedForReply = true }

    override fun shouldDestroyEngineWithHost() = true

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ChatNotificationsPlugin.detach(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        replyChat = intent.getStringExtra("replyChat")
        super.onNewIntent(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        replyChat = intent?.getStringExtra("replyChat")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "sayso_messages",
                "Messages",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Encrypted direct & group messages"
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm?.createNotificationChannel(channel)
        }
        super.onCreate(savedInstanceState)
        if (warmedForReply && intent?.hasExtra("google.message_id") == true) {
            onNewIntent(intent)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ChatNotificationsPlugin.attach(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sayso/archives")
            .setMethodCallHandler(backupPicker::handle)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "takeNotificationReply" -> {
                    result.success(replyChat != null && replyChat == call.arguments)
                    replyChat = null
                }
                "setNotificationOwner" -> {
                    val owner = call.arguments as String
                    Thread {
                        try {
                            SessionMessagingService.setOwner(applicationContext, owner)
                            runOnUiThread { result.success(null) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("push_session", "Cannot update notifications", null) }
                        }
                    }.start()
                }
                "authenticate" -> authenticate(result)
                "protectWindow" -> {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                "getSimCountry" -> {
                    try {
                        val tm = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
                        val simCountry = tm?.simCountryIso?.lowercase()?.trim()
                        val networkCountry = tm?.networkCountryIso?.lowercase()?.trim()
                        val country = if (!simCountry.isNullOrEmpty()) simCountry else networkCountry
                        result.success(country)
                    } catch (e: Exception) {
                        Log.e("saysoDevice", "getSimCountry error: ${e.message}")
                        result.success(null)
                    }
                }
                // Walking a long chat history can touch thousands of files.
                "getStorageStats" -> mediaExecutor.execute {
                    try {
                        val stat = StatFs(Environment.getDataDirectory().path)
                        val totalBytes = stat.totalBytes
                        val availableBytes = stat.availableBytes
                        val usedBytes = (totalBytes - availableBytes).coerceAtLeast(0L)
                        var saysoBytes = 0L
                        val internalRoot = applicationInfo?.dataDir?.let { File(it) }
                        val roots = mutableListOf<File>()
                        if (internalRoot != null && internalRoot.exists()) {
                            roots.add(internalRoot)
                        } else {
                            listOfNotNull(filesDir, cacheDir).forEach { roots.add(it) }
                        }
                        listOfNotNull(externalCacheDir, getExternalFilesDir(null)).forEach { ext ->
                            val extPath = ext.absolutePath
                            val alreadyCovered = roots.any { root ->
                                extPath == root.absolutePath ||
                                    extPath.startsWith(root.absolutePath + File.separator)
                            }
                            if (!alreadyCovered) roots.add(ext)
                        }
                        for (dir in roots) {
                            saysoBytes += dirSizeBytes(dir)
                        }
                        result.success(
                            mapOf(
                                "totalBytes" to totalBytes,
                                "availableBytes" to availableBytes,
                                "usedBytes" to usedBytes,
                                "saysoBytes" to saysoBytes
                            )
                        )
                    } catch (e: Exception) {
                        Log.e("saysoDevice", "getStorageStats error: ${e.message}")
                        result.success(null)
                    }
                }
                "getVideoThumbnail" -> {
                    val videoPath = call.argument<String>("path")
                    val maxDim = call.argument<Int>("maxDim") ?: 480
                    if (videoPath.isNullOrEmpty()) {
                        result.success(null)
                    } else {
                        extractVideoThumbnailAsync(videoPath, maxDim, result)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    private fun extractVideoThumbnailAsync(
        videoPath: String,
        maxDim: Int,
        result: MethodChannel.Result
    ) {
        mediaExecutor.execute {
            val retriever = MediaMetadataRetriever()
            try {
                val src = File(videoPath)
                if (!src.exists()) {
                    runOnUiThread { result.success(null) }
                    return@execute
                }
                val digest = MessageDigest.getInstance("SHA-256")
                    .digest("${src.absolutePath}:${src.length()}:${src.lastModified()}:$maxDim".toByteArray())
                    .joinToString("") { "%02x".format(it) }
                    .take(24)
                val outDir = File(cacheDir, "vthumbs")
                if (!outDir.exists()) outDir.mkdirs()
                val outFile = File(outDir, "vt_$digest.jpg")

                retriever.setDataSource(videoPath)
                val durationMs = retriever.extractMetadata(
                    MediaMetadataRetriever.METADATA_KEY_DURATION
                )?.toLongOrNull() ?: 0L

                if (!outFile.exists() || outFile.length() == 0L) {
                    val bitmap: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(
                            0L,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            maxDim,
                            maxDim
                        ) ?: retriever.getFrameAtTime(0L)
                    } else {
                        retriever.getFrameAtTime(0L)
                    }
                    if (bitmap != null) {
                        FileOutputStream(outFile).use { fos ->
                            bitmap.compress(Bitmap.CompressFormat.JPEG, 82, fos)
                        }
                        bitmap.recycle()
                    }
                }

                val payload = if (outFile.exists() && outFile.length() > 0L) {
                    mapOf(
                        "path" to outFile.absolutePath,
                        "durationMs" to durationMs
                    )
                } else {
                    null
                }
                runOnUiThread { result.success(payload) }
            } catch (e: Exception) {
                Log.e("saysoDevice", "getVideoThumbnail error: ${e.message}")
                runOnUiThread { result.success(null) }
            } finally {
                try {
                    retriever.release()
                } catch (_: Exception) {}
            }
        }
    }

    private fun dirSizeBytes(file: File): Long {
        if (!file.exists()) return 0L
        if (file.isFile) return file.length()
        var total = 0L
        file.listFiles()?.forEach { child ->
            total += dirSizeBytes(child)
        }
        return total
    }

    override fun onDestroy() {
        mediaExecutor.shutdown()
        cancellation?.cancel()
        completeAuth(false)
        super.onDestroy()
    }

}
