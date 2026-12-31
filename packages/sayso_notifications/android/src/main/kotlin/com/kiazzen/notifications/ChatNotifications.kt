package com.kiazzen.notifications

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Person
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper

// Android owns the visible history. No decrypted messages go into preferences
// or launch intents. A dismissed card cannot be revived by a late preview.
@Suppress("DEPRECATION")
object ChatNotifications {
    private const val CHANNEL = "sayso_messages"
    private const val OWNER = "owner"
    private const val LOCKED = "locked"
    private const val LIMIT = 8
    private const val ID = 1
    private val handler = Handler(Looper.getMainLooper())
    private val pending = mutableMapOf<String, Card>()
    private const val READ = "read:"
    // FlutterFire and the Android service can run in either order.
    private val early = linkedMapOf<Pair<String, String>, String>()

    private fun allowed(ctx: Context, owner: String) =
        active(ctx, owner) && !prefs(ctx).getBoolean(LOCKED, true)

    private fun reset(ctx: Context) {
        pending.clear()
        early.clear()
        manager(ctx).cancelAll()
        val editor = prefs(ctx).edit()
        prefs(ctx).all.keys.filter { it.startsWith(READ) }.forEach { editor.remove(it) }
        editor.apply()
    }

    private class Card(val title: String, val tap: PendingIntent, val rows: ArrayList<Bundle>,
                       val count: Int, val reply: PendingIntent, val alert: Boolean = false,
                       var changed: Boolean = false, var fallback: Boolean = false)

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("sayso_push", Context.MODE_PRIVATE)
    private fun manager(ctx: Context) = ctx.getSystemService(NotificationManager::class.java)
    private fun active(ctx: Context, owner: String) =
        owner.isNotBlank() && prefs(ctx).getString(OWNER, null) == owner

    @Synchronized fun session(ctx: Context, owner: String) {
        if (active(ctx, owner)) return
        reset(ctx)
        check(prefs(ctx).edit().putString(OWNER, owner).putBoolean(LOCKED, true).commit())
    }

    @Synchronized fun privacy(ctx: Context, owner: String, locked: Boolean, palette: String? = null) {
        if (!active(ctx, owner)) return
        if (locked && !prefs(ctx).getBoolean(LOCKED, true)) {
            reset(ctx)
        }
        prefs(ctx).edit().putBoolean(LOCKED, locked).apply {
            if (palette != null) putString("palette", palette)
        }.apply()
    }

    @Synchronized fun clear(ctx: Context, owner: String, chat: String) {
        if (!active(ctx, owner) || chat.isBlank()) return
        pending.remove(chat)
        early.keys.removeAll { it.first == chat }
        manager(ctx).cancel(chat, ID)
    }

    @Synchronized fun canReply(ctx: Context, owner: String, chat: String, last: String): Boolean {
        if (!allowed(ctx, owner)) return false
        val card = pending[chat] ?: displayed(ctx, chat) ?: return false
        return !card.fallback && card.rows.any { it.getString("id") == last }
    }

    @Synchronized fun finishReply(ctx: Context, owner: String, chat: String, last: String, queued: Boolean) {
        if (!allowed(ctx, owner)) return
        val card = pending[chat] ?: displayed(ctx, chat) ?: return
        if (card.rows.last().getString("id") != last) return // leave newer messages unread
        if (queued) {
            read(ctx, owner, chat, last)
        } else {
            card.fallback = true
            card.changed = true
            schedule(ctx, chat, card)
        }
    }

    @Synchronized fun read(ctx: Context, owner: String, chat: String, last: String) {
        if (!allowed(ctx, owner)) return
        val card = pending[chat] ?: displayed(ctx, chat) ?: return
        if (card.rows.last().getString("id") != last) return
        // A cold receiver cannot open the UI isolate's encrypted history.
        // Keep only IDs until that isolate confirms the read.
        val ids = (prefs(ctx).getString(READ + chat, "").orEmpty().split(',') +
            card.rows.mapNotNull { it.getString("id") }).filter { it.isNotEmpty() }.distinct().takeLast(128)
        prefs(ctx).edit().putString(READ + chat, ids.joinToString(",")).apply()
        clear(ctx, owner, chat)
        ChatNotificationsPlugin.signal("read")
    }

    @Synchronized fun reads(ctx: Context, owner: String): Map<String, List<String>> {
        if (!allowed(ctx, owner)) return emptyMap()
        return prefs(ctx).all.filterKeys { it.startsWith(READ) }
            .mapKeys { it.key.removePrefix(READ) }.mapValues { it.value.toString().split(',') }
    }

    @Synchronized fun complete(ctx: Context, owner: String, chat: String, last: String?) {
        if (!allowed(ctx, owner)) return
        if (prefs(ctx).getString(READ + chat, null)?.substringAfterLast(',') == last)
            prefs(ctx).edit().remove(READ + chat).apply()
    }

    private fun displayed(ctx: Context, chat: String): Card? {
        val n = manager(ctx).activeNotifications.firstOrNull { it.tag == chat && it.id == ID }
            ?.notification ?: return null
        val rows = n.extras.getParcelableArrayList<Bundle>("sayso.rows") ?: return null
        val tap = n.contentIntent ?: return null
        return Card(n.extras.getString("sayso.title") ?: return null,
            tap, rows, n.number, n.extras.getParcelable<PendingIntent>("sayso.openReply") ?: tap,
            fallback = n.extras.getBoolean("sayso.fallback"))
    }

    @Synchronized fun incoming(ctx: Context, owner: String, chat: String, id: String,
                               title: String, sender: String, time: Long, tap: PendingIntent,
                               senderId: String = chat, reply: PendingIntent = tap) {
        if (!active(ctx, owner) || chat.isBlank() || id.isBlank() ||
            !manager(ctx).areNotificationsEnabled()) return
        val current = pending[chat] ?: displayed(ctx, chat)
        val rows = current?.rows ?: arrayListOf()
        if (rows.any { it.getString("id") == id }) return
        rows.add(Bundle().apply {
            putString("id", id)
            putString("sender", sender.take(80))
            putString("senderId", senderId)
            putString("body", early.remove(chat to id) ?: "New message")
            putLong("time", time)
        })
        rows.sortBy { it.getLong("time") }
        if (rows.size > LIMIT) rows.removeAt(0)
        val card = Card(title.take(100), tap, rows, (current?.count ?: 0) + 1, reply, alert = true)
        // Allow a local history hit to populate the first heads-up preview.
        // A network fetch never holds up the card beyond this short window.
        schedule(ctx, chat, card)
        if (allowed(ctx, owner)) ChatNotificationsPlugin.signal("lookup",
            mapOf("owner" to owner, "chat" to chat, "id" to id, "sender" to senderId))
    }

    @Synchronized fun preview(ctx: Context, owner: String, chat: String, id: String, body: String) {
        if (!allowed(ctx, owner) || body.isBlank() || body == "New message") return
        val card = pending[chat] ?: displayed(ctx, chat)
        val row = card?.rows?.firstOrNull { it.getString("id") == id }
        if (card == null || row == null) {
            val key = chat to id
            if (early.size >= 32) early.remove(early.keys.first())
            early[key] = body
            handler.postDelayed({ synchronized(this) { early.remove(key) } }, 15000)
            return
        }
        if (row.getString("body") == body) return
        row.putString("body", body)
        card.changed = true
        schedule(ctx, chat, card)
    }

    @Synchronized fun photo(ctx: Context, owner: String, chat: String, sender: String, photo: ByteArray) {
        if (!allowed(ctx, owner) || photo.size !in 1..49152) return
        val card = pending[chat] ?: displayed(ctx, chat) ?: return
        val row = card.rows.lastOrNull { it.getString("senderId") == sender } ?: return
        if (row.getByteArray("photo")?.contentEquals(photo) == true) return
        card.rows.filter { it.getString("senderId") == sender }.forEach { it.remove("photo") }
        row.putByteArray("photo", photo)
        card.changed = true
        schedule(ctx, chat, card)
    }

    private fun schedule(ctx: Context, chat: String, card: Card) {
        if (pending.put(chat, card) != null) return
        handler.postDelayed({
            synchronized(this) {
                val next = pending.remove(chat) ?: return@synchronized
                if (next.alert || (next.changed && displayed(ctx, chat) != null)) publish(ctx, chat, next)
            }
        }, 200)
    }

    private fun builder(ctx: Context): Notification.Builder {
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL)
                else Notification.Builder(ctx).setPriority(Notification.PRIORITY_HIGH)
        return b.setSmallIcon(ctx.applicationInfo.icon).setCategory(Notification.CATEGORY_MESSAGE)
    }

    private fun publish(ctx: Context, chat: String, card: Card) {
        val locked = prefs(ctx).getBoolean(LOCKED, true)
        val summary = if (card.count == 1) "New message" else "${card.count} new messages"
        val publicCard = builder(ctx).setContentTitle("SaySo").setContentText(summary).build()
        val b = builder(ctx).setContentTitle(if (locked) "SaySo" else card.title)
            .setContentText(summary).setContentIntent(card.tap).setAutoCancel(true)
            .setNumber(card.count).setOnlyAlertOnce(!card.alert)
            .setWhen(card.rows.last().getLong("time"))
            .setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(publicCard)
            .addExtras(Bundle().apply {
                putParcelableArrayList("sayso.rows", card.rows)
                putString("sayso.title", card.title)
                putParcelable("sayso.openReply", card.reply)
                putBoolean("sayso.fallback", card.fallback)
            })
        if (!locked) {
            val palette = prefs(ctx).getString("palette", null)?.split(',')?.mapNotNull { it.toIntOrNull() }.orEmpty()
            val bySender = card.rows.associateBy { it.getString("senderId") }
            val icons = bySender.mapValues { notificationAvatar(it.value, palette) }
            val last = card.rows.last()
            b.setLargeIcon(icons.getValue(last.getString("senderId")))
            val style = if (Build.VERSION.SDK_INT >= 28)
                Notification.MessagingStyle(Person.Builder().setName("You").build())
            else Notification.MessagingStyle("You")
            if (chat.startsWith("group_")) style.setConversationTitle(card.title)
            for (row in card.rows) {
                val sender = row.getString("senderId")
                if (Build.VERSION.SDK_INT >= 28) {
                    val person = Person.Builder().setKey(sender).setName(row.getString("sender"))
                        .setIcon(Icon.createWithBitmap(icons.getValue(sender))).build()
                    style.addMessage(Notification.MessagingStyle.Message(row.getString("body").orEmpty(), row.getLong("time"), person))
                } else style.addMessage(row.getString("body"), row.getLong("time"), row.getString("sender"))
            }
            b.setStyle(style)
            val readIntent = Intent(ctx, ReadReceiver::class.java)
                .setAction("sayso.read.$chat")
                .putExtra("owner", prefs(ctx).getString(OWNER, null))
                .putExtra("chat", chat).putExtra("last", last.getString("id"))
            val read = PendingIntent.getBroadcast(ctx, 0, readIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            if (card.fallback) {
                b.setSubText("Check reply in SaySo")
                b.addAction(Notification.Action.Builder(android.R.drawable.ic_menu_send, "Open chat", card.reply).build())
            } else {
                b.addAction(ReplyReceiver.action(ctx, prefs(ctx).getString(OWNER, null).orEmpty(),
                    chat, last.getString("id").orEmpty()))
            }
            val mark = Notification.Action.Builder(android.R.drawable.ic_menu_view, "Mark as read", read)
            if (Build.VERSION.SDK_INT >= 28) mark.setSemanticAction(Notification.Action.SEMANTIC_ACTION_MARK_AS_READ)
            if (Build.VERSION.SDK_INT >= 31) mark.setAuthenticationRequired(true)
            b.addAction(mark.build())
        }
        if (Build.VERSION.SDK_INT < 26 && card.alert) b.setDefaults(Notification.DEFAULT_SOUND)
        manager(ctx).notify(chat, ID, b.build())
    }
}
