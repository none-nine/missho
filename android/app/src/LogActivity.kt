package io.github.none_nine.missho

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.ListView
import android.widget.TextView
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** ログの一覧。新しい順で、日ごとに見出しを付ける */
class LogActivity : Activity() {
    private lateinit var list: ListView
    private var rows = emptyList<Any>() // 日付の見出し（String）か、AppLog.Entry
    private lateinit var date: SimpleDateFormat
    private val time = SimpleDateFormat("HH:mm", Locale.US)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppLog.open(this)
        date = SimpleDateFormat(getString(R.string.log_date), Locale(getString(R.string.log_date_language))) // 曜日も、画面の文と同じ言語で出す
        val root = fullScreen()
        paint(root, getColor(R.color.light), true)
        layoutInflater.inflate(R.layout.log, root)
        findViewById<View>(R.id.back).setOnClickListener { finish() }
        findViewById<TextView>(R.id.note).setText(if (Settings(this).logging) R.string.log_note else R.string.log_note_off)
        findViewById<View>(R.id.copy).setOnClickListener { copy(it as TextView) }
        list = findViewById(R.id.list)
        list.adapter = adapter
    }

    override fun onResume() {
        super.onResume()
        AppLog.onChange = ::show
        show()
    }

    override fun onPause() {
        AppLog.onChange = null
        super.onPause()
    }

    private fun show() {
        rows = AppLog.entries().groupBy { date.format(Date(it.time)) }.flatMap { (day, entries) -> listOf<Any>(day) + entries }
        adapter.notifyDataSetChanged()
        findViewById<View>(R.id.empty).visibility = if (rows.isEmpty()) View.VISIBLE else View.GONE
        findViewById<View>(R.id.copy).visibility = if (rows.isEmpty()) View.INVISIBLE else View.VISIBLE
    }

    private fun detail(entry: AppLog.Entry): String = when (entry.event.detail) {
        Detail.NONE -> ""
        Detail.LENGTH -> getString(R.string.log_length, entry.value)
        Detail.TIMES -> getString(R.string.log_times, entry.value)
        Detail.NAME -> entry.value
        Detail.WHY -> Why.entries.firstOrNull { it.name == entry.value }?.let { getString(it.text) }.orEmpty()
    }

    /** 不具合の報告に貼れるよう、Mac の名前は入れない */
    private fun copy(button: TextView) {
        copyText(rows.joinToString("\n") { row ->
            if (row !is AppLog.Entry) return@joinToString row.toString()
            val detail = if (row.event.detail == Detail.NAME) "" else detail(row)
            "${time.format(Date(row.time))} ${getString(row.event.text)} $detail".trim()
        }, button)
    }

    private val adapter = object : BaseAdapter() {
        override fun getCount() = rows.size
        override fun getItem(position: Int) = rows[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getViewTypeCount() = 2
        override fun getItemViewType(position: Int) = if (rows[position] is AppLog.Entry) 0 else 1

        override fun getView(position: Int, old: View?, parent: ViewGroup): View {
            val row = rows[position]
            if (row !is AppLog.Entry) {
                return (old ?: layoutInflater.inflate(R.layout.log_date, parent, false)).also { (it as TextView).text = row.toString() }
            }
            return (old ?: layoutInflater.inflate(R.layout.log_row, parent, false)).also {
                it.findViewById<TextView>(R.id.time).text = time.format(Date(row.time))
                it.findViewById<TextView>(R.id.what).setText(row.event.text)
                it.findViewById<TextView>(R.id.detail).text = detail(row)
            }
        }
    }
}

/** コピーし、ボタンの文を少しの間変えて知らせる */
fun Context.copyText(text: String, button: TextView) {
    getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Missho:A", text))
    button.setText(R.string.copied)
    button.postDelayed({ button.setText(R.string.copy_all) }, 2_000)
}
