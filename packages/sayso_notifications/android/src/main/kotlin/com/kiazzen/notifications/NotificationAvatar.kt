package com.kiazzen.notifications

import android.graphics.*
import android.os.Bundle

// Use the Flutter palette and the same positive 31-based hash as UserAvatar.
internal fun notificationAvatar(row: Bundle, palette: List<Int>): Bitmap {
    val name = row.getString("sender").orEmpty()
    val key = row.getString("senderId")?.ifBlank { null } ?: name
    val start = if (palette.size < 2) 0 else ((key.trim().hashCode() and Int.MAX_VALUE) % (palette.size / 2)) * 2
    val output = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(output)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    val photo = row.getByteArray("photo")?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
    if (photo != null) {
        val scale = 96f / minOf(photo.width, photo.height)
        paint.shader = BitmapShader(photo, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
            setLocalMatrix(Matrix().apply {
                setScale(scale, scale)
                postTranslate(48f - photo.width * scale / 2, 48f - photo.height * scale / 2)
            })
        }
    } else {
        paint.shader = LinearGradient(0f, 0f, 96f, 96f, palette.getOrNull(start) ?: 0xff668cdf.toInt(),
            palette.getOrNull(start + 1) ?: 0xff3456a2.toInt(), Shader.TileMode.CLAMP)
    }
    canvas.drawCircle(48f, 48f, 48f, paint)
    if (photo == null) {
        paint.shader = null
        paint.color = Color.WHITE
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textAlign = Paint.Align.CENTER
        paint.textSize = 42f
        val initial = Regex("[\\p{L}\\p{N}]").find(name)?.value?.uppercase() ?: "?"
        canvas.drawText(initial, 48f, 48f - (paint.ascent() + paint.descent()) / 2, paint)
    }
    return output
}
