package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 1 · Nothing-led. Black, left rail, two rows, Glyph-strip focus, red only for progress. */
class Option1Glyph : HomeScreen {
    private val red = 0xFFD71921.toInt()
    private val dim = 0xFF8A8A8A.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        s.put(Deco(ctx) { c, w, h ->
            c.drawColor(Color.BLACK)
            // dotted rail divider
            var y = 27f
            while (y < h - 27f) { c.drawCircle(196f, y, 0.9f, fill(0xFF3A3A3A.toInt())); y += 6f }
            c.dots(clockText(model.clock), 48f, 32f, 4.6f, Color.WHITE, 0xFF121212.toInt(), 0.36f)
            c.drawText(model.date.uppercase(), 48f, 88f, type(dim, 13f, Kit.MONO, 0.12f))
            // section heads
            c.drawCircle(226f, 49.5f, 3.5f, fill(red))
            c.drawText("CONTINUE WATCHING", 238f, 54f, type(Color.WHITE, 13f, Kit.MONO, 0.16f))
            c.drawText("%02d".format(model.continueWatching.size), 912f, 54f, type(dim, 13f, Kit.MONO, 0.1f, Paint.Align.RIGHT))
            c.drawCircle(226f, 339.5f, 3.5f, fill(Color.WHITE))
            c.drawText("APPS", 238f, 344f, type(Color.WHITE, 13f, Kit.MONO, 0.16f))
            c.drawText("%02d".format(model.apps.size), 912f, 344f, type(dim, 13f, Kit.MONO, 0.1f, Paint.Align.RIGHT))
        }, 0f, 0f, 960f, 540f)

        // rail controls
        s.put(Tile(ctx, 140f, 56f, "search", onClick = actions::search) { c, _, h, f ->
            val r = rr(4f, 6f, 136f, h - 6f)
            if (f > 0f) c.glow(r, 22f, Color.WHITE, 5f * f, 90)
            c.rrect(r, 22f, fill(mix(0xFF101010.toInt(), Color.WHITE, f)))
            c.rrect(r, 22f, line(mix(0xFF3A3A3A.toInt(), Color.WHITE, f), 1.2f))
            val ink = mix(Color.WHITE, Color.BLACK, f)
            c.magnifier(28f, h / 2, 18f, ink, 1.8f)
            c.drawText("SEARCH", 46f, h / 2 + 5f, type(ink, 14f, Kit.MONO, 0.14f))
        }, 44f, 112f, 140f, 56f)
        s.put(Tile(ctx, 140f, 56f, "settings", onClick = actions::openSettings) { c, _, h, f ->
            val r = rr(4f, 6f, 136f, h - 6f)
            if (f > 0f) c.glow(r, 22f, Color.WHITE, 5f * f, 90)
            c.rrect(r, 22f, fill(mix(Color.BLACK, Color.WHITE, f)))
            c.rrect(r, 22f, line(mix(0xFF262626.toInt(), Color.WHITE, f), 1.2f))
            val ink = mix(dim, Color.BLACK, f)
            c.cog(28f, h / 2, 18f, ink, 1.6f)
            c.drawText("SETTINGS", 46f, h / 2 + 5f, type(ink, 14f, Kit.MONO, 0.1f))
        }, 44f, 463f, 140f, 56f)

        // continue watching
        val cw = model.continueWatching.mapIndexed { i, it ->
            Tile(ctx, 232f, 230f, "cw:$i", onClick = { actions.openItem(it) }) { c, w, _, f ->
                val card = rr(12f, 16f, w - 12f, 16f + (w - 24f) * 9f / 16f)
                c.scaled(1f + 0.07f * f, w / 2, card.centerY()) {
                    c.poster(card, it, 10f)
                    c.rrect(card, 10f, fill(a(Color.BLACK, (120 * (1 - f)).toInt())))
                    if (f > 0f) glyphRing(c, card, 10f, f)
                }
                val ty = card.bottom + 26f + 5f * f
                c.label(it.title, 12f, ty, type(mix(0xFFB8B8B8.toInt(), Color.WHITE, f), 16f, Kit.MED), w - 24f)
                c.label("${it.appLabel} · ${it.subtitle}", 12f, ty + 19f, type(dim, 13f), w - 24f)
                // progress: dotted track, red fill
                val py = ty + 33f; val n = 34
                for (k in 0 until n) c.drawCircle(13.5f + k * (w - 27f) / (n - 1), py, 1.1f, fill(0xFF3A3A3A.toInt()))
                c.drawLine(13.5f, py, 13.5f + (w - 27f) * it.progress / 100f, py, line(red, 2.6f))
            }
        }
        s.put(hrow(ctx, cw, 14f, 36f), 200f, 66f, 760f, 232f)

        // apps
        val apps = model.apps.mapIndexed { i, app ->
            Tile(ctx, 150f, 132f, "app:$i", onClick = { actions.openApp(app) }) { c, w, _, f ->
                val card = rr(10f, 14f, w - 10f, 14f + (w - 20f) * 9f / 16f)
                c.scaled(1f + 0.08f * f, w / 2, card.centerY()) {
                    c.appFace(card, app, 8f, sat = f, name = true)
                    c.rrect(card, 8f, fill(a(Color.BLACK, (140 * (1 - f)).toInt())))
                    if (f > 0f) glyphRing(c, card, 8f, f)
                }
                c.label("%02d".format(i + 1), 10f, card.bottom + 22f + 4f * f, type(mix(0xFF5A5A5A.toInt(), red, f), 13f, Kit.MONO))
                c.label(app.label, 32f, card.bottom + 22f + 4f * f, type(mix(dim, Color.WHITE, f), 13f, Kit.MONO), w - 42f)
            }
        }
        s.put(hrow(ctx, apps, 16f, 38f), 200f, 352f, 760f, 134f)
        return s
    }

    /** Glyph light strips: a broken white outline with a soft halo. */
    private fun glyphRing(c: Canvas, card: RectF, rad: Float, f: Float) {
        val o = RectF(card.left - 5f, card.top - 5f, card.right + 5f, card.bottom + 5f)
        c.glow(o, rad + 5f, Color.WHITE, 7f * f, 80)
        val per = 2 * (o.width() + o.height())
        val p = line(a(Color.WHITE, (255 * f).toInt()), 2.6f)
        p.pathEffect = DashPathEffect(floatArrayOf(per * 0.30f, 9f, per * 0.11f, 9f, per * 0.42f, 9f, per * 0.08f, 9f), per * 0.12f)
        c.rrect(o, rad + 5f, p)
    }
}
