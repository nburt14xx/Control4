package dev.shieldbridge

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * Fetches poster art once and serves it from disk afterwards, so Control4
 * touch screens load every image from the LAN and never talk to a streaming
 * service's CDN directly.
 *
 * Every picture is stored re-encoded as a JPEG no larger than [MAX_SIDE]
 * pixels on its longest side (0.2.15). Apps hand Watch Next posters over as
 * WebP, PNG or full-size 4K files behind content:// addresses with no real
 * type; the phone app's web view showed those, but the T4 touch screen's web
 * view did not (only Netflix and Internet Archive pictures, which were already
 * small JPEGs). The Now Playing picture, always a small JPEG, worked there too.
 * A picture Android cannot decode is kept as it came.
 */
class ArtCache(ctx: Context) {
    private val dir = File(ctx.cacheDir, "art").apply { mkdirs() }
    private val resolver = ctx.contentResolver

    data class Entry(val file: File, val mime: String)

    @Synchronized
    fun get(uri: String): Entry? {
        val key = sha1(KEY_PREFIX + uri)
        val data = File(dir, "$key.bin")
        val meta = File(dir, "$key.type")
        if (data.exists() && data.length() > 0) {
            val mime = if (meta.exists()) meta.readText().trim() else "image/jpeg"
            data.setLastModified(System.currentTimeMillis())
            return Entry(data, mime)
        }
        val fetched = fetch(uri) ?: return null
        val tmp = File(dir, "$key.tmp")
        try {
            fetched.first.use { input -> FileOutputStream(tmp).use { out -> input.copyTo(out) } }
            if (tmp.length() == 0L) {
                tmp.delete()
                return null
            }
            var mime = fetched.second
            if (toJpeg(tmp, data)) {
                tmp.delete()
                mime = "image/jpeg"
            } else {
                data.delete()
                tmp.renameTo(data)
            }
            meta.writeText(mime)
            prune()
            return Entry(data, mime)
        } catch (e: Exception) {
            tmp.delete()
            return null
        }
    }

    /** Decode [src] (any format Android reads), shrink it to fit MAX_SIDE, write a JPEG to [dest]. */
    private fun toJpeg(src: File, dest: File): Boolean {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(src.path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return false
            val opts = BitmapFactory.Options().apply {
                inSampleSize = sampleSize(bounds.outWidth, bounds.outHeight, MAX_SIDE)
            }
            val decoded = BitmapFactory.decodeFile(src.path, opts) ?: return false
            val (w, h) = fitSize(decoded.width, decoded.height, MAX_SIDE)
            val scaled = if (w != decoded.width || h != decoded.height) Bitmap.createScaledBitmap(decoded, w, h, true) else decoded
            val ok = FileOutputStream(dest).use { out -> scaled.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, out) }
            if (scaled !== decoded) scaled.recycle()
            decoded.recycle()
            ok && dest.length() > 0
        } catch (e: Throwable) {   // OutOfMemoryError on a huge picture included
            dest.delete()
            false
        }
    }

    /** Returns stream + mime type, or null when the source cannot be read. */
    private fun fetch(uri: String): Pair<InputStream, String>? {
        return try {
            if (uri.startsWith("content://") || uri.startsWith("android.resource://") || uri.startsWith("file://")) {
                val parsed = Uri.parse(uri)
                val stream = resolver.openInputStream(parsed) ?: return null
                val mime = resolver.getType(parsed) ?: "image/png"
                Pair(stream, mime)
            } else {
                val conn = URL(uri).openConnection() as HttpURLConnection
                conn.connectTimeout = 8000
                conn.readTimeout = 15000
                conn.instanceFollowRedirects = true
                conn.setRequestProperty("User-Agent", "ShieldBridge/1.0")
                if (conn.responseCode !in 200..299) {
                    conn.disconnect()
                    return null
                }
                val mime = conn.contentType?.substringBefore(';')?.trim()?.ifEmpty { null } ?: "image/jpeg"
                Pair(conn.inputStream, mime)
            }
        } catch (e: Exception) {
            null
        }
    }

    /** Keep the cache to a sane size: drop least-recently-used files past the limit. */
    private fun prune(maxFiles: Int = 400) {
        val files = dir.listFiles { f -> f.name.endsWith(".bin") } ?: return
        if (files.size <= maxFiles) return
        files.sortBy { it.lastModified() }
        for (f in files.take(files.size - maxFiles)) {
            f.delete()
            File(dir, f.name.removeSuffix(".bin") + ".type").delete()
        }
    }

    companion object {
        /** Longest side of a stored picture, in pixels. Cards on a 1920 x 1200 T4 are well under this. */
        const val MAX_SIDE = 720
        const val JPEG_QUALITY = 85
        /** Changes the cache keys, so pictures stored as they came by 0.2.14 and older are fetched again. */
        private const val KEY_PREFIX = "jpeg720:"

        /** Largest power of two that keeps the decoded picture at least [max] on its longest side. */
        fun sampleSize(w: Int, h: Int, max: Int): Int {
            var n = 1
            while (maxOf(w, h) / (n * 2) >= max) n *= 2
            return n
        }

        /** Width and height scaled down (never up) so the longest side is at most [max]. */
        fun fitSize(w: Int, h: Int, max: Int): Pair<Int, Int> {
            val long = maxOf(w, h)
            if (long <= max) return Pair(w, h)
            return Pair(maxOf(1, Math.round(w.toDouble() * max / long).toInt()), maxOf(1, Math.round(h.toDouble() * max / long).toInt()))
        }
    }

    private fun sha1(s: String): String {
        val md = MessageDigest.getInstance("SHA-1")
        return md.digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
    }
}
