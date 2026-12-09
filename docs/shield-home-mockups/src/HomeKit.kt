package dev.shieldbridge.home

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.*
import android.text.TextPaint
import android.text.TextUtils
import android.view.View
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView

/** Shared drawing kit. Everything is drawn in dp: canvases are pre-scaled by density. */
object Kit {
    /** Off in the screenshot harness so focus states land instantly. */
    var animate = true
    val LIGHT: Typeface = Typeface.create("sans-serif-light", Typeface.NORMAL)
    val SANS: Typeface = Typeface.create("sans-serif", Typeface.NORMAL)
    val MED: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    val BOLD: Typeface = Typeface.create("sans-serif", Typeface.BOLD)
    val COND: Typeface = Typeface.create("sans-serif-condensed", Typeface.NORMAL)
    val MONO: Typeface = Typeface.MONOSPACE
    val MONOB: Typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
}

private val P = TextPaint()
fun fill(color: Int): TextPaint = P.apply { reset(); isAntiAlias = true; style = Paint.Style.FILL; this.color = color }
fun grad(s: Shader): TextPaint = P.apply { reset(); isAntiAlias = true; style = Paint.Style.FILL; shader = s }
fun line(color: Int, w: Float): TextPaint = P.apply {
    reset(); isAntiAlias = true; style = Paint.Style.STROKE; strokeWidth = w; this.color = color; strokeCap = Paint.Cap.ROUND
}
fun type(color: Int, size: Float, tf: Typeface = Kit.SANS, spacing: Float = 0f,
         align: Paint.Align = Paint.Align.LEFT): TextPaint = P.apply {
    reset(); isAntiAlias = true; this.color = color; textSize = size; typeface = tf; letterSpacing = spacing; textAlign = align
}
fun Canvas.label(s: String, x: Float, y: Float, p: TextPaint, maxW: Float = 0f) {
    val t = if (maxW > 0f) TextUtils.ellipsize(s, p, maxW, TextUtils.TruncateAt.END).toString() else s
    drawText(t, x, y, p)
}
fun vgrad(y0: Float, y1: Float, vararg c: Int): Shader =
    LinearGradient(0f, y0, 0f, y1, c, null, Shader.TileMode.CLAMP)
fun hgrad(x0: Float, x1: Float, vararg c: Int): Shader =
    LinearGradient(x0, 0f, x1, 0f, c, null, Shader.TileMode.CLAMP)
fun rgrad(x: Float, y: Float, r: Float, vararg c: Int): Shader =
    RadialGradient(x, y, r, c, null, Shader.TileMode.CLAMP)
fun a(color: Int, alpha: Int): Int = (color and 0xFFFFFF) or (alpha.coerceIn(0, 255) shl 24)
fun mix(c0: Int, c1: Int, t: Float): Int {
    val u = t.coerceIn(0f, 1f)
    fun ch(s: Int) = (((c0 ushr s) and 255) + (((c1 ushr s) and 255) - ((c0 ushr s) and 255)) * u).toInt()
    return (ch(24) shl 24) or (ch(16) shl 16) or (ch(8) shl 8) or ch(0)
}
fun grey(c: Int): Int {
    val l = (Color.red(c) * 0.3f + Color.green(c) * 0.59f + Color.blue(c) * 0.11f).toInt()
    return Color.rgb(l, l, l)
}
fun lerp(a0: Float, a1: Float, t: Float) = a0 + (a1 - a0) * t
fun rr(l: Float, t: Float, r: Float, b: Float) = RectF(l, t, r, b)
fun Canvas.rrect(r: RectF, rad: Float, p: Paint) = drawRoundRect(r, rad, rad, p)
inline fun Canvas.scaled(s: Float, px: Float, py: Float, block: () -> Unit) {
    save(); scale(s, s, px, py); block(); restore()
}
inline fun Canvas.clipped(r: RectF, rad: Float, block: () -> Unit) {
    save(); clipPath(Path().apply { addRoundRect(r, rad, rad, Path.Direction.CW) }); block(); restore()
}

/** Soft halo made of stacked strokes: cheap, and identical on software and GPU canvases. */
fun Canvas.glow(r: RectF, rad: Float, color: Int, spread: Float, strength: Int = 70) {
    for (i in 6 downTo 1) {
        val g = spread * i / 6f
        rrect(RectF(r.left - g, r.top - g, r.right + g, r.bottom + g), rad + g, line(a(color, strength / (i + 1)), spread / 3f))
    }
}
fun Canvas.shadow(r: RectF, rad: Float, dy: Float, spread: Float, alpha: Int = 60) {
    for (i in 5 downTo 1) {
        val g = spread * i / 5f
        rrect(RectF(r.left - g * 0.6f, r.top - g * 0.3f + dy, r.right + g * 0.6f, r.bottom + g + dy), rad + g, fill(a(Color.BLACK, alpha / (i * 2))))
    }
}

/** Placeholder poster: two-colour wash plus a little abstract scenery. Real build draws the bitmap here. */
fun Canvas.poster(r: RectF, item: HomeItem, rad: Float) = clipped(r, rad) {
    drawRect(r, grad(LinearGradient(r.left, r.top, r.right, r.bottom, item.posterTop, item.posterBottom, Shader.TileMode.CLAMP)))
    val h = item.title.hashCode()
    val w = r.width(); val hh = r.height()
    val sx = r.left + w * (0.22f + ((h ushr 3) and 7) / 13f); val sy = r.top + hh * (0.28f + ((h ushr 7) and 3) / 12f)
    drawCircle(sx, sy, hh * 0.9f, grad(rgrad(sx, sy, hh * 0.9f, a(Color.WHITE, 70), a(Color.WHITE, 0))))
    drawCircle(sx, sy, hh * 0.13f, fill(a(Color.WHITE, 150)))
    val hill = Path().apply {
        moveTo(r.left, r.bottom); lineTo(r.left, r.top + hh * 0.72f)
        cubicTo(r.left + w * 0.3f, r.top + hh * (0.5f + ((h ushr 11) and 3) / 20f), r.left + w * 0.55f, r.top + hh * 0.95f, r.right, r.top + hh * 0.62f)
        lineTo(r.right, r.bottom); close()
    }
    drawPath(hill, fill(a(mix(item.posterBottom, Color.BLACK, 0.45f), 200)))
    val hill2 = Path().apply {
        moveTo(r.left, r.bottom); lineTo(r.left, r.top + hh * 0.9f)
        cubicTo(r.left + w * 0.4f, r.top + hh * 0.7f, r.left + w * 0.7f, r.top + hh * 0.98f, r.right, r.top + hh * 0.8f)
        lineTo(r.right, r.bottom); close()
    }
    drawPath(hill2, fill(a(mix(item.posterBottom, Color.BLACK, 0.7f), 230)))
}

fun monogram(app: HomeApp): String =
    app.label.split(' ').filter { it.isNotEmpty() }.take(2).joinToString("") { it.take(1) }.uppercase()

/** Placeholder app art (banner or icon): tint wash plus a monogram. No brand logos. */
fun Canvas.appFace(r: RectF, app: HomeApp, rad: Float, sat: Float = 1f, name: Boolean = false) = clipped(r, rad) {
    val t = mix(grey(app.tint), app.tint, sat)
    drawRect(r, grad(LinearGradient(r.left, r.top, r.right, r.bottom, mix(t, Color.WHITE, 0.18f), mix(t, Color.BLACK, 0.35f), Shader.TileMode.CLAMP)))
    if (name) {
        val p = type(Color.WHITE, r.height() * 0.26f, Kit.MED, 0f, Paint.Align.CENTER)
        label(app.label, r.centerX(), r.centerY() + r.height() * 0.09f, p, r.width() - 8f)
    } else {
        val p = type(Color.WHITE, r.height() * 0.42f, Kit.MED, 0f, Paint.Align.CENTER)
        drawText(monogram(app), r.centerX(), r.centerY() + r.height() * 0.15f, p)
    }
}

/** Gloss: a soft white sheen over the top half of a shape. */
fun Canvas.gloss(r: RectF, rad: Float, alpha: Int = 90) = clipped(r, rad) {
    val o = RectF(r.left - r.width() * 0.2f, r.top - r.height() * 0.9f, r.right + r.width() * 0.2f, r.top + r.height() * 0.48f)
    drawOval(o, grad(vgrad(r.top, r.top + r.height() * 0.48f, a(Color.WHITE, alpha), a(Color.WHITE, alpha / 5))))
}

fun Canvas.magnifier(cx: Float, cy: Float, s: Float, color: Int, w: Float = 2f) {
    drawCircle(cx - s * 0.12f, cy - s * 0.12f, s * 0.34f, line(color, w))
    drawLine(cx + s * 0.14f, cy + s * 0.14f, cx + s * 0.42f, cy + s * 0.42f, line(color, w))
}
fun Canvas.cog(cx: Float, cy: Float, s: Float, color: Int, w: Float = 2f) {
    drawCircle(cx, cy, s * 0.2f, line(color, w))
    for (i in 0 until 8) {
        val an = Math.PI * i / 4
        drawLine(cx + (Math.cos(an) * s * 0.34).toFloat(), cy + (Math.sin(an) * s * 0.34).toFloat(),
            cx + (Math.cos(an) * s * 0.46).toFloat(), cy + (Math.sin(an) * s * 0.46).toFloat(), line(color, w))
    }
}

// ---- dot-matrix type -------------------------------------------------------------------------

private val DIGITS = mapOf(
    '0' to "01110 10001 10011 10101 11001 10001 01110", '1' to "00100 01100 00100 00100 00100 00100 01110",
    '2' to "01110 10001 00001 00010 00100 01000 11111", '3' to "11110 00001 00001 01110 00001 00001 11110",
    '4' to "00010 00110 01010 10010 11111 00010 00010", '5' to "11111 10000 11110 00001 00001 10001 01110",
    '6' to "00110 01000 10000 11110 10001 10001 01110", '7' to "11111 00001 00010 00100 01000 01000 01000",
    '8' to "01110 10001 10001 01110 10001 10001 01110", '9' to "01110 10001 10001 01111 00001 00010 01100",
    ':' to "0 1 1 0 1 1 0",
    'A' to "01110 10001 10001 11111 10001 10001 10001", 'B' to "11110 10001 10001 11110 10001 10001 11110", 'C' to "01110 10001 10000 10000 10000 10001 01110", 'D' to "11110 10001 10001 10001 10001 10001 11110", 'E' to "11111 10000 10000 11110 10000 10000 11111", 'F' to "11111 10000 10000 11110 10000 10000 10000", 'G' to "01110 10001 10000 10111 10001 10001 01111", 'H' to "10001 10001 10001 11111 10001 10001 10001", 'I' to "111 010 010 010 010 010 111", 'J' to "00111 00010 00010 00010 00010 10010 01100", 'K' to "10001 10010 10100 11000 10100 10010 10001", 'L' to "10000 10000 10000 10000 10000 10000 11111", 'M' to "10001 11011 10101 10101 10001 10001 10001", 'N' to "10001 11001 10101 10011 10001 10001 10001", 'O' to "01110 10001 10001 10001 10001 10001 01110", 'P' to "11110 10001 10001 11110 10000 10000 10000", 'Q' to "01110 10001 10001 10001 10101 10010 01101", 'R' to "11110 10001 10001 11110 10100 10010 10001", 'S' to "01111 10000 10000 01110 00001 00001 11110", 'T' to "11111 00100 00100 00100 00100 00100 00100", 'U' to "10001 10001 10001 10001 10001 10001 01110", 'V' to "10001 10001 10001 10001 10001 01010 00100", 'W' to "10001 10001 10001 10101 10101 11011 10001", 'X' to "10001 10001 01010 00100 01010 10001 10001", 'Y' to "10001 10001 01010 00100 00100 00100 00100", 'Z' to "11111 00001 00010 00100 01000 10000 11111", '+' to "00000 00100 00100 11111 00100 00100 00000",
    ' ' to "000 000 000 000 000 000 000", '\u2009' to "")
private val dotCache = HashMap<String, Array<BooleanArray>>()

/** 7 rows of lit/unlit cells for [text]. Digits use a hand-set 5x7 face; other glyphs are rasterised small. */
fun dotGrid(text: String): Array<BooleanArray> = dotCache.getOrPut(text) {
    val rows = Array(7) { ArrayList<Boolean>() }
    for (ch in text) {
        val g = DIGITS[ch]
        if (g != null) {
            g.split(' ').forEachIndexed { y, row -> row.forEach { rows[y].add(it == '1') } }
        } else {
            val p = Paint().apply { isAntiAlias = false; textSize = 10f; typeface = Kit.MONOB; color = Color.WHITE }
            val w = Math.max(1, Math.ceil(p.measureText(ch.toString()).toDouble()).toInt())
            val bmp = Bitmap.createBitmap(w, 7, Bitmap.Config.ARGB_8888)
            Canvas(bmp).drawText(ch.toString(), 0f, 7f, p)
            var first = w; var last = -1
            for (x in 0 until w) for (y in 0 until 7) if (Color.alpha(bmp.getPixel(x, y)) > 100) { first = Math.min(first, x); last = Math.max(last, x) }
            for (x in first..last) for (y in 0 until 7) rows[y].add(Color.alpha(bmp.getPixel(x, y)) > 100)
            bmp.recycle()
        }
        for (y in 0 until 7) rows[y].add(false)
    }
    Array(7) { y -> BooleanArray(rows[y].size - 1) { rows[y][it] } }
}
/** Clock text with a hair more air between digits. */
fun clockText(clock: String) = clock.toCharArray().joinToString("\u2009").replace("\u2009:\u2009", ":")
fun dotWidth(text: String, pitch: Float) = dotGrid(text)[0].size * pitch
/** Draws [text] as dots, top-left at (x, y). Unlit cells are drawn too when [off] is non-zero. */
fun Canvas.dots(text: String, x: Float, y: Float, pitch: Float, on: Int, off: Int = 0, size: Float = 0.4f) {
    val g = dotGrid(text)
    for (ry in 0 until 7) for (cx in g[ry].indices) {
        val lit = g[ry][cx]
        if (lit || off != 0) drawCircle(x + (cx + 0.5f) * pitch, y + (ry + 0.5f) * pitch, pitch * size, fill(if (lit) on else off))
    }
}

// ---- views -----------------------------------------------------------------------------------

/** Non-interactive painted layer. */
class Deco(ctx: Context, private val paint: (c: Canvas, w: Float, h: Float) -> Unit) : View(ctx) {
    override fun onDraw(c: Canvas) {
        val d = resources.displayMetrics.density
        c.save(); c.scale(d, d); paint(c, width / d, height / d); c.restore()
    }
}

/**
 * Focusable painted control. [paint] gets the focus amount f in 0..1 and draws its own focus state
 * inside its bounds (leave padding for the grown shape and ring), so nothing depends on clipChildren.
 */
class Tile(ctx: Context, private val wDp: Float, private val hDp: Float, tagName: String,
           private val onFocus: (Boolean) -> Unit = {}, onClick: () -> Unit = {},
           private val paint: (c: Canvas, w: Float, h: Float, f: Float) -> Unit) : View(ctx) {
    private var f = 0f
    private var anim: ValueAnimator? = null
    init {
        tag = tagName; isFocusable = true; isClickable = true
        defaultFocusHighlightEnabled = false
        setOnClickListener { onClick() }
    }
    override fun onMeasure(wm: Int, hm: Int) {
        val d = resources.displayMetrics.density
        setMeasuredDimension((wDp * d).toInt(), (hDp * d).toInt())
    }
    override fun onFocusChanged(gain: Boolean, direction: Int, prev: Rect?) {
        super.onFocusChanged(gain, direction, prev)
        onFocus(gain)
        anim?.cancel()
        val to = if (gain) 1f else 0f
        if (Kit.animate) {
            anim = ValueAnimator.ofFloat(f, to).apply {
                duration = if (gain) 160 else 110
                addUpdateListener { f = it.animatedValue as Float; invalidate() }
                start()
            }
        } else { f = to; invalidate() }
    }
    override fun onDraw(c: Canvas) {
        val d = resources.displayMetrics.density
        c.save(); c.scale(d, d); paint(c, width / d, height / d, f); c.restore()
    }
}

/** 960 x 540 dp board with absolutely placed children (a TV screen never changes size). */
class Stage(ctx: Context) : FrameLayout(ctx) {
    // Focused tiles grow past their cell; scrolling rows clip themselves (see hrow / vcol).
    init { clipChildren = false; clipToPadding = false }
    fun put(v: View, x: Float, y: Float, w: Float, h: Float): View {
        val d = resources.displayMetrics.density
        addView(v, LayoutParams((w * d).toInt(), (h * d).toInt()).apply { leftMargin = (x * d).toInt(); topMargin = (y * d).toInt() })
        return v
    }
}

fun hrow(ctx: Context, tiles: List<View>, padL: Float, padR: Float): View {
    val d = ctx.resources.displayMetrics.density
    val box = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL; clipChildren = false; clipToPadding = false
        setPadding((padL * d).toInt(), 0, (padR * d).toInt(), 0)
        tiles.forEach { addView(it) }
    }
    return HorizontalScrollView(ctx).apply {
        isHorizontalScrollBarEnabled = false; isFocusable = false; clipToPadding = false
        overScrollMode = View.OVER_SCROLL_NEVER; clipChildren = false
        addView(box)
    }.let { sv -> FrameLayout(ctx).apply { addView(sv) } }
}
fun vcol(ctx: Context, tiles: List<View>): View {
    val box = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL; tiles.forEach { addView(it) } }
    return ScrollView(ctx).apply {
        isVerticalScrollBarEnabled = false; isFocusable = false; overScrollMode = View.OVER_SCROLL_NEVER
        addView(box)
    }.let { sv -> FrameLayout(ctx).apply { addView(sv) } }
}
