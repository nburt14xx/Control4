package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 7 · Aero x Nothing "dock". Focused show fills the screen; thumbnails mid-screen; glass app dock. */
class Option7Dock : HomeScreen {
    private val red = 0xFFD71921.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        var item: HomeItem? = model.continueWatching.firstOrNull()
        var appName: String? = null
        var appIdx = 0
        lateinit var bg: Deco
        bg = Deco(ctx) { c, w, h ->
            c.drawColor(Color.BLACK)
            val it = item
            if (it != null) {
                c.poster(rr(0f, 0f, w, h), it, 0f)
                c.drawRect(0f, 0f, w, h, grad(hgrad(0f, w * 0.75f, 0xD9000000.toInt(), 0x00000000)))
                c.drawRect(0f, 0f, w, h, grad(vgrad(h * 0.35f, h, 0x00000000, 0xF2000000.toInt())))
                c.drawRect(0f, 0f, w, 110f, grad(vgrad(0f, 110f, 0x99000000.toInt(), 0)))
                c.dots(it.appLabel.uppercase(), 48f, 128f, 2.8f, Color.WHITE)
                c.label(it.title, 46f, 200f, type(Color.WHITE, 44f, Kit.LIGHT), 560f)
                c.label(it.subtitle, 48f, 228f, type(0xFFD6D6D6.toInt(), 16f), 560f)
                c.drawLine(48f, 252f, 328f, 252f, line(0x55FFFFFF, 3f))
                c.drawLine(48f, 252f, 48f + 280f * it.progress / 100f, 252f, line(red, 3f))
                c.drawText("${it.progress}%", 342f, 257f, type(Color.WHITE, 14f, Kit.MONO))
            }
            c.dots(clockText(model.clock), 912f - dotWidth(clockText(model.clock), 4f), 34f, 4f, Color.WHITE, 0, 0.38f)
            c.drawText(model.date.uppercase(), 912f, 82f, type(0xFFD0D0D0.toInt(), 13f, Kit.MONO, 0.12f, Paint.Align.RIGHT))
            // dock glass
            val dock = rr(84f, 436f, 876f, 508f)
            c.rrect(dock, 24f, grad(vgrad(dock.top, dock.bottom, 0x4DFFFFFF, 0x1FFFFFFF)))
            c.gloss(dock, 24f, 50)
            c.rrect(dock, 24f, line(0x66FFFFFF, 1f))
            // name tag above the focused dock app
            val n = appName
            if (n != null) {
                val cx = 96f + appIdx * 64f + 32f
                val tw = type(Color.BLACK, 14f, Kit.MED).measureText(n) + 24f
                val tag = rr(cx - tw / 2, 396f, cx + tw / 2, 422f)
                c.rrect(tag, 13f, fill(Color.WHITE))
                c.drawText(n, cx, 414f, type(Color.BLACK, 14f, Kit.MED, 0f, Paint.Align.CENTER))
            }
        }
        s.put(bg, 0f, 0f, 960f, 540f)

        s.put(Tile(ctx, 200f, 54f, "search", onClick = actions::search) { c, w, h, f ->
            val r = rr(8f, 8f, w - 8f, h - 8f)
            if (f > 0f) c.glow(r, 19f, Color.WHITE, 6f * f, 110)
            c.rrect(r, 19f, fill(mix(0x38FFFFFF, Color.WHITE, f)))
            c.gloss(r, 19f, 40)
            c.rrect(r, 19f, line(mix(0x77FFFFFF, Color.WHITE, f), 1f))
            val ink = mix(Color.WHITE, Color.BLACK, f)
            c.magnifier(r.left + 22f, h / 2, 16f, ink, 1.9f)
            c.drawText("Search", r.left + 40f, h / 2 + 5.5f, type(ink, 16f, Kit.MED))
        }, 40f, 24f, 200f, 54f)
        s.put(Tile(ctx, 54f, 54f, "settings", onClick = actions::openSettings) { c, w, h, f ->
            val r = rr(8f, 8f, w - 8f, h - 8f)
            if (f > 0f) c.glow(r, 19f, Color.WHITE, 6f * f, 110)
            c.rrect(r, 19f, fill(mix(0x38FFFFFF, Color.WHITE, f)))
            c.rrect(r, 19f, line(mix(0x77FFFFFF, Color.WHITE, f), 1f))
            c.cog(w / 2, h / 2, 19f, mix(Color.WHITE, Color.BLACK, f), 1.6f)
        }, 236f, 24f, 54f, 54f)

        model.continueWatching.forEachIndexed { i, it ->
            s.put(Tile(ctx, 144f, 112f, "cw:$i", { on -> if (on) { item = it; bg.invalidate() } }, { actions.openItem(it) }) { c, w, h, f ->
                val th = rr(9f, 12f, w - 9f, 12f + (w - 18f) * 9f / 16f)
                c.scaled(1f + 0.09f * f, w / 2, th.centerY()) {
                    c.shadow(th, 7f, 3f, 6f, 90)
                    if (f > 0f) c.glow(th, 7f, Color.WHITE, 7f * f, 110)
                    c.poster(th, it, 7f)
                    c.rrect(th, 7f, fill(a(Color.BLACK, (90 * (1 - f)).toInt())))
                    c.rrect(th, 7f, line(mix(0x55FFFFFF, Color.WHITE, f), 1f + 2f * f))
                }
                c.drawLine(9f, h - 8f, w - 9f, h - 8f, line(0x44FFFFFF, 2f))
                c.drawLine(9f, h - 8f, 9f + (w - 18f) * it.progress / 100f, h - 8f, line(red, 2f + f))
            }, 39f + i * 147f, 288f, 144f, 112f)
        }

        model.apps.forEachIndexed { i, app ->
            s.put(Tile(ctx, 64f, 84f, "app:$i", { on -> appName = if (on) app.label else if (appName == app.label) null else appName; appIdx = if (on) i else appIdx; bg.invalidate() }, { actions.openApp(app) }) { c, w, h, f ->
                val sz = 46f * (1f + 0.24f * f)
                val r = rr(w / 2 - sz / 2, 62f - sz - 8f * f, w / 2 + sz / 2, 62f - 8f * f)
                c.shadow(r, 11f, 2f + 3f * f, 3f + 4f * f, 90)
                c.appFace(r, app, 11f + 2f * f)
                c.gloss(r, 11f + 2f * f, 90)
                c.rrect(r, 11f + 2f * f, line(mix(0x66FFFFFF, Color.WHITE, f), 1f + 1.6f * f))
                if (f > 0f) c.drawCircle(w / 2, 70f, 2.4f, fill(a(Color.WHITE, (255 * f).toInt())))
            }, 96f + i * 64f, 428f, 64f, 84f)
        }
        return s
    }
}
