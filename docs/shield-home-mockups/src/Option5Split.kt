package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 5 · Nothing x Aero. Smoked-glass preview on the left, list and app grid on the right, orange accent. */
class Option5Split : HomeScreen {
    private val orange = 0xFFFF5A1F.toInt()
    private val dim = 0xFF8C9096.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        var item: HomeItem? = model.continueWatching.firstOrNull()
        var app: HomeApp? = null
        var mode = 0 // 0 item, 1 app, 2 search, 3 settings
        lateinit var pane: Deco
        fun show(m: Int, i: HomeItem? = null, ap: HomeApp? = null): (Boolean) -> Unit = { on ->
            if (on) { mode = m; if (i != null) item = i; app = ap; pane.invalidate() }
        }

        s.put(Deco(ctx) { c, w, h ->
            c.drawRect(0f, 0f, w, h, grad(vgrad(0f, h, 0xFF0B0C0F.toInt(), 0xFF050506.toInt())))
            // faint circuit line-art
            val p = line(0x12FFFFFF, 1f)
            val tr = arrayOf(floatArrayOf(0f, 70f, 120f, 70f, 150f, 100f, 150f, 250f, 200f, 300f, 430f, 300f),
                floatArrayOf(960f, 500f, 820f, 500f, 790f, 470f, 600f, 470f, 570f, 440f, 570f, 290f, 440f, 290f),
                floatArrayOf(300f, 540f, 300f, 430f, 340f, 390f, 520f, 390f), floatArrayOf(700f, 0f, 700f, 40f, 740f, 80f, 960f, 80f),
                floatArrayOf(0f, 420f, 60f, 420f, 100f, 460f, 100f, 540f))
            for (t in tr) {
                val path = Path().apply { moveTo(t[0], t[1]); for (i in 2 until t.size step 2) lineTo(t[i], t[i + 1]) }
                c.drawPath(path, p)
                c.drawCircle(t[t.size - 2], t[t.size - 1], 3f, line(0x1FFFFFFF, 1f))
            }
            c.dots(clockText(model.clock), 912f - dotWidth(clockText(model.clock), 3.4f), 32f, 3.4f, Color.WHITE, 0, 0.38f)
            c.drawText(model.date.uppercase(), 912f - dotWidth(clockText(model.clock), 3.4f) - 14f, 51f, type(dim, 13f, Kit.MONO, 0.1f, Paint.Align.RIGHT))
            c.drawText("CONTINUE WATCHING", 452f, 88f, type(dim, 13f, Kit.MONO, 0.14f))
            c.drawText("APPS", 452f, 312f, type(dim, 13f, Kit.MONO, 0.14f))
        }, 0f, 0f, 960f, 540f)

        pane = Deco(ctx) { c, w, h ->
            val r = rr(0f, 0f, w, h)
            c.rrect(r, 20f, grad(vgrad(0f, h, 0x30FFFFFF, 0x12FFFFFF)))
            c.drawLine(24f, 1f, w - 24f, 1f, line(0x55FFFFFF, 1f))
            c.rrect(rr(0.5f, 0.5f, w - 0.5f, h - 0.5f), 20f, line(0x30FFFFFF, 1f))
            val art = rr(18f, 18f, w - 18f, 18f + (w - 36f) * 9f / 16f)
            val it = item
            val ap = app
            when {
                mode == 1 && ap != null -> {
                    c.appFace(art, ap, 10f, name = true); c.gloss(art, 10f, 40)
                    c.dots("APP", 18f, art.bottom + 24f, 2.6f, orange)
                    c.label(ap.label, 18f, art.bottom + 84f, type(Color.WHITE, 30f, Kit.LIGHT), w - 36f)
                    c.drawText("Press OK to open", 18f, art.bottom + 110f, type(dim, 14f))
                    c.drawText("Hold OK to move or hide", 18f, h - 22f, type(dim, 13f, Kit.MONO))
                }
                mode >= 2 -> {
                    c.rrect(art, 10f, fill(0x14FFFFFF))
                    if (mode == 2) c.magnifier(art.centerX(), art.centerY(), 70f, Color.WHITE, 4f) else c.cog(art.centerX(), art.centerY(), 80f, Color.WHITE, 4f)
                    c.dots(if (mode == 2) "FIND" else "SETUP", 18f, art.bottom + 24f, 2.6f, orange)
                    c.drawText(if (mode == 2) "Search" else "Settings", 18f, art.bottom + 84f, type(Color.WHITE, 30f, Kit.LIGHT))
                    c.drawText(if (mode == 2) "Movies, shows, apps — or hold the mic button" else "Shield system settings", 18f, art.bottom + 110f, type(dim, 14f))
                }
                it != null -> {
                    c.poster(art, it, 10f); c.gloss(art, 10f, 40)
                    c.dots(it.appLabel.uppercase(), 18f, art.bottom + 24f, 2.6f, orange)
                    c.label(it.title, 18f, art.bottom + 84f, type(Color.WHITE, 30f, Kit.LIGHT), w - 36f)
                    c.label(it.subtitle, 18f, art.bottom + 110f, type(0xFFC4C8CE.toInt(), 15f), w - 36f)
                    val y = art.bottom + 140f
                    c.drawLine(18f, y, w - 18f - 52f, y, line(0x33FFFFFF, 3f))
                    c.drawLine(18f, y, 18f + (w - 36f - 52f) * it.progress / 100f, y, line(orange, 3f))
                    c.drawText("${it.progress}%", w - 18f, y + 5f, type(Color.WHITE, 14f, Kit.MONO, 0f, Paint.Align.RIGHT))
                    c.drawText("Press OK to resume", 18f, h - 22f, type(dim, 13f, Kit.MONO))
                }
            }
        }
        s.put(pane, 48f, 27f, 372f, 486f)

        fun pill(tag: String, w0: Float, text: String?, m: Int, onClick: () -> Unit, icon: (Canvas, Float, Float, Int) -> Unit) =
            Tile(ctx, w0, 44f, tag, show(m), onClick) { c, w, h, f ->
                val r = rr(6f, 6f, w - 6f, h - 6f)
                if (f > 0f) c.glow(r, 16f, orange, 5f * f, 120)
                c.rrect(r, 16f, fill(mix(0x1FFFFFFF, Color.WHITE, f)))
                c.rrect(r, 16f, line(mix(0x40FFFFFF, Color.WHITE, f), 1f))
                val ink = mix(Color.WHITE, Color.BLACK, f)
                icon(c, r.left + 17f, h / 2, ink)
                if (text != null) c.drawText(text, r.left + 34f, h / 2 + 5f, type(ink, 14f, Kit.MED))
            }
        s.put(pill("search", 130f, "Search", 2, actions::search) { c, x, y, col -> c.magnifier(x, y, 15f, col, 1.8f) }, 446f, 22f, 130f, 44f)
        s.put(pill("settings", 46f, null, 3, actions::openSettings) { c, x, y, col -> c.cog(x, y, 16f, col, 1.5f) }, 574f, 22f, 46f, 44f)

        val rows = model.continueWatching.mapIndexed { i, it ->
            Tile(ctx, 472f, 50f, "cw:$i", show(0, it), { actions.openItem(it) }) { c, w, h, f ->
                val r = rr(4f, 3f, w - 4f, h - 3f)
                if (f > 0f) { c.glow(r, 10f, Color.WHITE, 4f * f, 70) }
                c.rrect(r, 10f, fill(mix(0x12FFFFFF, Color.WHITE, f)))
                val th = rr(r.left + 5f, r.top + 5f, r.left + 5f + (r.height() - 10f) * 16f / 9f, r.bottom - 5f)
                c.poster(th, it, 5f)
                val ink = mix(Color.WHITE, Color.BLACK, f)
                c.label(it.title, th.right + 12f, h / 2 - 2f, type(ink, 16f, Kit.MED), w - th.right - 90f)
                c.label("${it.appLabel} · ${it.subtitle}", th.right + 12f, h / 2 + 15f, type(mix(dim, 0xFF45484C.toInt(), f), 13f), w - th.right - 90f)
                val bx = w - 68f
                c.drawLine(bx, h / 2, bx + 48f, h / 2, line(mix(0x33FFFFFF, 0x33000000, f), 3f))
                c.drawLine(bx, h / 2, bx + 48f * it.progress / 100f, h / 2, line(orange, 3f))
            }
        }
        s.put(vcol(ctx, rows), 440f, 96f, 472f, 200f)

        model.apps.forEachIndexed { i, ap ->
            val col = i % 4; val row = i / 4
            s.put(Tile(ctx, 118f, 66f, "app:$i", show(1, ap = ap), { actions.openApp(ap) }) { c, w, h, f ->
                val r = rr(7f, 5f, w - 7f, h - 5f)
                c.scaled(1f + 0.08f * f, w / 2, h / 2) {
                    if (f > 0f) c.glow(r, 8f, Color.WHITE, 6f * f, 90)
                    c.appFace(r, ap, 8f, sat = 0.25f + 0.75f * f, name = true)
                    c.rrect(r, 8f, fill(a(Color.BLACK, (110 * (1 - f)).toInt())))
                    c.rrect(r, 8f, line(mix(0x26FFFFFF, Color.WHITE, f), 1f + 1.8f * f))
                }
            }, 437f + col * 118f, 320f + row * 66f, 118f, 66f)
        }
        return s
    }
}
