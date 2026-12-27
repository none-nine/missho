package io.github.none_nine.missho

import android.accessibilityservice.AccessibilityService
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.pm.PackageManager
import android.graphics.PixelFormat
import android.os.Handler
import android.os.PersistableBundle
import android.os.SystemClock
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent

/** 読み取りの結果。文章は送り終えたら捨て、どこにも保存しない */
sealed class Clip {
    /**
     * copiedAt は、コピーした時刻（SystemClock.elapsedRealtime と同じ時計）。
     * stamp は、同じコピーかを見分けるための値（markDone に渡す）
     */
    class Text(val text: String, val copiedAt: Long, val stamp: Long) : Clip()
    /** パスワードなど「隠す」印つき。中身は読まない */
    object Secret : Clip()
    /** 画像など文字でないもの、空 */
    object Other : Clip()
    /** 前に扱い終えたもの（合図が余分に来ただけ）か、Mac から届いたもの。中身は読まない */
    object Done : Clip()
    /** 空。Android は、コピーから1時間でクリップボードを空にする */
    object Empty : Clip()
    /** 前面になれず、読むのを断られた（読み直してもだめだった） */
    object Failed : Clip()
}

/**
 * 裏でコピーに気づき、クリップボードを読む。
 *
 * 前面にないアプリは読めないので、見えない 1x1 の窓を一瞬だけ前面にして読み、すぐ片付ける。
 * 中身やその一部を記録しないこと。
 */
class ClipReader(
    private val service: AccessibilityService,
    private val handler: Handler,
    private val onCopied: () -> Unit,
) {
    private val clipboard = service.getSystemService(ClipboardManager::class.java)
    private val windows = service.getSystemService(WindowManager::class.java)
    private var window: View? = null
    private val waiting = mutableListOf<(Clip) -> Unit>()
    private val copied = Runnable { onCopied() }
    private var retried = false // 断られて、もう読み直したか
    private val retry = Runnable { open() }

    // クリップボードに入った時刻で、同じコピーかを見分ける（中身は覚えない）
    private var lastDone = 0L

    /** 最後に読んだコピーの stamp */
    var lastRead = 0L
        private set

    /** 最後に読んだコピーの時刻（elapsedRealtime の時計）。まだ読めていなければ null */
    var copiedAt: Long? = null
        private set

    /** このコピーは扱い終えた。もう一度合図が来ても送らない */
    fun markDone(stamp: Long) {
        if (stamp != 0L) lastDone = stamp
    }

    /**
     * Mac のコピーを入れる。書くだけなら前面でなくてよい。
     * 目印と、Mac でコピーした時刻を添える（送り返さないため。アプリが再起動しても見分けられる）
     */
    fun put(text: String, copiedAt: Long): Boolean = try {
        val wall = System.currentTimeMillis() - (SystemClock.elapsedRealtime() - copiedAt)
        val clip = ClipData.newPlainText("Missho", text)
        clip.description.extras = PersistableBundle().apply { putLong(FROM_MAC, wall) }
        clipboard.setPrimaryClip(clip)
        this.copiedAt = copiedAt
        true
    } catch (_: RuntimeException) { // 大きすぎると、端末が受け付けない
        false
    }

    fun onEvent(event: AccessibilityEvent) {
        if (!looksLikeCopy(event)) return
        // 1回のコピーで合図が2つ来ることがあるので、まとめて1回にする
        handler.removeCallbacks(copied)
        handler.postDelayed(copied, 300)
    }

    /**
     * コピーの合図か。コピーの小窓は FrameLayout として届くが、文章は「コピーした内容の
     * プレビュー」（または空）なので、名前では見分けられない。違うとわかるものを除く。
     * 余分に来た合図は、読むときにコピーの時刻で見分ける（Clip.Done）。
     */
    private fun looksLikeCopy(event: AccessibilityEvent): Boolean {
        val texts = event.text.mapNotNull { it?.toString() }
        if (event.eventType == AccessibilityEvent.TYPE_ANNOUNCEMENT) return texts.any { it in copySigns }
        if (event.className?.toString() != "android.widget.FrameLayout") return false // 音量の窓など
        if (texts.size >= 2 && service.getString(android.R.string.copy) in texts) return false // 選択メニュー
        return texts.firstOrNull() !in otherWindows
    }

    /** 読み上げ用の「テキストをコピーしました」（Android 15 で届く） */
    private val copySigns by lazy { systemuiTexts("clipboard_text_copied", "clipboard_content_copied") }

    /** コピーではない systemui の窓の名前 */
    private val otherWindows by lazy { systemuiTexts("accessibility_desc_notification_shade", "status_bar") }

    /** systemui の文章を、端末の言語で読む */
    private fun systemuiTexts(vararg names: String): Set<String> {
        val systemui = "com.android.systemui"
        return try {
            val resources = service.packageManager.getResourcesForApplication(systemui)
            names.map { resources.getIdentifier(it, "string", systemui) }
                .filter { it != 0 }
                .map { resources.getString(it) }
                .toSet()
        } catch (_: PackageManager.NameNotFoundException) {
            emptySet()
        }
    }

    /**
     * 読み終わったら done を1回だけ呼ぶ。読む前にもう一度頼まれたら、1回読んで両方に答える。
     * 断られたときは、少し待って1回だけ読み直す
     */
    fun read(done: (Clip) -> Unit) {
        waiting += done
        if (waiting.size > 1) return // 読んでいる途中か、読み直しを待っている
        retried = false
        open()
    }

    private fun open() {
        val view = object : View(service) {
            override fun onWindowFocusChanged(focused: Boolean) {
                super.onWindowFocusChanged(focused)
                if (focused && window === this) finish()
            }
        }
        val params = WindowManager.LayoutParams(
            1, 1,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            // ALT_FOCUSABLE_IM: 前面になっても、開いているキーボードを閉じさせない
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM,
            PixelFormat.TRANSLUCENT,
        )
        window = view
        try {
            windows.addView(view, params)
        } catch (_: RuntimeException) {
            window = null
            answer(Clip.Failed)
            return
        }
        // 前面になれないまま残ると操作の邪魔になるので、必ず片付ける。
        // 端末が重いと知らせが遅れることがあるので、その直前にもう一度だけ読む
        handler.postDelayed({ if (window === view) finish() }, 2_000)
    }

    private fun finish() {
        val view = window
        handler.post { // 窓の知らせの途中で窓を消さない
            if (view == null || window !== view) return@post
            val clip = take()
            removeWindow()
            answer(clip)
        }
    }

    private fun answer(clip: Clip) {
        if (clip == Clip.Failed && !retried) {
            retried = true
            AppLog.trace("クリップボードを読めない。もう一度読む")
            handler.postDelayed(retry, RETRY_DELAY)
            return
        }
        val all = waiting.toList()
        waiting.clear()
        all.forEach { it(clip) }
    }

    fun close() {
        handler.removeCallbacks(retry)
        waiting.clear()
        removeWindow()
    }

    private fun removeWindow() {
        val view = window ?: return
        window = null
        windows.removeViewImmediate(view)
    }

    private fun take(): Clip = try {
        val description = clipboard.primaryClipDescription
        lastRead = description?.timestamp ?: 0
        val fromMac = description?.extras?.getLong(FROM_MAC, 0) ?: 0
        if (description != null) {
            val wall = if (fromMac != 0L) fromMac else description.timestamp
            val age = (System.currentTimeMillis() - wall).coerceAtLeast(0)
            copiedAt = SystemClock.elapsedRealtime() - age
        }
        when {
            // 前面になれていれば読めるので、何もなければ空。前面でなければ断られている
            description == null -> if (window?.hasWindowFocus() == true) Clip.Empty else Clip.Failed
            fromMac != 0L || (lastRead != 0L && lastRead == lastDone) -> Clip.Done
            description.extras?.getBoolean(ClipDescription.EXTRA_IS_SENSITIVE) == true -> Clip.Secret
            else -> {
                val text = clipboard.primaryClip?.getItemAt(0)?.text?.toString()
                if (text.isNullOrBlank()) Clip.Other else Clip.Text(text, copiedAt!!, lastRead)
            }
        }
    } catch (_: RuntimeException) {
        Clip.Failed
    }

    private companion object {
        const val FROM_MAC = "io.github.none_nine.missho.copied_at"
        const val RETRY_DELAY = 500L // 読み直しまで含めても、Mac が返事を待つ10秒に収まる
    }
}
