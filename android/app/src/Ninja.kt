package io.github.none_nine.missho

import android.animation.ValueAnimator
import android.content.Context
import android.content.res.AssetManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.view.animation.PathInterpolator
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

/**
 * 忍者の絵。素材と再生の決まりは images/animation/ninja-animation-spec.md。
 * 1本を必ず最後まで再生してから次へ移る。途中で切ると姿勢が飛ぶため、状態が変わっても少し遅れて追いかける
 */
class Ninja(context: Context) : View(context) {
    /** 続いている間くり返す動き。入り → 本体のくり返し → 戻り */
    enum class Event(val enter: String?, val loops: List<String>, val exit: String?) {
        SEARCH(null, listOf("search_1_look", "search_2_question"), null),
        QR("qr_in", listOf("qr_2_show", "qr_3_breath", "qr_1_look", "qr_3_breath"), "qr_out"),
        SLEEP("sleep_in", listOf("sleep_1_breath", "sleep_1_breath", "sleep_2_nod"), "sleep_out"),
        MAC_ASLEEP("asleep_in", listOf("asleep_1_knock", "asleep_2_listen", "asleep_3_trouble"), "asleep_out");

        val names = listOfNotNull(enter, exit) + loops
    }

    /** 巻物の受け取り方。weight は出やすさ（合計100）。file の名前で設定に残るので、あとから変えない */
    enum class Scroll(val file: String, val title: Int, val weight: Int) {
        NORMAL("scroll", R.string.scroll_normal, 75),
        FUMBLE("scroll_rare_fumble", R.string.scroll_fumble, 8),
        BIRD("scroll_rare_bird", R.string.scroll_bird, 7),
        SMOKE("scroll_rare_smoke", R.string.scroll_smoke, 7),
        AVALANCHE("scroll_rare_avalanche", R.string.scroll_avalanche, 3),
    }

    /** 今のできごと。なければ null */
    var event: Event? = null
    /** 手を振ったり跳ねたりしない（困っている画面で、問題がないように見せない） */
    var calm = false

    private val settings = Settings(context)
    private val clips = HashMap<String, NinjaClip>() // 読めたもの。画面のスレッドだけが触る
    private var clip: NinjaClip? = null // 再生中の1本
    private var startedAt = 0L
    private var drawnAt = 0L
    private var looping: Event? = null // 入りを再生したできごと
    private var turn = 0
    private var scrollArrived = false
    private var catching = false // 今の1本が、巻物を受け取る動き

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO // 状態は文字で伝える
        if (Build.VERSION.SDK_INT >= 35) requestedFrameRate = 60f // 素材が60コマなので、それ以上は電池のむだ
        val assets = context.applicationContext.assets
        loader.execute {
            val start = SystemClock.elapsedRealtime()
            for (name in NAMES) {
                val clip = NinjaClip.load(assets, name)
                main.post { clips[name] = clip; invalidate() }
                if (name == BREATH) AppLog.trace("忍者が出るまで ${SystemClock.elapsedRealtime() - start}ms")
            }
            AppLog.trace("忍者を全部読むまで ${SystemClock.elapsedRealtime() - start}ms")
        }
    }

    /** Mac のコピーが届いた。続けて届いても、再生は1回にまとめる。受け取っている最中に届いた分は、動きを省く */
    fun scroll() {
        if (catching && SystemClock.uptimeMillis() - drawnAt <= PAUSED) return
        scrollArrived = true
    }

    /** 画面を離れた。まだ始めていない分を、次に開いたときに出さない */
    fun leave() { scrollArrived = false }

    override fun onDraw(canvas: Canvas) {
        val standing = clips[BREATH] ?: return
        val scale = minOf(width, height) / NinjaClip.SIZE
        canvas.translate((width - NinjaClip.SIZE * scale) / 2, (height - NinjaClip.SIZE * scale) / 2)
        canvas.scale(scale, scale)
        canvas.clipRect(0f, 0f, NinjaClip.SIZE, NinjaClip.SIZE) // 飛んでくるものは、最初から枠のすぐ外に置いてある
        if (!ValueAnimator.areAnimatorsEnabled()) { // 動きを減らす設定。立ち姿のまま
            scrollArrived = false
            return standing.draw(canvas, 0f)
        }
        val now = drawingTime
        var playing = clip
        if (playing == null || now - drawnAt > PAUSED) { // 初めてか、しばらく見えていなかった
            looping = null
            startedAt = now
            playing = next()
        }
        while (now - startedAt >= playing!!.millis) {
            startedAt += playing.millis
            playing = next()
        }
        clip = playing
        drawnAt = now
        playing.draw(canvas, (now - startedAt) * NinjaClip.FRAMES / 1000)
        postInvalidateOnAnimation()
    }

    /** 1本が終わったあとに再生するもの */
    private fun next(): NinjaClip = clips[nextName()] ?: clips.getValue(BREATH)

    private fun nextName(): String {
        catching = false
        looping?.let { now ->
            if (event == now && !scrollArrived) return now.loops[turn++ % now.loops.size]
            looping = null
            now.exit?.let { return it }
        }
        if (scrollArrived && Scroll.NORMAL.file in clips) {
            scrollArrived = false
            catching = true
            return pickScroll().file.takeIf { it in clips } ?: Scroll.NORMAL.file
        }
        event?.takeIf { it.names.all(clips::containsKey) }?.let { // 途中から欠けると姿勢が飛ぶので、そろってから
            looping = it
            turn = 0
            return it.enter ?: it.loops[turn++]
        }
        return (if (calm) CALM else BASES).random()
    }

    /** 裏メニューで選んだものから、出やすさに合わせて1つ。すべてオフなら標準 */
    private fun pickScroll(): Scroll {
        val off = settings.scrollsOff
        return Scroll.entries.filter { it.file !in off }.flatMap { scroll -> List(scroll.weight) { scroll } }.randomOrNull() ?: Scroll.NORMAL
    }

    private companion object {
        const val PAUSED = 500L
        const val BREATH = "base1_breath"
        val CALM = List(5) { BREATH } + List(3) { "base2_blink" }
        val BASES = CALM + listOf("base3_ear_left", "base4_ear_right", "base5_wave", "base6_jump")
        val NAMES = (BASES + Event.entries.flatMap { it.names } + Scroll.entries.map { it.file }).distinct()
        val main = Handler(Looper.getMainLooper())
        val loader = Executors.newSingleThreadExecutor { Thread(it, "ninja").apply { isDaemon = true } }
    }
}

/**
 * アニメーション1本。Lottie という形式のうち、忍者の素材が使っているものだけを読む：
 * 1色の塗りか線の、形の変わらない図形。動くのは、位置・回転・大きさ・濃さだけ。
 * 素材を作り直したときは、ほかの機能を使っていないかを確かめる
 */
class NinjaClip private constructor(private val layers: List<Layer>, frames: Int) {
    val millis = (frames * 1000 / FRAMES).toLong()

    fun draw(canvas: Canvas, frame: Float) {
        for (layer in layers) layer.placed = false
        for (index in layers.indices.reversed()) layers[index].draw(canvas, frame) // 先頭がいちばん手前
    }

    private class Layer(json: JSONObject) {
        val number = json.optInt("ind", -1)
        val parentNumber = json.optInt("parent", -1)
        var parent: Layer? = null
        var placed = false
        private val from = json.getDouble("ip").toFloat()
        private val until = json.getDouble("op").toFloat()
        private val move = Move(json.getJSONObject("ks"))
        private val place = Matrix()
        private val shapes = json.optJSONArray("shapes")?.objects().orEmpty().map(::Shape)

        fun draw(canvas: Canvas, frame: Float) {
            if (shapes.isEmpty() || frame < from || frame >= until) return
            val opacity = move.opacity.at(frame)[0] / 100
            if (opacity <= 0) return
            canvas.save()
            canvas.concat(place(frame))
            for (index in shapes.indices.reversed()) shapes[index].draw(canvas, opacity)
            canvas.restore()
        }

        /** 親の動きも合わせた位置 */
        private fun place(frame: Float): Matrix {
            if (!placed) {
                move.set(place, frame)
                parent?.let { place.postConcat(it.place(frame)) }
                placed = true
            }
            return place
        }
    }

    private class Shape(group: JSONObject) {
        private val path = Path()
        private val place = Matrix()
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private var opacity = 1f

        init {
            for (item in group.getJSONArray("it").objects()) when (item.getString("ty")) {
                "sh" -> path.add(item.getJSONObject("ks").getJSONObject("k"))
                "tr" -> Move(item).let { it.set(place, 0f); opacity *= it.opacity.at(0f)[0] / 100 }
                "fl", "st" -> {
                    val color = Value(item.getJSONObject("c")).at(0f)
                    paint.color = Color.rgb(color[0], color[1], color[2])
                    opacity *= Value(item.getJSONObject("o")).at(0f)[0] / 100
                    if (item.getString("ty") == "st") {
                        paint.style = Paint.Style.STROKE
                        paint.strokeWidth = Value(item.getJSONObject("w")).at(0f)[0]
                        paint.strokeCap = Paint.Cap.ROUND
                        paint.strokeJoin = Paint.Join.ROUND
                    }
                }
            }
        }

        fun draw(canvas: Canvas, layerOpacity: Float) {
            paint.alpha = (255 * opacity * layerOpacity).toInt().coerceIn(0, 255)
            canvas.save()
            canvas.concat(place)
            canvas.drawPath(path, paint)
            canvas.restore()
        }
    }

    /** 位置・回転・大きさ・濃さ */
    private class Move(json: JSONObject) {
        private val anchor = Value(json.getJSONObject("a"))
        private val position = Value(json.getJSONObject("p"))
        private val scale = Value(json.getJSONObject("s"))
        private val rotation = Value(json.getJSONObject("r"))
        val opacity = Value(json.getJSONObject("o"))

        fun set(matrix: Matrix, frame: Float) {
            val anchor = anchor.at(frame)
            matrix.setTranslate(-anchor[0], -anchor[1])
            scale.at(frame).let { matrix.postScale(it[0] / 100, it[1] / 100) }
            matrix.postRotate(rotation.at(frame)[0])
            position.at(frame).let { matrix.postTranslate(it[0], it[1]) }
        }
    }

    /** 1つの値。決まったコマの値の間を、緩急をつけてつなぐ */
    private class Value(json: JSONObject) {
        private class Key(val time: Float, val value: FloatArray, val ease: PathInterpolator?)
        private val keys: List<Key>
        private val now: FloatArray

        init {
            val raw = json.get("k")
            keys = if (raw is JSONArray && raw.opt(0) is JSONObject) raw.objects().map {
                Key(it.getDouble("t").toFloat(), it.getJSONArray("s").floats(), ease(it.optJSONObject("o"), it.optJSONObject("i")))
            } else listOf(Key(0f, if (raw is JSONArray) raw.floats() else floatArrayOf((raw as Number).toFloat()), null))
            now = FloatArray(keys[0].value.size)
        }

        fun at(frame: Float): FloatArray {
            if (frame <= keys[0].time) return keys[0].value
            if (frame >= keys.last().time) return keys.last().value
            var index = 0
            while (frame >= keys[index + 1].time) index++
            val (a, b) = keys[index] to keys[index + 1]
            val passed = (frame - a.time) / (b.time - a.time)
            val part = a.ease?.getInterpolation(passed) ?: passed
            for (i in now.indices) now[i] = a.value[i] + (b.value[i] - a.value[i]) * part
            return now
        }

        private fun ease(leave: JSONObject?, arrive: JSONObject?): PathInterpolator? {
            if (leave == null || arrive == null) return null
            fun JSONObject.first(name: String) = getJSONArray(name).getDouble(0).toFloat()
            return PathInterpolator(leave.first("x"), leave.first("y"), arrive.first("x"), arrive.first("y"))
        }
    }

    companion object {
        const val SIZE = 1024f
        const val FRAMES = 60f

        fun load(assets: AssetManager, name: String): NinjaClip {
            val json = JSONObject(assets.open("ninja/$name.json").use { it.readBytes().decodeToString() })
            val layers = json.getJSONArray("layers").objects().map(::Layer)
            val byNumber = layers.associateBy { it.number }
            for (layer in layers) layer.parent = byNumber[layer.parentNumber]
            return NinjaClip(layers, json.getInt("op"))
        }

        private fun JSONArray.objects() = List(length(), ::getJSONObject)
        private fun JSONArray.floats() = FloatArray(length()) { getDouble(it).toFloat() }

        /** 曲線のつなぎ目 v と、そこへ入る向き i、出る向き o */
        private fun Path.add(shape: JSONObject) {
            val (points, into, out) = listOf("v", "i", "o").map { name -> shape.getJSONArray(name).let { all -> List(all.length()) { all.getJSONArray(it).floats() } } }
            moveTo(points[0][0], points[0][1])
            val closed = shape.getBoolean("c")
            for (a in 0 until if (closed) points.size else points.size - 1) {
                val b = (a + 1) % points.size
                cubicTo(points[a][0] + out[a][0], points[a][1] + out[a][1], points[b][0] + into[b][0], points[b][1] + into[b][1], points[b][0], points[b][1])
            }
            if (closed) close()
        }
    }
}
