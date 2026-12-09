package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** Styling knobs for [ShelfHome]. The layout never changes; only these do. */
class ShelfTheme(
    val name: String,
    val bg: (c: Canvas, w: Float, h: Float) -> Unit,
    val plate: (c: Canvas, r: RectF) -> Unit,
    val ink: Int, val soft: Int, val accent: Int,
    val ring: Int,                 // focus ring colour
    val ringStyle: Int,            // 0 solid, 1 broken light strip, 2 glow
    val glow: Int = Color.WHITE,
    val radius: Float = 10f,
    val gloss: Int = 0,            // sheen strength on art, 0 = none
    val shadow: Int = 70,
    val dim: Int = 0,              // veil over unfocused art (alpha), in [dimColor]
    val dimColor: Int = Color.BLACK,
    val monoApps: Boolean = false, // app art greyscale until focused
    val head: Typeface = Kit.MED, val headCaps: Boolean = false, val headSpacing: Float = 0f,
    val label: Typeface = Kit.MED, val labelCaps: Boolean = false,
    val dotClock: Boolean = false,
    val dottedTrack: Boolean = false,
    val numbered: Boolean = false, // 01, 02 ... in front of the focused label
    val leds: Boolean = false,     // small lamp above each tile
    val track: Int = 0x33808080,
    val searchBg: Int, val searchInk: Int, val setBg: Int, val setInk: Int,
    val textShadow: Int = 0)

/**
 * Apple-TV-style arrangement: a top shelf of Continue Watching, then a dock row of app tiles sitting
 * on a plate, with further rows beneath. Search is the first tile and Settings the last. Only the
 * focused tile shows its name, as on tvOS.
 */
class ShelfHome(private val t: ShelfTheme) : HomeScreen {
    private fun txt(color: Int, size: Float, tf: Typeface, sp: Float = 0f, al: Paint.Align = Paint.Align.LEFT) =
        type(color, size, tf, sp, al).apply { if (t.textShadow != 0) setShadowLayer(4f, 0f, 1f, t.textShadow) }

    private fun ring(c: Canvas, r: RectF, rad: Float, f: Float) {
        if (f <= 0f) return
        val o = RectF(r.left - 4.5f, r.top - 4.5f, r.right + 4.5f, r.bottom + 4.5f)
        when (t.ringStyle) {
            0 -> c.rrect(o, rad + 4.5f, line(a(t.ring, (255 * f).toInt()), 3f))
            1 -> {
                c.glow(o, rad + 4.5f, t.glow, 7f * f, 80)
                val per = 2 * (o.width() + o.height())
                c.rrect(o, rad + 4.5f, line(a(t.ring, (255 * f).toInt()), 2.6f).apply {
                    pathEffect = DashPathEffect(floatArrayOf(per * 0.30f, 9f, per * 0.11f, 9f, per * 0.42f, 9f, per * 0.08f, 9f), per * 0.12f) })
            }
            else -> { c.glow(o, rad + 4.5f, t.glow, 10f * f, 170); c.rrect(o, rad + 4.5f, line(a(t.ring, (255 * f).toInt()), 2.6f)) }
        }
    }

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        val head = "Continue Watching".let { if (t.headCaps) it.uppercase() else it }
        s.put(Deco(ctx) { c, w, h ->
            t.bg(c, w, h)
            c.drawText(head, 58f, 44f, txt(t.ink, if (t.headCaps) 13f else 16f, t.head, t.headSpacing))
            if (t.dotClock) {
                val ct = clockText(model.clock); val p = 3.6f
                c.dots(ct, 902f - dotWidth(ct, p), 20f, p, t.ink, 0, 0.4f)
                c.drawText(model.date.uppercase(), 902f - dotWidth(ct, p) - 14f, 41f, txt(t.soft, 13f, Kit.MONO, 0.1f, Paint.Align.RIGHT))
            } else {
                c.drawText(model.clock, 902f, 46f, txt(t.ink, 28f, Kit.LIGHT, 0f, Paint.Align.RIGHT))
                val cw = type(t.ink, 28f, Kit.LIGHT).measureText(model.clock)
                c.drawText(model.date, 902f - cw - 12f, 44f, txt(t.soft, 14f, Kit.SANS, 0f, Paint.Align.RIGHT))
            }
            t.plate(c, rr(36f, 280f, 924f, 398f))
        }, 0f, 0f, 960f, 540f)

        // ---- top shelf
        val cw = model.continueWatching.mapIndexed { i, it ->
            Tile(ctx, 272f, 216f, "cw:$i", onClick = { actions.openItem(it) }) { c, w, _, f ->
                val card = rr(10f, 14f, w - 10f, 14f + (w - 20f) * 9f / 16f)
                c.scaled(1f + 0.06f * f, w / 2, card.centerY()) {
                    c.shadow(card, t.radius, 3f + 6f * f, 5f + 9f * f, (t.shadow * (0.6f + 0.9f * f)).toInt())
                    c.poster(card, it, t.radius)
                    if (t.gloss > 0) c.gloss(card, t.radius, t.gloss)
                    if (t.dim > 0) c.rrect(card, t.radius, fill(a(t.dimColor, (t.dim * (1 - f)).toInt())))
                    ring(c, card, t.radius, f)
                }
                val ty = card.bottom + 25f + 6f * f
                c.label(it.title, 10f, ty, txt(t.ink, 16f, if (f > 0.5f) Kit.BOLD else Kit.MED), w - 20f)
                c.label("${it.appLabel} · ${it.subtitle}", 10f, ty + 18f, txt(t.soft, 13f, Kit.SANS), w - 20f)
                val py = ty + 30f
                if (t.dottedTrack) { val n = 40; for (k in 0 until n) c.drawCircle(11f + k * (w - 22f) / (n - 1), py, 1.1f, fill(t.track)) }
                else c.drawLine(11.5f, py, w - 11.5f, py, line(t.track, 3f))
                c.drawLine(11.5f, py, 11.5f + (w - 23f) * it.progress / 100f, py, line(t.accent, 3f))
            }
        }
        s.put(hrow(ctx, cw, 48f, 48f), 0f, 50f, 960f, 218f)

        // ---- dock row + rows beneath: Search, the apps, Settings
        fun slot(tag: String, idx: Int, name: String, onClick: () -> Unit, art: (Canvas, RectF, Float) -> Unit) {
            val col = idx % 6; val row = idx / 6
            s.put(Tile(ctx, 144f, 108f, tag, onClick = onClick) { c, w, _, f ->
                val r = rr(9f, 14f, w - 9f, 14f + (w - 18f) * 9f / 16f)
                if (t.leds) c.drawCircle(w / 2, 6f, 2.2f, fill(mix(t.track, t.accent, f)))
                c.scaled(1f + 0.12f * f, w / 2, r.centerY()) {
                    c.shadow(r, t.radius, 2f + 7f * f, 3f + 9f * f, (t.shadow * (0.5f + 1.1f * f)).toInt())
                    art(c, r, f)
                    if (t.gloss > 0) c.gloss(r, t.radius, t.gloss)
                    ring(c, r, t.radius, f)
                }
                if (f > 0.05f) {
                    val nm = (if (t.numbered) "%02d  ".format(idx + 1) else "") + (if (t.labelCaps) name.uppercase() else name)
                    c.label(nm, w / 2, r.bottom + 25f, txt(a(t.ink, (255 * f).toInt()), if (t.labelCaps) 13f else 14f, t.label, if (t.labelCaps) 0.1f else 0f, Paint.Align.CENTER), w + 20f)
                }
            }, 48f + col * 144f, 284f + row * 114f, 144f, 108f)
        }
        fun key(c: Canvas, r: RectF, bgc: Int, ink: Int, text: String, cog: Boolean) {
            c.rrect(r, t.radius, grad(vgrad(r.top, r.bottom, mix(bgc, Color.WHITE, 0.10f), mix(bgc, Color.BLACK, 0.10f))))
            c.rrect(r, t.radius, line(a(ink, 40), 1f))
            if (cog) c.cog(r.left + 30f, r.centerY(), 24f, ink, 2f) else c.magnifier(r.left + 30f, r.centerY(), 22f, ink, 2.4f)
            c.drawText(if (t.labelCaps) text.uppercase() else text, r.left + 50f, r.centerY() + 5.5f, type(ink, if (t.labelCaps) 13f else 16f, t.label, if (t.labelCaps) 0.08f else 0f))
        }
        slot("search", 0, "Search", actions::search) { c, r, _ -> key(c, r, t.searchBg, t.searchInk, "Search", false) }
        model.apps.forEachIndexed { i, app ->
            slot("app:$i", i + 1, app.label, { actions.openApp(app) }) { c, r, f ->
                c.appFace(r, app, t.radius, sat = if (t.monoApps) f else 1f, name = true)
                if (t.dim > 0) c.rrect(r, t.radius, fill(a(t.dimColor, (t.dim * (1 - f)).toInt())))
            }
        }
        slot("settings", model.apps.size + 1, "Settings", actions::openSettings) { c, r, _ -> key(c, r, t.setBg, t.setInk, "Settings", true) }
        return s
    }
}

object ShelfThemes {
    private fun c(v: Long) = v.toInt()

    /** A · all four at once, light: aluminium body, glass dock, dot-matrix clock, one orange key. */
    val aluminium = ShelfTheme("aluminium",
        bg = { c, w, h ->
            c.drawRect(0f, 0f, w, h, grad(vgrad(0f, h, c(0xFFE9E8E4), c(0xFFD2D2CE))))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.2f, -60f, 520f, 0x66FFFFFF, 0x00FFFFFF)))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.85f, h + 80f, 460f, 0x3D7FD4F0, 0x007FD4F0)))
        },
        plate = { c, r ->
            c.shadow(r, 22f, 6f, 12f, 46)
            c.rrect(r, 22f, grad(vgrad(r.top, r.bottom, c(0xD9FFFFFF), c(0x8CFFFFFF))))
            c.gloss(r, 22f, 120)
            c.rrect(r, 22f, line(Color.WHITE, 1.2f))
        },
        ink = c(0xFF171715), soft = c(0xFF63625D), accent = c(0xFFFF5A1F), ring = c(0xFF171715), ringStyle = 0,
        radius = 10f, gloss = 46, shadow = 60, head = Kit.MONOB, headCaps = true, headSpacing = 0.14f,
        dotClock = true, track = 0x33000000,
        searchBg = c(0xFFFF5A1F), searchInk = Color.WHITE, setBg = c(0xFFF6F5F1), setInk = c(0xFF171715))

    /** B · all four at once, dark: smoked glass, light-strip focus, red progress, aurora glow. */
    val smoked = ShelfTheme("smoked",
        bg = { c, w, h ->
            c.drawColor(c(0xFF06070A))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.25f, h + 120f, 560f, 0x7A1C8FB0, 0x001C8FB0)))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.8f, h + 160f, 520f, 0x5A7BC43A, 0x007BC43A)))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.7f, -120f, 480f, 0x332A6FD0, 0x002A6FD0)))
        },
        plate = { c, r ->
            c.rrect(r, 22f, grad(vgrad(r.top, r.bottom, 0x33FFFFFF, 0x14FFFFFF)))
            c.gloss(r, 22f, 34)
            c.rrect(r, 22f, line(0x4DFFFFFF, 1f))
        },
        ink = Color.WHITE, soft = c(0xFFA9AEB6), accent = c(0xFFD71921), ring = Color.WHITE, ringStyle = 1,
        radius = 12f, gloss = 40, shadow = 110, head = Kit.MONO, headCaps = true, headSpacing = 0.16f,
        label = Kit.MONO, labelCaps = true, dotClock = true, dottedTrack = true, track = 0x66FFFFFF,
        searchBg = Color.WHITE, searchInk = Color.BLACK, setBg = c(0xFF2A2D33), setInk = Color.WHITE)

    /** C · Nothing-led: pure black, dot grid, monochrome until focused. */
    val mono = ShelfTheme("mono",
        bg = { c, w, h ->
            c.drawColor(Color.BLACK)
            var y = 12f
            while (y < h) { var x = 12f; while (x < w) { c.drawCircle(x, y, 0.7f, fill(c(0xFF1C1C1C))); x += 12f }; y += 12f }
        },
        plate = { c, r -> c.rrect(r, 22f, fill(Color.BLACK)); c.rrect(r, 22f, line(c(0xFF3A3A3A), 1.2f)) },
        ink = Color.WHITE, soft = c(0xFF8E8E8E), accent = c(0xFFD71921), ring = Color.WHITE, ringStyle = 1,
        radius = 12f, shadow = 0, dim = 120, monoApps = true, head = Kit.MONO, headCaps = true, headSpacing = 0.16f,
        label = Kit.MONO, labelCaps = true, dotClock = true, dottedTrack = true, track = c(0xFF4A4A4A),
        searchBg = Color.WHITE, searchInk = Color.BLACK, setBg = c(0xFF161616), setInk = Color.WHITE)

    /** D · Rams and TE: paper, a recessed tray, numbered keys with lamps, one orange. */
    val braun = ShelfTheme("braun",
        bg = { c, _, _ -> c.drawColor(c(0xFFECE8DF)) },
        plate = { c, r ->
            c.rrect(r, 8f, fill(c(0xFFDAD5C9)))
            c.clipped(r, 8f) { c.drawRect(r.left, r.top, r.right, r.top + 9f, grad(vgrad(r.top, r.top + 9f, 0x33000000, 0))) }
            c.rrect(r, 8f, line(0x1F000000, 1f))
        },
        ink = c(0xFF1A1A18), soft = c(0xFF6C685F), accent = c(0xFFE8541C), ring = c(0xFF1A1A18), ringStyle = 0,
        radius = 4f, shadow = 64, head = Kit.MED, label = Kit.MONOB, labelCaps = true, numbered = true, leds = true,
        track = 0x30000000,
        searchBg = c(0xFFE8541C), searchInk = Color.WHITE, setBg = c(0xFF2B2A27), setInk = Color.WHITE)

    /** E · Frutiger Aero-led: sky, bubbles, glossy glass dock, aqua glow, lime progress. */
    val aero = ShelfTheme("aero",
        bg = { c, w, h ->
            c.drawRect(0f, 0f, w, h, grad(vgrad(0f, h, c(0xFF06367F), c(0xFF0F6FC6), c(0xFF1FA7D8), c(0xFF35C9C4))))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.5f, h + 60f, 420f, 0xAAB6F03C.toInt(), 0x00B6F03C)))
            c.drawRect(0f, 0f, w, h, grad(rgrad(w * 0.12f, -40f, 420f, 0x46FFFFFF, 0x00FFFFFF)))
            for ((k, al) in intArrayOf(26, 16, 10).withIndex()) {
                val p = Path().apply { moveTo(-20f, 300f - k * 60f); cubicTo(260f, 170f - k * 50f, 620f, 430f - k * 70f, 980f, 200f - k * 60f) }
                c.drawPath(p, line(a(Color.WHITE, al), 26f - k * 6f))
            }
            val bub = floatArrayOf(22f, 270f, 14f, 936f, 250f, 11f, 610f, 30f, 9f, 938f, 120f, 13f, 420f, 274f, 7f, 20f, 500f, 12f)
            for (i in bub.indices step 3) {
                val x = bub[i]; val y = bub[i + 1]; val r = bub[i + 2]
                c.drawCircle(x, y, r, grad(rgrad(x, y, r, 0x00FFFFFF, 0x0CFFFFFF, 0x46FFFFFF)))
                c.drawCircle(x, y, r, line(0x5AFFFFFF, 0.8f))
                c.drawOval(rr(x - r * 0.55f, y - r * 0.72f, x + r * 0.1f, y - r * 0.3f), fill(0x78FFFFFF))
            }
        },
        plate = { c, r ->
            c.shadow(r, 24f, 6f, 10f, 50)
            c.rrect(r, 24f, grad(vgrad(r.top, r.bottom, 0x73FFFFFF, 0x2EFFFFFF)))
            c.gloss(r, 24f, 110)
            c.rrect(r, 24f, line(0xCCFFFFFF.toInt(), 1.2f))
        },
        ink = Color.WHITE, soft = c(0xFFE3F4FF), accent = c(0xFFB6F03C), ring = Color.WHITE, ringStyle = 2, glow = c(0xFF7DE8FF),
        radius = 12f, gloss = 80, shadow = 70, track = 0x55FFFFFF, textShadow = 0x88002A60.toInt(),
        searchBg = c(0xFF1E9BE0), searchInk = Color.WHITE, setBg = c(0xFF8FA6BA), setInk = Color.WHITE)
}
