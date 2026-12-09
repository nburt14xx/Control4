package dev.shieldbridge.home

import android.content.Context
import android.graphics.*
import android.view.View

/** 3 · Teenage Engineering-led. The screen as a field synth: OLED strip, colour-coded tracks, key row. */
class Option3Field : HomeScreen {
    private val alu = 0xFFD9DAD6.toInt()
    private val ink = 0xFF161616.toInt()
    private val soft = 0xFF6A6C68.toInt()
    private val blue = 0xFF1E6FE0.toInt()
    private val green = 0xFF1FA35B.toInt()
    private val orange = 0xFFFF5A1F.toInt()

    override fun build(ctx: Context, model: HomeModel, actions: HomeActions): View {
        val s = Stage(ctx)
        var readout = "READY"
        var readoutColor = Color.WHITE
        lateinit var oled: Deco
        fun show(text: String, color: Int): (Boolean) -> Unit = { on -> if (on) { readout = text; readoutColor = color; oled.invalidate() } }

        s.put(Deco(ctx) { c, w, h ->
            c.drawRect(0f, 0f, w, h, grad(vgrad(0f, h, 0xFFE2E3DF.toInt(), 0xFFCFD0CC.toInt())))
            // track headers
            fun head(y: Float, n: String, name: String, col: Int, note: String) {
                c.drawCircle(58f, y - 4.5f, 10f, fill(col))
                c.drawText(n, 58f, y, type(Color.WHITE, 13f, Kit.MONOB, 0f, Paint.Align.CENTER))
                c.drawText(name, 76f, y, type(ink, 13f, Kit.MONOB, 0.12f))
                c.drawText(note, 912f, y, type(soft, 13f, Kit.MONO, 0.06f, Paint.Align.RIGHT))
                c.drawLine(76f + 13f * 0.72f * name.length + 14f, y - 4.5f, 912f - 13f * 0.66f * note.length - 12f, y - 4.5f, line(0x33000000, 1f))
            }
            head(152f, "1", "CONTINUE", blue, "${model.continueWatching.size} ON TAPE")
            head(352f, "2", "APPS", green, "${model.apps.size} KEYS")
            c.drawText("SHIELD FIELD  ·  NOT A SYNTHESIZER  ·  PLEASE DO NOT SOLDER", 48f, 508f, type(0xFF8E908B.toInt(), 13f, Kit.MONO, 0.08f))
            // screws
            for (x in floatArrayOf(22f, 938f)) for (y in floatArrayOf(18f, 522f)) {
                c.drawCircle(x, y, 4f, fill(0xFFB9BAB6.toInt())); c.drawLine(x - 2.4f, y, x + 2.4f, y, line(0xFF8A8B87.toInt(), 1f))
            }
        }, 0f, 0f, 960f, 540f)

        oled = Deco(ctx) { c, w, h ->
            val r = rr(0f, 0f, w, h)
            c.rrect(r, 8f, fill(0xFF050505.toInt()))
            c.rrect(rr(1.5f, 1.5f, w - 1.5f, h - 1.5f), 7f, line(0xFF2A2A2A.toInt(), 1f))
            c.dots(clockText(model.clock), 22f, 18f, 5f, Color.WHITE, 0xFF151515.toInt(), 0.37f)
            c.drawText(model.date.uppercase(), 22f, 80f, type(0xFF9A9A9A.toInt(), 13f, Kit.MONO, 0.12f))
            c.drawLine(190f, 14f, 190f, h - 14f, line(0xFF2A2A2A.toInt(), 1f))
            // readout of whatever is focused
            c.drawText("> " + readout, 208f, 40f, type(readoutColor, 20f, Kit.MONOB, 0.04f))
            c.drawText("OK = PLAY     ◄ ► = SEEK     ▲ ▼ = TRACK", 208f, 80f, type(0xFF8A8A8A.toInt(), 13f, Kit.MONO, 0.04f))
            // tiny tape
            val tx = w - 112f
            for ((i, cx) in floatArrayOf(tx, tx + 56f).withIndex()) {
                c.drawCircle(cx, 44f, 20f, line(Color.WHITE, 1.4f)); c.drawCircle(cx, 44f, 5f, line(Color.WHITE, 1.4f))
                for (k in 0 until 3) { val an = Math.PI * 2 * k / 3 + i; c.drawLine(cx + (Math.cos(an) * 8).toFloat(), 44f + (Math.sin(an) * 8).toFloat(), cx + (Math.cos(an) * 17).toFloat(), 44f + (Math.sin(an) * 17).toFloat(), line(Color.WHITE, 1.2f)) }
            }
            c.drawLine(tx, 64f, tx + 56f, 64f, line(Color.WHITE, 1.4f))
            c.drawText("TAPE 4", tx + 28f, 84f, type(0xFF9A9A9A.toInt(), 13f, Kit.MONO, 0.1f, Paint.Align.CENTER))
        }
        s.put(oled, 48f, 27f, 704f, 96f)

        // orange search key + white settings key beside the OLED
        fun key(tag: String, name: String, cap: Int, capInk: Int, onClick: () -> Unit, icon: (Canvas, Float, Float, Int) -> Unit) =
            Tile(ctx, 80f, 104f, tag, show(name, cap.takeIf { it != 0xFFF4F4F0.toInt() } ?: Color.WHITE), onClick) { c, w, h, f ->
                val r = rr(8f, 8f, w - 8f, 72f)
                c.scaled(1f + 0.07f * f, w / 2, r.centerY()) {
                    c.shadow(r, 10f, 2f + 3f * f, 3f + 5f * f, 70)
                    c.rrect(r, 10f, grad(vgrad(r.top, r.bottom, mix(cap, Color.WHITE, 0.14f), mix(cap, Color.BLACK, 0.1f))))
                    if (f > 0f) c.rrect(rr(r.left - 4f, r.top - 4f, r.right + 4f, r.bottom + 4f), 13f, line(a(ink, (255 * f).toInt()), 3f))
                    icon(c, r.centerX(), r.centerY(), capInk)
                }
                c.drawText(name, w / 2, 96f, type(ink, 13f, if (f > 0.5f) Kit.MONOB else Kit.MONO, 0.06f, Paint.Align.CENTER))
            }
        s.put(key("search", "SEARCH", orange, Color.WHITE, actions::search) { c, x, y, col -> c.magnifier(x, y, 26f, col, 2.6f) }, 760f, 23f, 80f, 104f)
        s.put(key("settings", "SETUP", 0xFFF4F4F0.toInt(), ink, actions::openSettings) { c, x, y, col -> c.cog(x, y, 26f, col, 2.2f) }, 836f, 23f, 80f, 104f)

        val cw = model.continueWatching.mapIndexed { i, it ->
            Tile(ctx, 206f, 178f, "cw:$i", show("${it.title.uppercase()}  ${it.progress}%", 0xFF6FA8FF.toInt()), { actions.openItem(it) }) { c, w, _, f ->
                val card = rr(10f, 12f, w - 10f, 12f + (w - 20f) * 9f / 16f)
                c.scaled(1f + 0.07f * f, w / 2, card.centerY()) {
                    c.shadow(card, 6f, 2f + 4f * f, 3f + 7f * f, 70)
                    c.poster(card, it, 6f)
                    if (f > 0f) c.rrect(rr(card.left - 4f, card.top - 4f, card.right + 4f, card.bottom + 4f), 9f, line(a(blue, (255 * f).toInt()), 3.4f))
                    // tape counter chip
                    val chip = rr(card.left + 6f, card.top + 6f, card.left + 34f, card.top + 24f)
                    c.rrect(chip, 4f, fill(0xE6000000.toInt()))
                    c.drawText("%02d".format(i + 1), chip.centerX(), chip.bottom - 4.5f, type(Color.WHITE, 13f, Kit.MONOB, 0f, Paint.Align.CENTER))
                }
                val ty = card.bottom + 24f + 5f * f
                c.label(it.title, 10f, ty, type(ink, 16f, Kit.MED), w - 20f)
                c.label("${it.appLabel} · ${it.subtitle}", 10f, ty + 18f, type(soft, 13f), w - 20f)
                val py = ty + 30f
                c.drawLine(10f, py, w - 10f, py, line(0x2A000000, 3f).apply { strokeCap = Paint.Cap.BUTT })
                c.drawLine(10f, py, 10f + (w - 20f) * it.progress / 100f, py, line(blue, 3f).apply { strokeCap = Paint.Cap.BUTT })
            }
        }
        s.put(hrow(ctx, cw, 38f, 38f), 0f, 158f, 960f, 180f)

        // twelve keys, exactly one screen wide
        model.apps.forEachIndexed { i, app ->
            s.put(Tile(ctx, 72f, 116f, "app:$i", show("KEY %02d  %s".format(i + 1, app.label.uppercase()), 0xFF6EE39B.toInt()), { actions.openApp(app) }) { c, w, _, f ->
                val r = rr(5f, 16f, w - 5f, 16f + w - 10f)
                c.drawCircle(w / 2, 8f, 2.6f, fill(mix(0xFFAEB0AB.toInt(), green, f)))
                c.scaled(1f + 0.09f * f, w / 2, r.centerY()) {
                    c.shadow(r, 8f, 2f + 3f * f, 3f + 5f * f, 70)
                    c.rrect(r, 8f, grad(vgrad(r.top, r.bottom, 0xFFFBFBF8.toInt(), 0xFFE9EAE5.toInt())))
                    c.appFace(rr(r.left + 13f, r.top + 13f, r.right - 13f, r.bottom - 13f), app, 18f)
                    if (f > 0f) c.rrect(rr(r.left - 3.5f, r.top - 3.5f, r.right + 3.5f, r.bottom + 3.5f), 11f, line(a(green, (255 * f).toInt()), 3.4f))
                }
                c.label(app.label, w / 2, r.bottom + 21f + 3f * f, type(ink, 13f, if (f > 0.5f) Kit.BOLD else Kit.COND, 0f, Paint.Align.CENTER), w + 4f)
            }, 48f + i * 72f, 362f, 72f, 116f)
        }
        return s
    }
}
