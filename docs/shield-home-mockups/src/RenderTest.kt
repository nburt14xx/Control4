package dev.shieldbridge.home

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import android.view.ViewGroup
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.io.FileOutputStream

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class RenderTest {
    private fun c(v: Long) = v.toInt()
    private val model = HomeModel("20:47", "Wed 9 Dec", listOf(
        HomeItem("Northern Line", "S2 · E4 · 31 min left", "Netflix", 42, c(0xFF27406B), c(0xFFE0784A)),
        HomeItem("The Long Orbit", "1 h 12 min left", "Apple TV", 35, c(0xFF120F2E), c(0xFF5B3FA8)),
        HomeItem("Salt & Ember", "S1 · E7 · 12 min left", "Max", 78, c(0xFF7A2A1E), c(0xFFF0B45A)),
        HomeItem("Kitchen Atlas", "S3 · E2 · 44 min left", "Hulu", 12, c(0xFF1F6B58), c(0xFFCFE38A)),
        HomeItem("Quiet Harbor", "52 min left", "Prime Video", 61, c(0xFF1C5C86), c(0xFF9FD8E8)),
        HomeItem("Paper Cities", "S1 · E1 · 8 min left", "Plex", 88, c(0xFF5A5148), c(0xFFE6D2B0))),
        listOf("Netflix" to 0xFFB81D24, "YouTube" to 0xFFE53935, "Plex" to 0xFFE5A00D, "Apple TV" to 0xFF6E6E73,
            "Disney+" to 0xFF1A3A8F, "Max" to 0xFF5B2BD6, "Prime Video" to 0xFF1399C6, "Hulu" to 0xFF18B866,
            "Spotify" to 0xFF1DB954, "Kodi" to 0xFF17B2E7, "GeForce NOW" to 0xFF76B900).take(10)
            .map { HomeApp(it.first, "pkg." + it.first.lowercase(), c(it.second)) })

    private fun find(v: View, tag: String): View? {
        if (v.tag == tag) return v
        if (v is ViewGroup) for (i in 0 until v.childCount) find(v.getChildAt(i), tag)?.let { return it }
        return null
    }

    @Test fun render() {
        Kit.animate = false
        val only = System.getProperty("only")?.takeIf { it.isNotBlank() }?.split(',')
        val screens = listOf<Pair<String, HomeScreen>>(
            "A_aluminium" to ShelfHome(ShelfThemes.aluminium), "B_smoked" to ShelfHome(ShelfThemes.smoked),
            "C_mono" to ShelfHome(ShelfThemes.mono), "D_braun" to ShelfHome(ShelfThemes.braun), "E_aero" to ShelfHome(ShelfThemes.aero),
        ).filter { only == null || it.first.take(1) in only }
        val out = File(System.getProperty("shots") ?: "build/shots").apply { mkdirs() }
        for ((name, screen) in screens) {
            val act = Robolectric.buildActivity(Activity::class.java).setup().get()
            act.setContentView(screen.build(act, model, object : HomeActions {}))
            val decor = act.window.decorView
            fun shot(file: String, tag: String) {
                find(decor, tag)!!.requestFocusFromTouch()
                repeat(2) {
                    decor.measure(View.MeasureSpec.makeMeasureSpec(1920, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(1080, View.MeasureSpec.EXACTLY))
                    decor.layout(0, 0, 1920, 1080)
                    org.robolectric.shadows.ShadowLooper.idleMainLooper()
                }
                val bmp = Bitmap.createBitmap(1920, 1080, Bitmap.Config.ARGB_8888)
                decor.draw(Canvas(bmp))
                FileOutputStream(File(out, "${name}_$file.png")).use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
            }
            shot("01_home", "cw:0")
            // D-pad audit: walk FocusFinder from cw:0 and list what can be reached and how
            val all = ArrayList<View>(); decor.addFocusables(all, View.FOCUS_FORWARD)
            val seen = LinkedHashSet<View>(); val queue = ArrayDeque(listOf(find(decor, "cw:0")!!))
            val dirs = listOf(View.FOCUS_UP to "U", View.FOCUS_DOWN to "D", View.FOCUS_LEFT to "L", View.FOCUS_RIGHT to "R")
            val sb = StringBuilder()
            while (queue.isNotEmpty()) {
                val v = queue.removeFirst(); if (!seen.add(v)) continue
                sb.append(v.tag).append(": ")
                for ((d, n) in dirs) { val t = v.focusSearch(d); if (t != null && t !== v) { sb.append("$n>${t.tag} "); queue.add(t) } }
                sb.append('\n')
            }
            sb.append("REACHED ${seen.size} of ${all.size}; unreachable: ${all.filter { it !in seen }.map { it.tag }}\n")
            File(out, "${name}_focus.txt").writeText(sb.toString())
 shot("02_focus_cw3", "cw:3"); shot("03_focus_app2", "app:2"); shot("04_focus_search", "search")
        }
    }
}
