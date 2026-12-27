package io.github.none_nine.missho

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.util.TypedValue
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.widget.Button
import android.widget.CompoundButton
import android.widget.FrameLayout
import android.widget.Switch
import android.widget.TextView

/** 画面を端まで使い、中身は時計やボタンのバーに重ならないようにする。戻り値の中に中身を置く */
fun Activity.fullScreen(): FrameLayout {
    val root = FrameLayout(this)
    root.setOnApplyWindowInsetsListener { view, insets ->
        if (Build.VERSION.SDK_INT >= 30) {
            val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
        } else {
            @Suppress("DEPRECATION")
            view.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop, insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
        }
        insets
    }
    if (Build.VERSION.SDK_INT >= 30) window.setDecorFitsSystemWindows(false)
    setContentView(root)
    return root
}

private class Fade(val goal: Int, val animator: ValueAnimator)

/** 状態が変わったときに、色と文字を変える時間 */
const val FADE = 400L

/** 背景の色（fade なら、今の色から少しずつ変える）と、その上で読めるバーの文字の色 */
fun Activity.paint(root: View, color: Int, light: Boolean, fade: Boolean = false) {
    val before = (root.background as? ColorDrawable)?.color
    val running = root.tag as? Fade
    if (running == null || running.goal != color) {
        running?.animator?.cancel()
        root.tag = null
        if (!fade || before == null || before == color) root.setBackgroundColor(color)
        else root.tag = Fade(color, ValueAnimator.ofArgb(before, color).apply {
            duration = FADE
            addUpdateListener { root.setBackgroundColor(it.animatedValue as Int) }
            start()
        })
    }
    if (Build.VERSION.SDK_INT >= 30) {
        val dark = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
        window.insetsController?.setSystemBarsAppearance(if (light) dark else 0, dark)
    } else {
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
            if (light) View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR else 0
    }
}

/** 確認やお知らせの窓。action がなければ、閉じるボタンだけにする */
fun Activity.ask(title: String, note: String, yes: Int = R.string.ok, danger: Boolean = false, action: (() -> Unit)? = null): Dialog =
    Dialog(this, R.style.Panel).apply {
        setContentView(R.layout.question)
        val screen = this@ask.resources.displayMetrics
        window!!.setLayout(screen.widthPixels - (48 * screen.density).toInt(), ViewGroup.LayoutParams.WRAP_CONTENT)
        findViewById<TextView>(R.id.title).text = title
        findViewById<TextView>(R.id.note).text = note
        findViewById<Button>(R.id.no).run {
            if (action == null) visibility = View.GONE
            setOnClickListener { dismiss() }
        }
        findViewById<Button>(R.id.yes).run {
            setText(yes)
            if (danger) setBackgroundResource(R.drawable.pill_red)
            setOnClickListener { dismiss(); action?.invoke() }
        }
        show()
    }

/** 大きなオン・オフ */
class BigSwitch(context: Context, attributes: android.util.AttributeSet) : CompoundButton(context, attributes) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val density = resources.displayMetrics.density

    init {
        background = ColorDrawable(Color.TRANSPARENT)
        buttonDrawable = null
        isClickable = true
    }

    override fun setChecked(checked: Boolean) {
        super.setChecked(checked)
        invalidate() // 自分で描いているので、自動では描き直されない
    }

    override fun getAccessibilityClassName(): CharSequence = Switch::class.java.name

    @SuppressLint("DrawAllocation")
    override fun onDraw(canvas: Canvas) {
        val (width, height) = width.toFloat() to height.toFloat()
        val line = 3 * density
        val pill = context.getColor(if (isChecked) R.color.navy else R.color.gray)
        paint.color = pill
        paint.style = if (isChecked) Paint.Style.FILL else Paint.Style.STROKE
        paint.strokeWidth = line
        val edge = if (isChecked) 0f else line / 2
        canvas.drawRoundRect(edge, edge, width - edge, height - edge, height / 2, height / 2, paint)
        paint.style = Paint.Style.FILL
        val knob = 27 * density
        val inside = 9 * density + knob
        paint.color = if (isChecked) context.getColor(R.color.light) else pill
        canvas.drawCircle(if (isChecked) width - inside else inside, height / 2, knob, paint)
        paint.color = context.getColor(if (isChecked) R.color.light else R.color.ink)
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textAlign = Paint.Align.CENTER
        // 文字の大きさの設定を大きくしていても、枠からはみ出さないところまで
        paint.textSize = minOf(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 22f, resources.displayMetrics), 28 * density)
        val room = (width - inside - knob) / 2
        canvas.drawText(context.getString(if (isChecked) R.string.on else R.string.off), if (isChecked) room else width - room,
            height / 2 - (paint.ascent() + paint.descent()) / 2, paint)
    }
}
