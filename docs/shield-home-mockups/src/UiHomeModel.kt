package dev.shieldbridge.home

import android.content.Context
import android.view.View

/** [mark] only picks which stand-in logo the mock-ups draw; the real build shows the app's own banner. */
data class HomeApp(val label: String, val packageName: String, val tint: Int, val mark: Int = 0)
data class HomeItem(val title: String, val subtitle: String, val appLabel: String,
                    val progress: Int, val posterTop: Int, val posterBottom: Int)
data class HomeModel(val clock: String, val date: String,
                     val continueWatching: List<HomeItem>, val apps: List<HomeApp>)
interface HomeScreen { fun build(ctx: Context, model: HomeModel, actions: HomeActions): View }
interface HomeActions {
    fun openItem(item: HomeItem) {}
    fun openApp(app: HomeApp) {}
    fun search() {}
    fun openSettings() {}
}
