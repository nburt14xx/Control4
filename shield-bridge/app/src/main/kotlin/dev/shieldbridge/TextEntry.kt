package dev.shieldbridge

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Types text into whatever text box has focus on the TV (POST /api/text).
 *
 * An accessibility service, not a keyboard: Gboard stays the Shield's keyboard
 * and nothing about typing with the remote changes. It is turned on once under
 * Settings > Accessibility. It only touches the focused editable field, and
 * only when Control4 asks; it ignores every event Android sends it.
 *
 * Apps that draw their own keyboard (Netflix, YouTube, Prime Video) have no
 * focused text field, so there is nothing to type into: the call fails with
 * "no text box has focus".
 */
class TextEntryService : AccessibilityService() {

    override fun onServiceConnected() {
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onInterrupt() {}

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        @Volatile
        var instance: TextEntryService? = null
            private set
    }
}

object TextEntry {

    data class Result(
        val ok: Boolean,
        val message: String,
        val text: String = "",
        val hint: String = "",
        val pkg: String = "",
        val password: Boolean = false,
    )

    /** Turned on in Settings > Accessibility (and Android has bound it). */
    fun enabled(ctx: Context): Boolean {
        val me = ComponentName(ctx, TextEntryService::class.java).flattenToString()
        val list = Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: ""
        return list.split(':').any { it.equals(me, ignoreCase = true) }
    }

    fun running(): Boolean = TextEntryService.instance != null

    /**
     * op: get | set | append | backspace | clear | enter
     *  - set replaces the field's whole text with [text] (the Control4 page
     *    keeps its own copy and sends it after every key);
     *  - append adds [text]; backspace removes [count] characters from the end.
     */
    fun perform(ctx: Context, op: String, text: String, count: Int): Result {
        val svc = TextEntryService.instance
            ?: return Result(false, if (enabled(ctx)) "text entry is starting; try again" else
                "text entry is off: on the Shield open Settings > Device Preferences > Accessibility > Shield Bridge: text entry")
        val node = focusedField(svc) ?: return Result(false, "no text box has focus on the TV")
        try {
            val current = currentText(node)
            val ok: Boolean
            when (op) {
                "get" -> return describe(node, true, "ok", current)
                "set" -> ok = setText(node, text)
                "append" -> ok = setText(node, current + text)
                "backspace" -> ok = setText(node, dropLast(current, count.coerceAtLeast(1)))
                "clear" -> ok = setText(node, "")
                "enter" -> return enter(node, current)
                else -> return Result(false, "unknown op $op (get, set, append, backspace, clear, enter)")
            }
            node.refresh()
            return describe(node, ok, if (ok) "ok" else "the text box refused the text", currentText(node))
        } finally {
            @Suppress("DEPRECATION")
            node.recycle()
        }
    }

    /**
     * Clicks whatever has focus on the TV, as the remote's OK would. The
     * playlist player uses it once when a link opened a title's page instead
     * of playing (Play is usually focused there). Needs the text entry service.
     */
    fun pressOk(): Boolean {
        val svc = TextEntryService.instance ?: return false
        return try {
            val root = svc.rootInActiveWindow ?: return false
            val focus = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                ?: root.findFocus(AccessibilityNodeInfo.FOCUS_ACCESSIBILITY) ?: return false
            if (focus.isEditable) return false   // a search box: OK would do nothing useful
            var node: AccessibilityNodeInfo? = focus
            var hops = 0
            while (node != null && !node.isClickable && hops < 4) {
                node = node.parent
                hops++
            }
            node?.performAction(AccessibilityNodeInfo.ACTION_CLICK) ?: false
        } catch (e: Exception) {
            false
        }
    }

    private fun focusedField(svc: AccessibilityService): AccessibilityNodeInfo? {
        val root = svc.rootInActiveWindow
        val focus = root?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            ?: svc.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (focus != null && focus.isEditable) return focus
        return null
    }

    /** The field's text, without the grey hint some fields report as text. */
    private fun currentText(node: AccessibilityNodeInfo): String {
        if (Build.VERSION.SDK_INT >= 26 && node.isShowingHintText) return ""
        return node.text?.toString() ?: ""
    }

    private fun setText(node: AccessibilityNodeInfo, value: String): Boolean {
        val args = Bundle()
        args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value)
        return node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    /** Removes [n] characters, never splitting an emoji or accented pair. */
    private fun dropLast(s: String, n: Int): String {
        var end = s.length
        repeat(n) {
            if (end <= 0) return ""
            end = s.offsetByCodePoints(end, -1)
        }
        return s.substring(0, end)
    }

    /** The keyboard's Enter / Search / Go key (Android 11+). */
    private fun enter(node: AccessibilityNodeInfo, current: String): Result {
        if (Build.VERSION.SDK_INT < 30) {
            return describe(node, false, "Enter needs Android 11; press OK on the remote", current)
        }
        val ok = node.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        return describe(node, ok, if (ok) "ok" else "the text box has no Enter action; press OK on the remote", current)
    }

    private fun describe(node: AccessibilityNodeInfo, ok: Boolean, msg: String, text: String): Result {
        val hint = if (Build.VERSION.SDK_INT >= 26) node.hintText?.toString() ?: "" else ""
        return Result(ok, msg, if (node.isPassword) "" else text, hint, node.packageName?.toString() ?: "", node.isPassword)
    }
}
