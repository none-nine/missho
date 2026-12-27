package io.github.none_nine.missho

import android.app.Activity
import android.app.Dialog
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.Switch
import android.widget.TextView

/** アプリの版と機種。不具合の報告に貼れるよう、IP・Wi-Fi・Mac の名前は載せない */
class AboutActivity : Activity() {
    private var taps = 0
    private var tappedAt = 0L
    private var dialog: Dialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = fullScreen()
        paint(root, getColor(R.color.light), true)
        layoutInflater.inflate(R.layout.about, root)
        findViewById<View>(R.id.back).setOnClickListener { finish() }
        findViewById<View>(R.id.icon).setOnClickListener { iconTapped() }
        findViewById<View>(R.id.license).setOnClickListener { startActivity(Intent(this, LicenseActivity::class.java)) }
        val app = packageManager.getPackageInfo(packageName, 0)
        val facts = listOf(
            getString(R.string.about_version) to "${app.versionName} (${app.longVersionCode})",
            getString(R.string.about_model) to Build.MODEL,
            getString(R.string.about_android) to Build.VERSION.RELEASE,
        )
        val list = findViewById<ViewGroup>(R.id.facts)
        for ((label, value) in facts) {
            val row = layoutInflater.inflate(R.layout.about_row, list, false)
            row.findViewById<TextView>(R.id.label).text = label
            row.findViewById<TextView>(R.id.value).text = value
            list.addView(row)
        }
        findViewById<TextView>(R.id.copy).setOnClickListener { button ->
            copyText(facts.joinToString("\n") { (label, value) -> "$label: $value" }, button as TextView)
        }
    }

    override fun onDestroy() {
        dialog?.dismiss()
        super.onDestroy()
    }

    /** 続けて5回で裏メニュー。間があいたら数え直す */
    private fun iconTapped() {
        val now = SystemClock.elapsedRealtime()
        taps = if (now - tappedAt < TAP_GAP) taps + 1 else 1
        tappedAt = now
        if (taps < TAPS) return
        taps = 0
        secretMenu()
    }

    /** 裏メニュー。巻物の受け取り方を選ぶ */
    private fun secretMenu() {
        val settings = Settings(this)
        dialog?.dismiss()
        dialog = Dialog(this, R.style.Panel).apply {
            setContentView(R.layout.secret)
            val screen = resources.displayMetrics
            window!!.setLayout(minOf(screen.widthPixels - (48 * screen.density).toInt(), (400 * screen.density).toInt()), ViewGroup.LayoutParams.WRAP_CONTENT)
            val list = findViewById<ViewGroup>(R.id.scrolls)
            for (scroll in Ninja.Scroll.entries) {
                val row = layoutInflater.inflate(R.layout.secret_row, list, false) as Switch
                row.setText(scroll.title)
                row.isChecked = scroll.file !in settings.scrollsOff
                row.setOnCheckedChangeListener { _, on ->
                    settings.scrollsOff = if (on) settings.scrollsOff - scroll.file else settings.scrollsOff + scroll.file
                }
                list.addView(row)
            }
            findViewById<View>(R.id.close).setOnClickListener { dismiss() }
            show()
        }
    }

    private companion object {
        const val TAPS = 5
        const val TAP_GAP = 1000L
    }
}
