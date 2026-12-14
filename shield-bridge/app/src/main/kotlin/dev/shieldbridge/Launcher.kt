package dev.shieldbridge

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import java.net.URISyntaxException

/** Starts other apps from the bridge: Watch Next intents, plain deep links, or app packages. */
object Launcher {

    data class Result(val ok: Boolean, val message: String, val launched: String = "")

    /** Whether Android will let a background service start another app's activity. */
    fun canLaunchFromBackground(ctx: Context): Boolean = Settings.canDrawOverlays(ctx)

    fun launchIntentUri(ctx: Context, intentUri: String): Result {
        // archive://<identifier>: an Internet Archive film, resolved to a file and opened in VLC (0.2.14)
        if (Archive.isArchiveUri(intentUri)) return Archive.play(ctx, Archive.idOf(intentUri))
        val intent = try {
            Intent.parseUri(intentUri, Intent.URI_INTENT_SCHEME)
        } catch (e: URISyntaxException) {
            // Not intent:// syntax; most likely a bare URL.
            return launchUrl(ctx, intentUri)
        }
        // Defensive: a selector or component pointing at us makes no sense here.
        intent.selector = null
        return start(ctx, intent, intentUri)
    }

    fun launchUrl(ctx: Context, url: String): Result {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
        return start(ctx, intent, url)
    }

    fun launchPackage(ctx: Context, pkg: String): Result {
        val pm = ctx.packageManager
        val intent = pm.getLeanbackLaunchIntentForPackage(pkg) ?: pm.getLaunchIntentForPackage(pkg)
            ?: return Result(false, "no launch intent for $pkg")
        return start(ctx, intent, pkg)
    }

    private const val PLAY_STORE = "com.android.vending"

    /** The app's Play Store page on the TV, where one press of Install finishes it. */
    fun openStorePage(ctx: Context, pkg: String): Result {
        val market = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=" + Uri.encode(pkg))).setPackage(PLAY_STORE)
        val r = start(ctx, market, "store page for $pkg")
        if (r.ok) return r
        return start(ctx, Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=" + Uri.encode(pkg))), "store page for $pkg")
    }

    /** The Play Store's own search results for [query], shown on the TV. */
    fun openStoreSearch(ctx: Context, query: String): Result {
        val q = Uri.encode(query)
        val market = Intent(Intent.ACTION_VIEW, Uri.parse("market://search?q=$q&c=apps")).setPackage(PLAY_STORE)
        val r = start(ctx, market, "store search for $query")
        if (r.ok) return r
        return start(ctx, Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/search?q=$q&c=apps")).setPackage(PLAY_STORE), "store search for $query")
    }

    /** Android's settings page for an app: permissions, storage, force stop. */
    fun openAppSettings(ctx: Context, pkg: String): Result {
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$pkg"))
        return start(ctx, intent, "settings for $pkg")
    }

    fun isInstalled(ctx: Context, pkg: String): Boolean = try {
        ctx.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (e: Exception) {
        false
    }

    private fun start(ctx: Context, intent: Intent, what: String): Result {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            ctx.startActivity(intent)
            val warn = if (!canLaunchFromBackground(ctx))
                " (warning: 'Display over other apps' is not granted, Android may have blocked this background launch)"
            else ""
            Result(true, "launched$warn", what)
        } catch (e: ActivityNotFoundException) {
            Result(false, "no app can handle: $what")
        } catch (e: SecurityException) {
            Result(false, "security exception: ${e.message}")
        } catch (e: Exception) {
            Result(false, "launch failed: ${e.javaClass.simpleName}: ${e.message}")
        }
    }
}
