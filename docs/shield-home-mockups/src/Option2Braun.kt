package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 2 · Dieter Rams-led. Warm off-white, SK4 dial strip, wide cards, round ET66 keys, one orange. */
class Option2Braun : HomeScreen {
    private val paper = 0xFFE9E5DB.toInt()
    private val ink = 0xFF1B1B19.toInt()
    private val soft = 0xFF6F6B62.toInt()
    private val orange = 0xFFE8541C.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        val hours = model.clock.substringBefore(':').toFloatOrNull() ?: 0f
        val mins = model.clock.substringAfter(':').toFloatOrNull() ?: 0f
        s.put(Deco(ctx) { c, w, h ->
            c.drawColor(paper)
            // dial strip
            val strip = rr(48f, 27f, 912f, 87f)
            c.rrect(strip, 5f, grad(vgrad(27f, 87f, 0xFFD6D1C5.toInt(), 0xFFDDD8CD.toInt())))
            c.rrect(strip, 5f, line(0x22000000, 1f))
            // 24-hour tuning scale: the needle sits at the time of day
            val x0 = 300f; val x1 = 700f
            for (i in 0..48) {
                val x = x0 + (x1 - x0) * i / 48f
                val major = i % 4 == 0
                c.drawLine(x, if (major) 44f else 50f, x, 58f, line(if (major) ink else 0xFF8D887C.toInt(), if (major) 1.2f else 0.8f).apply { strokeCap = Paint.Cap.BUTT })
                if (i % 8 == 0) c.drawText("%02d".format(i / 2), x, 76f, type(soft, 13f, Kit.SANS, 0.04f, Paint.Align.CENTER))
            }
            val nx = x0 + (x1 - x0) * (hours + mins / 60f) / 24f
            c.drawLine(nx, 34f, nx, 64f, line(orange, 2.4f).apply { strokeCap = Paint.Cap.BUTT })
            c.drawText(model.clock, 836f, 62f, type(ink, 30f, Kit.LIGHT, 0f, Paint.Align.RIGHT))
            c.drawText(model.date, 836f, 81f, type(soft, 13f, Kit.SANS, 0f, Paint.Align.RIGHT))
            c.drawText("Continue watching", 48f, 110f, type(ink, 14f, Kit.MED, 0.02f))
            c.drawText("Apps", 48f, 344f, type(ink, 14f, Kit.MED, 0.02f))
            c.drawLine(48f, 328f, 912f, 328f, line(0x26000000, 1f))
        }, 0f, 0f, 960f, 540f)

        // search slot (recessed, like the SK4's record slot)
        s.put(Tile(ctx, 224f, 52f, "search", onClick = actions::search) { c, w, h, f ->
            val r = rr(8f, 8f, w - 8f, h - 8f)
            c.rrect(r, 18f, fill(0xFF22221F.toInt()))
            c.rrect(rr(r.left, r.top, r.right, r.top + 10f), 18f, grad(vgrad(r.top, r.top + 10f, 0x66000000, 0)))
            if (f > 0f) { c.rrect(rr(r.left - 3.5f, r.top - 3.5f, r.right + 3.5f, r.bottom + 3.5f), 21f, line(a(orange, (255 * f).toInt()), 3f)) }
            c.magnifier(r.left + 22f, h / 2, 16f, mix(0xFFBDB8AC.toInt(), Color.WHITE, f), 1.8f)
            c.drawText("Search", r.left + 40f, h / 2 + 5.5f, type(mix(0xFFBDB8AC.toInt(), Color.WHITE, f), 16f))
        }, 52f, 31f, 224f, 52f)
        // settings knob
        s.put(Tile(ctx, 56f, 56f, "settings", onClick = actions::openSettings) { c, w, h, f ->
            val cx = w / 2; val cy = h / 2; val rad = 17f + 2f * f
            c.drawCircle(cx, cy + 2f, rad + 1f, fill(0x30000000))
            c.drawCircle(cx, cy, rad, grad(vgrad(cy - rad, cy + rad, 0xFFF7F4EC.toInt(), 0xFFCFCABE.toInt())))
            c.drawCircle(cx, cy, rad, line(if (f > 0.5f) orange else 0x40000000, 1f + 2f * f))
            c.cog(cx, cy, 20f, ink, 1.5f)
        }, 852f, 29f, 56f, 56f)

        val cw = model.continueWatching.mapIndexed { i, it ->
            Tile(ctx, 268f, 198f, "cw:$i", onClick = { actions.openItem(it) }) { c, w, _, f ->
                val card = rr(12f, 12f, w - 12f, 12f + (w - 24f) * 9f / 16f)
                c.scaled(1f + 0.06f * f, w / 2, card.centerY()) {
                    c.shadow(card, 4f, 2f + 4f * f, 4f + 8f * f, (50 + 60 * f).toInt())
                    c.poster(card, it, 4f)
                    if (f > 0f) c.rrect(rr(card.left - 4f, card.top - 4f, card.right + 4f, card.bottom + 4f), 7f, line(a(ink, (255 * f).toInt()), 3f))
                }
                val ty = card.bottom + 24f + 5f * f
                c.label(it.title, 12f, ty, type(ink, 16f, if (f > 0.5f) Kit.BOLD else Kit.MED), w - 24f)
                c.label("${it.appLabel} · ${it.subtitle}", 12f, ty + 18f, type(soft, 13f), w - 24f)
                c.drawLine(12f, ty + 29f, w - 12f, ty + 29f, line(0x30000000, 2f).apply { strokeCap = Paint.Cap.BUTT })
                c.drawLine(12f, ty + 29f, 12f + (w - 24f) * it.progress / 100f, ty + 29f, line(orange, 2f + f).apply { strokeCap = Paint.Cap.BUTT })
            }
        }
        s.put(hrow(ctx, cw, 36f, 36f), 0f, 114f, 960f, 200f)

        // 2 x 6 ET66 keys, label to the right of each key
        model.apps.forEachIndexed { i, app ->
            val col = i % 6; val row = i / 6
            s.put(Tile(ctx, 144f, 86f, "app:$i", onClick = { actions.openApp(app) }) { c, w, h, f ->
                val cx = w / 2; val cy = 32f; val rad = 25f * (1f + 0.1f * f)
                c.drawCircle(cx, cy + 2.5f + 2f * f, rad + 1f, fill(a(Color.BLACK, (46 + 40 * f).toInt())))
                c.drawCircle(cx, cy, rad, grad(vgrad(cy - rad, cy + rad, 0xFF45433E.toInt(), 0xFF1C1B19.toInt())))
                c.drawCircle(cx, cy, rad - 2.2f, grad(vgrad(cy - rad, cy + rad, 0xFF2A2926.toInt(), 0xFF3B3935.toInt())))
                val face = rr(cx - 13f, cy - 13f, cx + 13f, cy + 13f)
                c.appFace(face, app, 13f)
                if (f > 0f) c.drawCircle(cx, cy, rad + 4.5f, line(a(orange, (255 * f).toInt()), 3f))
                c.label(app.label, cx, 78f, type(ink, 15f, if (f > 0.5f) Kit.BOLD else Kit.SANS, 0f, Paint.Align.CENTER), w - 8f)
            }, 48f + col * 144f, 350f + row * 84f, 144f, 86f)
        }
        return s
    }
}
