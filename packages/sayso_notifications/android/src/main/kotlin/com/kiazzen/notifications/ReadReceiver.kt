package com.kiazzen.notifications

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

// Only the immutable action on a live SaySo card can request a read.
class ReadReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        ChatNotifications.read(context, intent.getStringExtra("owner") ?: return,
            intent.getStringExtra("chat") ?: return, intent.getStringExtra("last") ?: return)
    }
}
