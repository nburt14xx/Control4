package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** Styling knobs for [ShelfHome]. The arrangement stays Apple-TV-like; only these change. */
class ShelfTheme(
    val name: String,
    val bg: (c: Canvas, w: Float, h: Float) -> Unit,
    val plate: (c: Canvas, r: RectF) -> Unit,
    val ink: Int, val soft: Int, val accent: Int,
    val ring: Int,
    val ringStyle: Int,            // 0 solid, 1 broken light strip, 3 accent bar beneath, 4 corner brackets
    val hero: Boolean = false,     // top shelf: one large hero plus a queue, instead of a card row
    val radius: Float = 10f, val tileRadius: Float = 10f,
    val shadow: Int = 0,           // flat by default; lift shows only on focus
    val dim: Int = 0, val dimColor: Int = Color.BLACK,
    val border: Int = 0,           // hairline around art
    val monoTile: Int = 0, val monoInk: Int = 0, val monoInvert: Boolean = false, // one-colour logo tiles
    val head: Typeface = Kit.MED, val headCase: Int = 0 /* 0 as is, 1 upper, 2 lower */, val headSpacing: Float = 0f,
    val headDots: Boolean = false,
    val title: Typeface = Kit.LIGHT,
    val label: Typeface = Kit.MED, val labelCase: Int = 0,
    val dotClock: Boolean = false,
    val dottedTrack: Boolean = false,
    val numbered: Boolean = false,
    val leds: Boolean = false,
    val track: Int = 0x33808080,
    val searchBg: Int, val searchInk: Int, val setBg: Int, val setInk: Int)

/**
 * Apple-TV-style arrangement: a top shelf of Continue Watching, then a dock row of app tiles on a
 * plate with further rows beneath. Tiles are logos only; the focused one shows its name underneath.
 * Search is the first tile and Settings the last.
 */
class ShelfHome(private val t: ShelfTheme) : HomeScreen {
    private fun cased(s: String, mode: Int) = when (mode) { 1 -> s.uppercase(); 2 -> s.lowercase(); else -> s }

    private fun ring(c: Canvas, r: RectF, rad: Float, f: Float) {
        if (f <= 0f) return
        val o = RectF(r.left - 4.5f, r.top - 4.5f, r.right + 4.5f, r.bottom + 4.5f)
        val col = a(t.ring, (255 * f).toInt())
        when (t.ringStyle) {
            0 -> c.rrect(o, rad + 4.5f, line(col, 3f))
            1 -> {
                c.glow(o, rad + 4.5f, t.ring, 6f * f, 70)
                val per = 2 * (o.width() + o.height())
                c.rrect(o, rad + 4.5f, line(col, 2.6f).apply {
                    pathEffect = DashPathEffect(floatArrayOf(per * 0.30f, 9f, per * 0.11f, 9f, per * 0.42f, 9f, per * 0.08f, 9f), per * 0.12f) })
            }
            3 -> c.drawRect(r.left, r.bottom + 6f, r.right, r.bottom + 9.5f, fill(a(t.accent, (255 * f).toInt())))
            else -> {
                val q = RectF(r.left - 7f, r.top - 7f, r.right + 7f, r.bottom + 7f); val n = 13f
                val p = line(col, 3f).apply { strokeCap = Paint.Cap.SQUARE }
                for ((x, sx) in listOf(q.left to 1f, q.right to -1f)) for ((y, sy) in listOf(q.top to 1f, q.bottom to -1f)) {
                    c.drawLine(x, y, x + n * sx, y, p); c.drawLine(x, y, x, y + n * sy, p)
                }
            }
        }
    }

    private fun art(c: Canvas, card: RectF, rad: Float, f: Float, lift: Float, draw: () -> Unit) {
        val sh = (t.shadow + 90 * f).toInt()
        if (sh > 0) c.shadow(card, rad, 2f + lift * f, 3f + 1.4f * lift * f, sh)
        draw()
        if (t.border != 0) c.rrect(card, rad, line(t.border, 1f))
        if (t.dim > 0) c.rrect(card, rad, fill(a(t.dimColor, (t.dim * (1 - f)).toInt())))
        ring(c, card, rad, f)
    }

    private fun progress(c: Canvas, x0: Float, x1: Float, y: Float, pct: Int, wt: Float = 3f) {
        if (t.dottedTrack) { val n = ((x1 - x0) / 6f).toInt(); for (k in 0..n) c.drawCircle(x0 + k * (x1 - x0) / n, y, 1.1f, fill(t.track)) }
        else c.drawLine(x0, y, x1, y, line(t.track, wt).apply { strokeCap = Paint.Cap.BUTT })
        c.drawLine(x0, y, x0 + (x1 - x0) * pct / 100f, y, line(t.accent, wt).apply { strokeCap = Paint.Cap.BUTT })
    }

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        val head = cased("Continue Watching", t.headCase)
        s.put(Deco(ctx) { c, w, h ->
            t.bg(c, w, h)
            if (t.headDots) c.dots(head.uppercase(), 58f, 31f, 1.9f, t.ink, 0, 0.42f)
            else c.drawText(head, 58f, 44f, type(t.ink, if (t.head === Kit.MONO || t.head === Kit.MONOB) 13f else 15f, t.head, t.headSpacing))
            if (t.dotClock) {
                val ct = clockText(model.clock); val p = 3.6f
                c.dots(ct, 902f - dotWidth(ct, p), 20f, p, t.ink, 0, 0.4f)
                c.drawText(cased(model.date, t.headCase), 902f - dotWidth(ct, p) - 14f, 41f, type(t.soft, 13f, Kit.MONO, 0.1f, Paint.Align.RIGHT))
            } else {
                c.drawText(model.clock, 902f, 46f, type(t.ink, 28f, Kit.LIGHT, 0f, Paint.Align.RIGHT))
                val cw = type(t.ink, 28f, Kit.LIGHT).measureText(model.clock)
                c.drawText(cased(model.date, t.headCase), 902f - cw - 12f, 44f, type(t.soft, if (t.head === Kit.MONO || t.head === Kit.MONOB) 13f else 14f, if (t.head === Kit.MONO || t.head === Kit.MONOB) Kit.MONO else Kit.SANS, t.headSpacing, Paint.Align.RIGHT))
            }
            t.plate(c, rr(36f, 280f, 924f, 398f))
        }, 0f, 0f, 960f, 540f)

        if (t.hero) {
            // ---- top shelf, hero form: big art left, facts right, queue of thumbnails under the facts
            var cur: HomeItem? = model.continueWatching.firstOrNull()
            lateinit var hero: Deco
            hero = Deco(ctx) { c, w, h ->
                val it = cur ?: return@Deco
                val card = rr(10f, 10f, 10f + 352f, 10f + 198f)
                art(c, card, t.radius, 0f, 0f) { c.poster(card, it, t.radius) }
                val x = 388f
                val n = model.continueWatching.indexOf(it) + 1
                c.drawCircle(x + 4f, 22f, 4f, fill(t.accent))
                c.drawText(cased("${it.appLabel}  ·  $n of ${model.continueWatching.size}", t.labelCase), x + 16f, 27f, type(t.soft, 13f, t.label, if (t.labelCase == 1) 0.1f else 0.02f))
                c.label(it.title, x - 1f, 66f, type(t.ink, 32f, t.title), w - x - 10f)
                c.label(it.subtitle, x, 90f, type(t.soft, 15f, Kit.SANS), w - x - 10f)
                progress(c, x, x + 300f, 114f, it.progress, 3f)
                c.drawText("${it.progress}%", x + 314f, 119f, type(t.ink, 14f, Kit.MONO))
            }
            s.put(hero, 48f, 52f, 864f, 220f)
            model.continueWatching.forEachIndexed { i, it ->
                s.put(Tile(ctx, 78f, 70f, "cw:$i", { on -> if (on) { cur = it; hero.invalidate() } }, { actions.openItem(it) }) { c, w, h, f ->
                    val th = rr(5f, 10f, w - 5f, 10f + (w - 10f) * 9f / 16f)
                    c.scaled(1f + 0.1f * f, w / 2, th.centerY()) { art(c, th, t.radius * 0.5f, f, 4f) { c.poster(th, it, t.radius * 0.5f) } }
                    progress(c, 5f, w - 5f, h - 6f, it.progress, 2f)
                }, 431f + i * 78f, 196f, 78f, 70f)
            }
        } else {
            // ---- top shelf, card row
            val cw = model.continueWatching.mapIndexed { i, it ->
                Tile(ctx, 272f, 216f, "cw:$i", onClick = { actions.openItem(it) }) { c, w, _, f ->
                    val card = rr(10f, 14f, w - 10f, 14f + (w - 20f) * 9f / 16f)
                    c.scaled(1f + 0.06f * f, w / 2, card.centerY()) { art(c, card, t.radius, f, 7f) { c.poster(card, it, t.radius) } }
                    val ty = card.bottom + 25f + 6f * f
                    c.label(cased(it.appLabel, t.labelCase), 10f, ty - 1f, type(if (f > 0.5f) t.ink else t.soft, 13f, t.label, if (t.labelCase == 1) 0.1f else 0f), 110f)
                    c.label(it.subtitle, w - 10f, ty - 1f, type(t.soft, 13f, Kit.SANS, 0f, Paint.Align.RIGHT), w - 130f)
                    progress(c, 10f, w - 10f, ty + 11f, it.progress)
                }
            }
            s.put(hrow(ctx, cw, 48f, 48f), 0f, 50f, 960f, 218f)
        }

        // ---- dock row and the rows beneath: Search, the apps, Settings
        fun slot(tag: String, idx: Int, name: String, onClick: () -> Unit, face: (Canvas, RectF, Float) -> Unit) {
            val col = idx % 6; val row = idx / 6
            s.put(Tile(ctx, 144f, 108f, tag, onClick = onClick) { c, w, _, f ->
                val r = rr(9f, 14f, w - 9f, 14f + (w - 18f) * 9f / 16f)
                if (t.leds) c.drawCircle(w / 2, 5f, 2.2f, fill(mix(t.track, t.accent, f)))
                c.scaled(1f + 0.12f * f, w / 2, r.centerY()) { art(c, r, t.tileRadius, f, 8f) { face(c, r, f) } }
                if (f > 0.05f) {
                    val nm = (if (t.numbered) "%02d  ".format(idx + 1) else "") + cased(name, t.labelCase)
                    c.label(nm, w / 2, r.bottom + (if (t.ringStyle == 3 || t.ringStyle == 4) 29f else 25f), type(a(t.ink, (255 * f).toInt()), 13f, t.label, if (t.labelCase == 1) 0.1f else 0.02f, Paint.Align.CENTER), w + 20f)
                }
            }, 48f + col * 144f, 284f + row * 114f, 144f, 108f)
        }
        fun key(c: Canvas, r: RectF, bgc: Int, ink: Int, cog: Boolean) {
            c.rrect(r, t.tileRadius, fill(bgc))
            if (cog) c.cog(r.centerX(), r.centerY(), 34f, ink, 2.6f) else c.magnifier(r.centerX() - 2f, r.centerY() - 2f, 30f, ink, 3.2f)
        }
        slot("search", 0, "Search", actions::search) { c, r, f ->
            if (t.monoInvert && t.monoTile != 0) key(c, r, mix(t.searchBg, t.monoInk, f), mix(t.searchInk, t.monoTile, f), false) else key(c, r, t.searchBg, t.searchInk, false)
        }
        model.apps.forEachIndexed { i, app ->
            slot("app:$i", i + 1, app.label, { actions.openApp(app) }) { c, r, f ->
                if (t.monoTile != 0) {
                    val inv = if (t.monoInvert) f else 0f
                    c.appLogo(r, app, t.tileRadius, mix(t.monoTile, t.monoInk, inv), mix(t.monoInk, t.monoTile, inv))
                } else c.appLogo(r, app, t.tileRadius)
            }
        }
        slot("settings", model.apps.size + 1, "Settings", actions::openSettings) { c, r, f ->
            if (t.monoInvert && t.monoTile != 0) key(c, r, mix(t.setBg, t.monoInk, f), mix(t.setInk, t.monoTile, f), true) else key(c, r, t.setBg, t.setInk, true)
        }
        return s
    }
}

object ShelfThemes {
    private fun c(v: Long) = v.toInt()
    private fun dotGrid(c: Canvas, w: Float, h: Float, col: Int, step: Float = 12f) {
        var y = step; while (y < h) { var x = step; while (x < w) { c.drawCircle(x, y, 0.7f, fill(col)); x += step }; y += step }
    }

    /** 1 · Nothing, black. One-colour logos that invert on focus; dot-matrix heading; red only for progress. */
    val n1 = ShelfTheme("1_nothing_black",
        bg = { c, w, h -> c.drawColor(Color.BLACK); dotGrid(c, w, h, c(0xFF191919)) },
        plate = { c, r -> c.rrect(r, 26f, fill(Color.BLACK)); c.rrect(r, 26f, line(c(0xFF3C3C3C), 1.2f)) },
        ink = Color.WHITE, soft = c(0xFF8E8E8E), accent = c(0xFFD71921), ring = Color.WHITE, ringStyle = 1,
        radius = 14f, tileRadius = 14f, dim = 110,
        monoTile = c(0xFF1B1B1B), monoInk = Color.WHITE, monoInvert = true,
        headDots = true, label = Kit.MONO, labelCase = 1, dotClock = true, dottedTrack = true, track = c(0xFF4A4A4A), headCase = 1,
        searchBg = c(0xFF1B1B1B), searchInk = Color.WHITE, setBg = c(0xFF1B1B1B), setInk = Color.WHITE)

    /** 2 · Nothing, white. Hero shelf on paper white, full-colour logos in a white tray, black ring. */
    val n2 = ShelfTheme("2_nothing_white",
        bg = { c, w, h -> c.drawColor(c(0xFFE9E9E6)); dotGrid(c, w, 276f, c(0xFFD2D2CE)) },
        plate = { c, r -> c.rrect(r, 26f, fill(c(0xFFF8F8F6))) },
        ink = c(0xFF0A0A0A), soft = c(0xFF6B6B68), accent = c(0xFFD71921), ring = c(0xFF0A0A0A), ringStyle = 0, hero = true,
        radius = 16f, tileRadius = 14f, headDots = true, label = Kit.MONO, labelCase = 1, dotClock = true, dottedTrack = true,
        track = c(0xFFA9A9A5), headCase = 1,
        searchBg = c(0xFF0A0A0A), searchInk = Color.WHITE, setBg = c(0xFFD9D9D5), setInk = c(0xFF0A0A0A))

    /** 3 · Teenage Engineering, field grey. Hairlines, lowercase mono, numbered keys with lamps, orange brackets. */
    val te1 = ShelfTheme("3_te_field",
        bg = { c, w, h ->
            c.drawColor(c(0xFFE4E4E1))
            val p = line(c(0xFF1A1A1A), 1f).apply { strokeCap = Paint.Cap.BUTT }
            c.drawLine(48f, 56f, 912f, 56f, p); c.drawLine(48f, 276f, 912f, 276f, p)
        },
        plate = { _, _ -> },
        ink = c(0xFF1A1A1A), soft = c(0xFF666662), accent = c(0xFFFF4F00), ring = c(0xFFFF4F00), ringStyle = 4,
        radius = 3f, tileRadius = 6f, border = c(0xFF1A1A1A), head = Kit.MONO, headCase = 2, label = Kit.MONO, labelCase = 2,
        numbered = true, leds = true, track = c(0xFFB4B4B0),
        searchBg = c(0xFFFF4F00), searchInk = Color.WHITE, setBg = c(0xFFF5F5F2), setInk = c(0xFF1A1A1A))

    /** 4 · Teenage Engineering, charcoal. Hero shelf, orange ring, grey tray, mono caps. */
    val te2 = ShelfTheme("4_te_charcoal",
        bg = { c, _, _ -> c.drawColor(c(0xFF232426)) },
        plate = { c, r -> c.rrect(r, 10f, fill(c(0xFF303134))) },
        ink = c(0xFFF2F2EE), soft = c(0xFF9B9C98), accent = c(0xFFFF4F00), ring = c(0xFFFF4F00), ringStyle = 0, hero = true,
        radius = 6f, tileRadius = 6f, border = c(0x33FFFFFF), head = Kit.MONOB, headCase = 1, headSpacing = 0.14f, title = Kit.MED,
        label = Kit.MONOB, labelCase = 1, numbered = true, leds = true, track = c(0xFF4C4D50),
        searchBg = c(0xFFFF4F00), searchInk = c(0xFF17181A), setBg = c(0xFFC9CAC6), setInk = c(0xFF17181A))

    /** 5 · Dieter Rams, light. Hero shelf, one hairline, an orange bar under whatever is focused. */
    val rams1 = ShelfTheme("5_rams_light",
        bg = { c, _, _ ->
            c.drawColor(c(0xFFEFEDE6))
            c.drawLine(58f, 276f, 902f, 276f, line(c(0x33000000), 1f).apply { strokeCap = Paint.Cap.BUTT })
        },
        plate = { _, _ -> },
        ink = c(0xFF191917), soft = c(0xFF706C63), accent = c(0xFFE8541C), ring = c(0xFF191917), ringStyle = 3, hero = true,
        radius = 4f, tileRadius = 5f, shadow = 36, head = Kit.SANS, track = c(0xFFCFCBC0),
        searchBg = c(0xFFE8541C), searchInk = Color.WHITE, setBg = c(0xFF2A2927), setInk = c(0xFFEFEDE6))

    /** 6 · Dieter Rams, black. Matte black, warm white type, recessed tray, lamps, one yellow. */
    val rams2 = ShelfTheme("6_rams_black",
        bg = { c, _, _ -> c.drawColor(c(0xFF141413)) },
        plate = { c, r ->
            c.rrect(r, 8f, fill(c(0xFF222220)))
            c.rrect(r, 8f, line(c(0xFF34342F), 1f))
        },
        ink = c(0xFFEDE9DF), soft = c(0xFF9A968C), accent = c(0xFFF2B01E), ring = c(0xFFEDE9DF), ringStyle = 0,
        radius = 4f, tileRadius = 5f, border = c(0x2EFFFFFF), head = Kit.SANS, leds = true, track = c(0xFF3E3D3A),
        searchBg = c(0xFFF2B01E), searchInk = c(0xFF141413), setBg = c(0xFF3A3936), setInk = c(0xFFEDE9DF))

    /** 7 · All three: warm aluminium, dot-matrix clock, lowercase mono, black brackets, one red. */
    val blend = ShelfTheme("7_blend",
        bg = { c, _, _ -> c.drawColor(c(0xFFD8D6D0)) },
        plate = { c, r -> c.rrect(r, 16f, fill(c(0xFFEDEBE6))); c.rrect(r, 16f, line(c(0x26000000), 1f)) },
        ink = c(0xFF141413), soft = c(0xFF62605A), accent = c(0xFFD71921), ring = c(0xFF141413), ringStyle = 4,
        radius = 8f, tileRadius = 9f, head = Kit.MONO, headCase = 2, label = Kit.MONO, labelCase = 2, dotClock = true,
        numbered = true, track = c(0xFFB3B1AA),
        searchBg = c(0xFF141413), searchInk = Color.WHITE, setBg = c(0xFFC4C2BB), setInk = c(0xFF141413))

    val all = listOf(n1, n2, te1, te2, rams1, rams2, blend)
}
