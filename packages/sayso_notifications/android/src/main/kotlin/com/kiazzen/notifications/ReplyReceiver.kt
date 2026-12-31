package com.kiazzen.notifications

import android.app.KeyguardManager
import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper

class ReplyReceiver : BroadcastReceiver() {
    companion object {
        private const val TEXT = "sayso.reply"
        private val sending = mutableSetOf<Uri>()
        private val main = Handler(Looper.getMainLooper())

        @Suppress("DEPRECATION")
        fun action(ctx: Context, owner: String, chat: String, last: String): Notification.Action {
            // RemoteInput needs a mutable pending intent. Its destination and
            // thread identity are fixed in the explicit component and URI.
            val uri = Uri.Builder().scheme("sayso").authority("reply")
                .appendPath(owner).appendPath(chat).appendPath(last).build()
            val intent = Intent(ctx, ReplyReceiver::class.java).setData(uri)
            val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val send = PendingIntent.getBroadcast(ctx, 0, intent, flags)
            val input = RemoteInput.Builder(TEXT).setLabel("Reply").build()
            val action = Notification.Action.Builder(android.R.drawable.ic_menu_send, "Reply", send)
                .addRemoteInput(input)
            if (Build.VERSION.SDK_INT >= 28) action.setSemanticAction(Notification.Action.SEMANTIC_ACTION_REPLY)
            if (Build.VERSION.SDK_INT >= 31) action.setAuthenticationRequired(true)
            return action.build()
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val uri = intent.data ?: return
        val parts = uri.pathSegments
        if (parts.size != 3 || uri.authority != "reply") return
        val (owner, chat, last) = parts
        val ctx = context.applicationContext
        val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(TEXT)?.toString()?.trim()
        if (!ChatNotifications.canReply(ctx, owner, chat, last)) return
        if (text.isNullOrBlank() || ctx.getSystemService(KeyguardManager::class.java).isDeviceLocked) {
            ChatNotifications.finishReply(ctx, owner, chat, last, false)
            return
        }
        if (!sending.add(uri)) return
        val result = goAsync()
        var finished = false
        fun complete(queued: Boolean) {
            if (finished) return
            finished = true
            sending.remove(uri)
            try {
                ChatNotifications.finishReply(ctx, owner, chat, last, queued)
            } finally {
                result.finish()
            }
        }
        // Keep the broadcast alive only until the encrypted outbox accepts
        // the message. A network acknowledgement is not required here.
        val timeout = Runnable { complete(false) }
        main.postDelayed(timeout, 9000)
        ChatNotificationsPlugin.reply(ctx, mapOf("owner" to owner, "chat" to chat,
            "last" to last, "text" to text)) { queued ->
            main.removeCallbacks(timeout)
            complete(queued)
        }
    }
}
