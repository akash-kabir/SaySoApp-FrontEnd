@file:Suppress("DEPRECATION")
package com.kiazzen.notifications

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.os.Bundle
import android.content.Intent
import android.os.Build
import android.test.InstrumentationTestCase

class ChatNotificationsTest : InstrumentationTestCase() {
    fun testPerChatHistoryAndPrivacy() {
        val ctx = instrumentation.targetContext
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel("sayso_messages", "Test", 3))
        }
        val tap = PendingIntent.getActivity(ctx, 1, Intent(Intent.ACTION_MAIN), PendingIntent.FLAG_IMMUTABLE)
        val reply = PendingIntent.getActivity(ctx, 2, Intent(Intent.ACTION_MAIN), PendingIntent.FLAG_IMMUTABLE)
        // Android can add its own app-level summary above conversation cards.
        fun cards() = nm.activeNotifications.filter {
            (it.notification.flags and Notification.FLAG_GROUP_SUMMARY) == 0
        }
        fun send(chat: String, id: String, sender: String) {
            ChatNotifications.incoming(ctx, "owner", chat, id, "Chat", sender, System.currentTimeMillis(), tap, sender, reply)
        }
        fun messages(chat: String): List<String> {
            val card = nm.activeNotifications.single { it.tag == chat }.notification
            val lines = card.extras.getParcelableArray(Notification.EXTRA_MESSAGES) ?: return emptyList()
            return lines.map { (it as android.os.Bundle).getCharSequence("text").toString() }
        }
        fun waitFor(condition: () -> Boolean) {
            repeat(60) {
                if (condition()) return
                Thread.sleep(100)
            }
            fail("Notification update timed out")
        }
        fun answer(card: Notification, text: String) {
            val action = card.actions.first()
            val input = action.remoteInputs.single()
            val result = Intent()
            RemoteInput.addResultsToIntent(arrayOf(input), result, Bundle().apply { putCharSequence(input.resultKey, text) })
            action.actionIntent.send(ctx, 0, result)
        }
        val handler = ChatNotificationsPlugin.reply
        val replies = java.util.concurrent.CopyOnWriteArrayList<Map<String, String>>()
        ChatNotificationsPlugin.reply = { _, args, done ->
            replies.add(args)
            done(args["text"] != "offline error")
        }
        ChatNotifications.session(ctx, "owner")
        ChatNotifications.privacy(ctx, "owner", false)
        try {
            ChatNotifications.preview(ctx, "owner", "alex", "1", "first")
            send("alex", "1", "Alex")
            send("alex", "2", "Alex")
            send("alex", "2", "Alex")
            ChatNotifications.preview(ctx, "owner", "alex", "2", "second")
            ChatNotifications.preview(ctx, "owner", "group_test", "3", "hello")
            send("group_test", "3", "Alex")
            send("group_test", "4", "Pat")
            waitFor { cards().size == 2 }
            assertEquals(listOf("alex", "group_test"), cards().map { it.tag }.sorted())
            assertEquals(listOf("first", "second"), messages("alex"))
            assertEquals(listOf("hello", "New message"), messages("group_test"))
            ChatNotifications.preview(ctx, "owner", "group_test", "4", "world")
            ChatNotifications.preview(ctx, "other", "alex", "2", "wrong account")
            waitFor { messages("group_test").lastOrNull() == "world" }
            assertEquals(listOf("hello", "world"), messages("group_test"))
            assertEquals(listOf("first", "second"), messages("alex"))
            val direct = cards().single { it.tag == "alex" }.notification
            assertNotNull(direct.getLargeIcon())
            assertEquals(listOf("Reply", "Mark as read"), direct.actions.map { it.title.toString() })
            assertEquals(tap, direct.contentIntent)
            assertNotNull(direct.actions.first().remoteInputs)
            ChatNotifications.read(ctx, "other", "alex", "2")
            assertTrue(ChatNotifications.reads(ctx, "owner").isEmpty())
            answer(direct, "  test direct  ")
            waitFor { cards().size == 1 }
            assertEquals("test direct", replies.single()["text"])
            assertEquals("alex", replies.single()["chat"])
            assertEquals("owner", replies.single()["owner"])
            ChatNotifications.preview(ctx, "owner", "alex", "2", "late")
            Thread.sleep(400)
            assertEquals("group_test", cards().single().tag)
            assertEquals(listOf("1", "2"), ChatNotifications.reads(ctx, "owner")["alex"])
            ChatNotifications.complete(ctx, "owner", "alex", "2")
            assertTrue(ChatNotifications.reads(ctx, "owner").isEmpty())
            answer(cards().single().notification, "group answer")
            waitFor { cards().isEmpty() }
            assertEquals("group_test", replies.last()["chat"])
            assertEquals("group answer", replies.last()["text"])
            assertEquals(listOf("3", "4"), ChatNotifications.reads(ctx, "owner")["group_test"])
            send("other", "6", "Other")
            waitFor { cards().size == 1 }
            answer(cards().single().notification, "offline error")
            waitFor { cards().singleOrNull()?.notification?.actions?.firstOrNull()?.title == "Open chat" }
            assertEquals(reply, cards().single().notification.actions.first().actionIntent)
            assertFalse(ChatNotifications.reads(ctx, "owner").containsKey("other"))
            cards().single().notification.actions.last().actionIntent.send()
            waitFor { cards().isEmpty() }
            assertEquals(listOf("6"), ChatNotifications.reads(ctx, "owner")["other"])
            ChatNotifications.privacy(ctx, "owner", true)
            assertTrue(ChatNotifications.reads(ctx, "owner").isEmpty())
            send("sam", "5", "Sam")
            ChatNotifications.preview(ctx, "owner", "sam", "5", "hidden")
            waitFor { cards().singleOrNull()?.tag == "sam" }
            assertEquals(emptyList<String>(), messages("sam"))
            assertTrue(cards().single().notification.actions.isNullOrEmpty())
            answer(direct, "stale reply")
            Thread.sleep(250)
            assertEquals(3, replies.size)
            assertEquals("New message", cards().single().notification.extras.getString(Notification.EXTRA_TEXT))
        } finally {
            ChatNotificationsPlugin.reply = handler
            ChatNotifications.session(ctx, "")
        }
    }
}
