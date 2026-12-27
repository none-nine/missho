package io.github.none_nine.missho

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.io.File
import java.io.IOException

/** ログに残すできごと。文は言語ファイルにある。名前はファイルに残るので、あとから変えない */
enum class Event(val text: Int, val detail: Detail) {
    SENT(R.string.log_sent, Detail.LENGTH),
    RECEIVED(R.string.log_received, Detail.LENGTH),
    NOT_SENT(R.string.log_not_sent, Detail.WHY),
    NOT_TAKEN(R.string.log_not_taken, Detail.WHY),
    CONNECTED(R.string.log_connected, Detail.NAME),
    DISCONNECTED(R.string.log_disconnected, Detail.WHY),
    NO_ANSWER(R.string.log_no_answer, Detail.TIMES),
    REFUSED(R.string.log_refused, Detail.WHY),
    NEW_PLACE(R.string.log_new_place, Detail.NONE),
    NOT_FOUND(R.string.log_not_found, Detail.NONE),
    REGISTERED(R.string.log_registered, Detail.NAME),
    NOT_REGISTERED(R.string.log_not_registered, Detail.WHY),
    UNREGISTERED(R.string.log_unregistered, Detail.WHY),
    SHARE_ON(R.string.log_share_on, Detail.NONE),
    SHARE_OFF(R.string.log_share_off, Detail.NONE),
    ACCESS_ON(R.string.log_access_on, Detail.NONE),
    ACCESS_OFF(R.string.log_access_off, Detail.NONE),
}

enum class Detail { NONE, LENGTH, TIMES, NAME, WHY }

/**
 * 画面に出すログ。文ではなく「時刻 できごと 値」で残し、見せるときに文にする（言語や文を変えても読めるように）。
 * 本文・パスワード・IP は渡さないこと。
 */
object AppLog {
    class Entry(val time: Long, val event: Event, val value: String)

    private const val MAX = 500
    private val entries = ArrayDeque<Entry>()
    private val main = Handler(Looper.getMainLooper())
    private var file: File? = null
    private var written = 0 // ファイルの行数
    private lateinit var settings: Settings
    var onChange: (() -> Unit)? = null // メインスレッドで呼ぶ

    @Synchronized
    fun open(context: Context) {
        if (file != null) return
        settings = Settings(context)
        File(context.filesDir, "log.txt").delete() // 前の版の、文のままの記録
        file = File(context.filesDir, "events.txt").also { f ->
            quietly { if (f.exists()) f.forEachLine { line -> read(line)?.let(::keep) } }
        }
        rewrite()
    }

    /** 見せるログに残す（記録がオフなら残さない）。長さや回数は数字、理由は Why の名前 */
    @Synchronized
    fun add(event: Event, value: String = "") {
        trace("$event ${if (event.detail == Detail.NAME) "" else value}")
        if (!settings.logging) return
        val last = entries.lastOrNull()
        // 応答なしは何度も続くので、1行にまとめて数える
        val times = if (event == Event.NO_ANSWER) ((last?.takeIf { it.event == event }?.value?.toIntOrNull() ?: 0) + 1).toString() else value
        val entry = Entry(System.currentTimeMillis(), event, times)
        keep(entry)
        quietly { file?.appendText(line(entry)) }
        if (++written > MAX * 2) rewrite()
        main.post { onChange?.invoke() }
    }

    fun add(event: Event, why: Why) = add(event, why.name)

    /** 開発用の細かい記録。端末の記録（logcat）にだけ流し、アプリには残さない */
    fun trace(message: String) {
        Log.i("Missho", message)
    }

    /** 新しい順 */
    @Synchronized
    fun entries(): List<Entry> = entries.reversed()

    private fun keep(entry: Entry) {
        if (entry.event == Event.NO_ANSWER && entries.lastOrNull()?.event == Event.NO_ANSWER) entries.removeLast()
        entries.addLast(entry)
        while (entries.size > MAX) entries.removeFirst()
    }

    private fun rewrite() {
        quietly { file?.writeText(entries.joinToString("", transform = ::line)) }
        written = entries.size
    }

    /** 空き容量がないなどで書けなくても、共有は止めない */
    private fun quietly(action: () -> Unit) = try {
        action()
    } catch (e: IOException) {
        trace("ログのファイルを扱えない ${e.javaClass.simpleName}")
    }

    private fun line(entry: Entry) = "${entry.time} ${entry.event.name} ${entry.value}\n"

    /** 読めない行（途中で切れたものや、知らないできごと）は飛ばす */
    private fun read(line: String): Entry? {
        val parts = line.split(" ", limit = 3)
        val time = parts[0].toLongOrNull() ?: return null
        val event = Event.entries.firstOrNull { it.name == parts.getOrNull(1) } ?: return null
        return Entry(time, event, parts.getOrElse(2) { "" })
    }
}
