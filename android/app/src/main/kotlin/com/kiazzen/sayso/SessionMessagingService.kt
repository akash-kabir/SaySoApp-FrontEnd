package com.kiazzen.sayso

import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.RemoteMessage
import com.kiazzen.notifications.ChatNotifications
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

// Android can display notification payloads before Dart receives the message.
// Keep FlutterFire's token handling and gate only SaySo chat notifications.
class SessionMessagingService : FlutterFirebaseMessagingService() {
    override fun handleIntent(intent: Intent) {
        val type = intent.getStringExtra("type")
        if (type != "message" && type != "group_message") {
            super.handleIntent(intent)
            return
        }
        // FlutterFire's separate receiver handles Dart delivery and tap storage.
        // Letting Firebase also display this intent would create a second card.
        val process = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(process)
        if (process.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND &&
            !getSystemService(KeyguardManager::class.java).isKeyguardLocked) return
        val message = RemoteMessage(intent.extras ?: return)
        val data = message.data
        val owner = data["receiver_id"] ?: return
        val chat = data[if (type == "group_message") "group_id" else "sender_id"] ?: return
        val id = data["message_id"] ?: return
        val sender = data["sender_name"]?.ifBlank { null } ?: "SaySo"
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("google.message_id", message.messageId)
        val tap = PendingIntent.getActivity(this, id.hashCode(), open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val reply = PendingIntent.getActivity(this, id.hashCode(),
            Intent(open).setAction("com.kiazzen.sayso.REPLY").putExtra("replyChat", chat),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        ChatNotifications.incoming(applicationContext, owner, chat, id,
            message.notification?.title ?: sender, sender,
            message.sentTime.takeIf { it > 0 } ?: System.currentTimeMillis(), tap,
            data["sender_id"] ?: chat, reply)
    }

    companion object {
        fun setOwner(context: Context, owner: String) {
            ChatNotifications.session(context, owner)
            // The manifest setting covers new installations. Upgraded phones
            // may already have Play services displaying notifications directly.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val messaging = FirebaseMessaging.getInstance()
                if (messaging.isNotificationDelegationEnabled) {
                    messaging.setNotificationDelegationEnabled(false)
                }
            }
        }
    }
}
