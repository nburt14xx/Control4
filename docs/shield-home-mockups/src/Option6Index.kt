package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 6 · Rams x TE "index". Hero for the focused show, a strip of the rest, apps as a numbered list. */
class Option6Index : HomeScreen {
    private val paper = 0xFFEFECE4.toInt()
    private val ink = 0xFF171715.toInt()
    private val soft = 0xFF6E6A61.toInt()
    private val orange = 0xFFF05A1E.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        var hero: HomeItem? = model.continueWatching.firstOrNull()
        lateinit var heroView: Deco
        s.put(Deco(ctx) { c, w, h ->
            c.drawColor(paper)
            c.drawText("CONTINUE WATCHING", 48f, 52f, type(ink, 13f, Kit.MONOB, 0.14f))
            c.drawText(model.clock, 912f, 58f, type(ink, 34f, Kit.LIGHT, 0f, Paint.Align.RIGHT))
            c.drawText(model.date.uppercase(), 612f, 52f, type(soft, 13f, Kit.MONO, 0.12f))
            c.drawLine(612f, 132f, 912f, 132f, line(ink, 1.2f).apply { strokeCap = Paint.Cap.BUTT })
            c.drawText("APPS", 612f, 152f, type(ink, 13f, Kit.MONOB, 0.14f))
            c.drawText("%02d".format(model.apps.size), 912f, 152f, type(soft, 13f, Kit.MONO, 0.1f, Paint.Align.RIGHT))
        }, 0f, 0f, 960f, 540f)

        heroView = Deco(ctx) { c, w, h ->
            val it = hero ?: return@Deco
            val art = rr(0f, 0f, w, w * 9f / 16f)
            c.shadow(art, 4f, 5f, 10f, 60)
            c.poster(art, it, 4f)
            val idx = model.continueWatching.indexOf(it) + 1
            c.drawCircle(22f, 22f, 13f, fill(orange))
            c.drawText("$idx", 22f, 27f, type(Color.WHITE, 14f, Kit.MONOB, 0f, Paint.Align.CENTER))
            c.label(it.title, 0f, art.bottom + 34f, type(ink, 26f, Kit.MED), w - 150f)
            c.label("${it.appLabel} · ${it.subtitle}", 0f, art.bottom + 54f, type(soft, 14f), w - 150f)
            c.drawText("${it.progress}%", w, art.bottom + 34f, type(ink, 26f, Kit.LIGHT, 0f, Paint.Align.RIGHT))
            c.drawLine(w - 130f, art.bottom + 50f, w, art.bottom + 50f, line(0x30000000, 3f).apply { strokeCap = Paint.Cap.BUTT })
            c.drawLine(w - 130f, art.bottom + 50f, w - 130f + 130f * it.progress / 100f, art.bottom + 50f, line(orange, 3f).apply { strokeCap = Paint.Cap.BUTT })
        }
        s.put(heroView, 48f, 66f, 520f, 360f)

        // strip: the six items; focus moves here and the hero follows
        model.continueWatching.forEachIndexed { i, it ->
            s.put(Tile(ctx, 88f, 76f, "cw:$i", { on -> if (on) { hero = it; heroView.invalidate() } }, { actions.openItem(it) }) { c, w, h, f ->
                val th = rr(5f, 10f, w - 5f, 10f + (w - 10f) * 9f / 16f)
                c.scaled(1f + 0.09f * f, w / 2, th.centerY()) {
                    c.poster(th, it, 3f)
                    c.rrect(th, 3f, fill(a(paper, (110 * (1 - f)).toInt())))
                    if (f > 0f) c.rrect(rr(th.left - 3.5f, th.top - 3.5f, th.right + 3.5f, th.bottom + 3.5f), 5f, line(a(ink, (255 * f).toInt()), 3f))
                }
                c.drawText("%02d".format(i + 1), 5f, h - 3f, type(mix(soft, ink, f), 13f, if (f > 0.5f) Kit.MONOB else Kit.MONO))
                c.drawLine(28f, h - 7.5f, w - 5f, h - 7.5f, line(0x2A000000, 2f).apply { strokeCap = Paint.Cap.BUTT })
                c.drawLine(28f, h - 7.5f, 28f + (w - 33f) * it.progress / 100f, h - 7.5f, line(orange, 2f).apply { strokeCap = Paint.Cap.BUTT })
            }, 43f + i * 88.4f, 436f, 88f, 76f)
        }

        // search field with an orange key
        s.put(Tile(ctx, 312f, 52f, "search", onClick = actions::search) { c, w, h, f ->
            val r = rr(6f, 7f, w - 6f, h - 7f)
            c.rrect(r, 4f, fill(mix(paper, ink, f)))
            c.rrect(r, 4f, line(ink, 1.2f + 1.3f * f))
            c.drawText("Search", r.left + 14f, h / 2 + 5.5f, type(mix(soft, Color.WHITE, f), 16f))
            c.drawCircle(r.right - 19f, h / 2, 12f * (1f + 0.1f * f), fill(orange))
            c.magnifier(r.right - 19f, h / 2, 13f, Color.WHITE, 1.8f)
        }, 606f, 70f, 312f, 52f)

        // numbered index
        val dots = intArrayOf(0xFF1E6FE0.toInt(), 0xFF1FA35B.toInt(), 0xFFFFFFFF.toInt(), orange)
        fun rowTile(tag: String, num: String, name: String, dot: Int, onClick: () -> Unit) =
            Tile(ctx, 312f, 27f, tag, onClick = onClick) { c, w, h, f ->
                val r = rr(0f, 1f, w, h - 1f)
                if (f > 0f) c.rrect(r, 3f, fill(a(ink, (255 * f).toInt())))
                c.drawText(num, 8f, h / 2 + 5f, type(mix(soft, 0xFFB5B1A8.toInt(), f), 14f, Kit.MONO))
                c.drawCircle(46f, h / 2, 5f, fill(dot)); c.drawCircle(46f, h / 2, 5f, line(mix(0x40000000, 0x40FFFFFF, f), 0.8f))
                c.label(name, 62f, h / 2 + 5.5f, type(mix(ink, Color.WHITE, f), 16f, if (f > 0.5f) Kit.MED else Kit.SANS), w - 100f)
                if (f > 0.5f) c.drawText("OPEN", w - 10f, h / 2 + 4.5f, type(orange, 13f, Kit.MONOB, 0.1f, Paint.Align.RIGHT))
            }
        model.apps.forEachIndexed { i, app ->
            s.put(rowTile("app:$i", "%02d".format(i + 1), app.label, dots[i % 4]) { actions.openApp(app) }, 604f, 160f + i * 27f, 312f, 27f)
        }
        s.put(rowTile("settings", "--", "System settings", 0xFF9A968C.toInt(), actions::openSettings), 604f, 487f, 312f, 27f)
        return s
    }
}
