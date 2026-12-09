package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 4 · Frutiger Aero-led. Glass shelves with reflections, glossy bubbles, sky and a lime horizon. */
class Option4Aero : HomeScreen {
    private val lime = 0xFFB6F03C.toInt()
    private val aqua = 0xFF7DE8FF.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        s.put(Deco(ctx) { c, w, h ->
            c.drawRect(0f, 0f, w, h, grad(vgrad(0f, h, 0xFF06367F.toInt(), 0xFF0F6FC6.toInt(), 0xFF1FA7D8.toInt(), 0xFF35C9C4.toInt())))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.5f, h + 60f, 420f, a(lime, 170), a(lime, 0))))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.12f, -40f, 420f, a(Color.WHITE, 70), a(Color.WHITE, 0))))
            // light swooshes
            for ((k, al) in intArrayOf(26, 16, 10).withIndex()) {
                val p = Path().apply { moveTo(-20f, 430f - k * 60f); cubicTo(260f, 300f - k * 50f, 620f, 560f - k * 70f, 980f, 330f - k * 60f) }
                c.drawPath(p, line(a(Color.WHITE, al), 26f - k * 6f))
            }
            // bubbles
            val bub = floatArrayOf(118f, 300f, 20f, 700f, 320f, 22f, 610f, 96f, 12f, 930f, 200f, 14f, 420f, 300f, 9f, 930f, 120f, 16f, 880f, 330f, 9f, 540f, 312f, 10f)
            for (i in bub.indices step 3) {
                val x = bub[i]; val y = bub[i + 1]; val r = bub[i + 2]
                c.drawCircle(x, y, r, grad(rgrad(x, y, r, a(Color.WHITE, 0), a(Color.WHITE, 12), a(Color.WHITE, 70))))
                c.drawCircle(x, y, r, line(a(Color.WHITE, 90), 0.8f))
                c.drawOval(rr(x - r * 0.55f, y - r * 0.72f, x + r * 0.1f, y - r * 0.3f), fill(a(Color.WHITE, 120)))
            }
            c.drawText(model.clock, 858f, 62f, type(Color.WHITE, 32f, Kit.LIGHT, 0f, Paint.Align.RIGHT).apply { setShadowLayer(6f, 0f, 2f, 0x55002A60) })
            c.drawText(model.date, 858f, 80f, type(a(Color.WHITE, 225), 13f, Kit.SANS, 0f, Paint.Align.RIGHT).apply { setShadowLayer(4f, 0f, 1f, 0x66002A60) })
            c.drawText("Continue Watching", 48f, 112f, type(Color.WHITE, 16f, Kit.MED).apply { setShadowLayer(4f, 0f, 1f, 0x66002A60) })
            c.drawText("Apps", 48f, 352f, type(Color.WHITE, 16f, Kit.MED).apply { setShadowLayer(4f, 0f, 1f, 0x66002A60) })
            // glass shelves
            for (y in floatArrayOf(262f, 446f)) {
                val p = Path().apply { moveTo(36f, y); lineTo(924f, y); lineTo(948f, y + 12f); lineTo(12f, y + 12f); close() }
                c.drawPath(p, grad(vgrad(y, y + 12f, a(Color.WHITE, 120), a(Color.WHITE, 30))))
                c.drawLine(36f, y, 924f, y, line(a(Color.WHITE, 220), 1f))
                c.drawRect(12f, y + 12f, 948f, y + 15f, grad(vgrad(y + 12f, y + 15f, a(0xFF003A70.toInt(), 80), 0)))
            }
        }, 0f, 0f, 960f, 540f)

        s.put(Tile(ctx, 300f, 56f, "search", onClick = actions::search) { c, w, h, f ->
            val r = rr(8f, 9f, w - 8f, h - 9f)
            if (f > 0f) c.glow(r, 19f, aqua, 8f * f, 150)
            c.rrect(r, 19f, grad(vgrad(r.top, r.bottom, a(Color.WHITE, (95 + 110 * f).toInt()), a(Color.WHITE, (45 + 90 * f).toInt()))))
            c.gloss(r, 19f, 110)
            c.rrect(r, 19f, line(a(Color.WHITE, (150 + 105 * f).toInt()), 1f + 1.6f * f))
            val ink = mix(Color.WHITE, 0xFF07407F.toInt(), f)
            c.magnifier(r.left + 24f, h / 2, 17f, ink, 2f)
            c.drawText("Search", r.left + 44f, h / 2 + 5.5f, type(ink, 16f, Kit.MED))
        }, 40f, 26f, 300f, 56f)
        s.put(Tile(ctx, 52f, 52f, "settings", onClick = actions::openSettings) { c, w, h, f ->
            orb(c, w / 2, h / 2, 17f * (1f + 0.12f * f), 0xFF8FA6BA.toInt(), f)
            c.cog(w / 2, h / 2, 19f, Color.WHITE, 1.7f)
        }, 864f, 30f, 52f, 52f)

        val cw = model.continueWatching.mapIndexed { i, it ->
            Tile(ctx, 222f, 196f, "cw:$i", onClick = { actions.openItem(it) }) { c, w, _, f ->
                val card = rr(12f, 22f, w - 12f, 22f + (w - 24f) * 9f / 16f)   // sits on the shelf at y = 140
                // mirror reflection under the shelf line
                c.saveLayer(0f, card.bottom + 3f, w, card.bottom + 50f, null)
                c.save(); c.scale(1f, -1f, 0f, card.bottom + 2f); c.poster(card, it, 10f); c.restore()
                c.drawRect(0f, card.bottom + 2f, w, card.bottom + 50f, grad(vgrad(card.bottom + 2f, card.bottom + 44f, 0x99000000.toInt(), 0xFF000000.toInt())).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_OUT) })
                c.restore()
                c.scaled(1f + 0.08f * f, w / 2, card.bottom) {
                    if (f > 0f) c.glow(card, 10f, aqua, 10f * f, 170)
                    c.poster(card, it, 10f)
                    c.clipped(card, 10f) {
                        c.drawRect(card.left, card.bottom - 62f, card.right, card.bottom, grad(vgrad(card.bottom - 62f, card.bottom, 0, 0xD9001E46.toInt())))
                    }
                    c.gloss(card, 10f, 70)
                    c.rrect(card, 10f, line(a(Color.WHITE, (120 + 135 * f).toInt()), 1f + 2f * f))
                    c.label(it.title, card.left + 10f, card.bottom - 30f, type(Color.WHITE, 16f, Kit.MED), card.width() - 20f)
                    c.label("${it.appLabel} · ${it.subtitle}", card.left + 10f, card.bottom - 14f, type(a(Color.WHITE, 225), 13f), card.width() - 20f)
                    val bar = rr(card.left + 10f, card.bottom - 9f, card.right - 10f, card.bottom - 5f)
                    c.rrect(bar, 2f, fill(a(Color.WHITE, 70)))
                    c.rrect(rr(bar.left, bar.top, bar.left + bar.width() * it.progress / 100f, bar.bottom), 2f, grad(vgrad(bar.top, bar.bottom, 0xFFE4FF8A.toInt(), lime)))
                }
            }
        }
        s.put(hrow(ctx, cw, 36f, 36f), 0f, 118f, 960f, 198f)

        model.apps.forEachIndexed { i, app ->
            s.put(Tile(ctx, 72f, 150f, "app:$i", onClick = { actions.openApp(app) }) { c, w, _, f ->
                val cy = 54f; val rad = 27f * (1f + 0.14f * f)
                // reflection
                c.save(); c.clipRect(0f, 86f, w, 104f)
                c.drawCircle(w / 2, 86f + 27f, 27f, fill(a(app.tint, 70))); c.restore()
                c.save(); c.translate(0f, 27f - rad - 2f * f)
                orb(c, w / 2, cy, rad, app.tint, f)
                c.drawText(monogram(app), w / 2, cy + rad * 0.27f, type(Color.WHITE, rad * 0.72f, Kit.MED, 0f, Paint.Align.CENTER).apply { setShadowLayer(2f, 0f, 1f, 0x66000000) })
                c.restore()
                c.label(app.label, w / 2, 130f, type(Color.WHITE, 13f, if (f > 0.5f) Kit.BOLD else Kit.COND, 0f, Paint.Align.CENTER).apply { setShadowLayer(3f, 0f, 1f, 0x8800305A.toInt()) }, w + 4f)
            }, 48f + i * 72f, 358f, 72f, 150f)
        }
        return s
    }

    private fun orb(c: Canvas, cx: Float, cy: Float, r: Float, tint: Int, f: Float) {
        if (f > 0f) for (i in 5 downTo 1) c.drawCircle(cx, cy, r + i * 2.2f * f, line(a(aqua, 160 / (i + 1)), 3f))
        c.drawCircle(cx, cy, r, grad(rgrad(cx, cy + r * 0.5f, r * 1.5f, mix(tint, Color.WHITE, 0.45f), tint, mix(tint, Color.BLACK, 0.45f))))
        c.drawOval(rr(cx - r * 0.72f, cy - r * 0.92f, cx + r * 0.72f, cy - r * 0.02f), grad(vgrad(cy - r * 0.92f, cy, a(Color.WHITE, 210), a(Color.WHITE, 20))))
        c.drawCircle(cx, cy, r, line(a(Color.WHITE, (130 + 125 * f).toInt()), 1f + 1.8f * f))
    }
}
