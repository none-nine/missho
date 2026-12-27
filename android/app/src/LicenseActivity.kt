package io.github.none_nine.missho

import android.app.Activity
import android.os.Bundle
import android.view.View
import android.widget.TextView

/** アプリに入っている、ほかの人が作った部品の、著作権の表示とライセンスの全文 */
class LicenseActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = fullScreen()
        paint(root, getColor(R.color.light), true)
        layoutInflater.inflate(R.layout.license, root)
        findViewById<View>(R.id.back).setOnClickListener { finish() }
        // 元の文章は幅80文字で改行してある。スマホの幅で読みやすいよう、段落の中の改行と字下げだけを外す
        val text = assets.open("apache-2.0.txt").use { it.readBytes().decodeToString() }
        findViewById<TextView>(R.id.full).text = text.trim().split(Regex("\\n[ \\t]*\\n")).joinToString("\n\n") { part ->
            part.trim().replace(Regex("\\s*\\n\\s*"), " ")
        }
    }
}
