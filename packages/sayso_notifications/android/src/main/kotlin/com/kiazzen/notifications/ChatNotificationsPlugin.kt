package com.kiazzen.notifications

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

// A background FlutterFire engine has no MainActivity to register its channels.
class ChatNotificationsPlugin : FlutterPlugin {
    private lateinit var channel: MethodChannel
    companion object {
        private var ui: MethodChannel? = null
        private val main = Handler(Looper.getMainLooper())
        private var host: FlutterEngine? = null
        private var warm: FlutterEngine? = null

        // Only one engine may own Hive. Reuse the app when it is backgrounded.
        // After process death, warm the same engine the next Activity will use.
        fun takeWarmEngine(): FlutterEngine? = warm.also { warm = null }
        fun attach(engine: FlutterEngine) { host = engine }
        fun detach(engine: FlutterEngine) {
            if (host === engine) host = null
        }

        internal var reply: (Context, Map<String, String>, (Boolean) -> Unit) -> Unit = ::dispatch

        private fun dispatch(ctx: Context, args: Map<String, String>, done: (Boolean) -> Unit) {
            val deadline = SystemClock.elapsedRealtime() + 5500
            fun deliver() {
                if (SystemClock.elapsedRealtime() >= deadline) return done(false)
                val channel = ui
                if (channel == null) {
                    main.postDelayed({ deliver() }, 100)
                    return
                }
                if (!ChatNotifications.canReply(ctx, args.getValue("owner"),
                        args.getValue("chat"), args.getValue("last"))) return done(false)
                channel.invokeMethod("reply", args, object : MethodChannel.Result {
                    override fun success(result: Any?) = done(result == true)
                    override fun error(code: String, message: String?, details: Any?) = done(false)
                    override fun notImplemented() = done(false)
                })
            }
            try {
                if (ui == null && host == null && warm == null) {
                    val engine = FlutterEngine(ctx.applicationContext)
                    warm = engine
                    engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
                }
                deliver()
            } catch (_: Exception) {
                warm?.destroy()
                warm = null
                done(false)
            }
        }
        fun signal(name: String, data: Map<String, String>? = null) {
            main.post { ui?.invokeMethod(name, data) }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "sayso/notifications")
        channel.setMethodCallHandler { call, result ->
            val owner = call.argument<String>("owner").orEmpty()
            val chat = call.argument<String>("chat").orEmpty()
            when (call.method) {
                "privacy" -> ChatNotifications.privacy(context, owner,
                    call.argument<Boolean>("locked") != false, call.argument<String>("palette"))
                "listen" -> ui = channel
                "stop" -> if (ui === channel) ui = null
                "reads" -> return@setMethodCallHandler result.success(ChatNotifications.reads(context, owner))
                "complete" -> ChatNotifications.complete(context, owner, chat, call.argument<String>("last"))
                "photo" -> ChatNotifications.photo(context, owner, chat, call.argument<String>("sender").orEmpty(),
                    call.argument<ByteArray>("photo") ?: byteArrayOf())
                "clear" -> ChatNotifications.clear(context, owner, chat)
                "preview" -> ChatNotifications.preview(context, owner, chat,
                    call.argument<String>("id").orEmpty(), call.argument<String>("text").orEmpty())
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (ui === channel) ui = null
        channel.setMethodCallHandler(null)
    }
}
