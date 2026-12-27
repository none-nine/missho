package io.github.none_nine.missho

import android.Manifest
import android.animation.ValueAnimator
import android.app.Activity
import android.app.Dialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.Switch
import android.widget.TextView
import java.io.IOException
import java.security.GeneralSecurityException
import io.github.none_nine.missho.LinkService.Status

/** ふだんの1画面と、Mac の登録 */
class MainActivity : Activity() {
    /** 登録の途中の画面。NONE なら、今の状態の画面を出す */
    private enum class Step { NONE, SCAN, REGISTERING, DONE }

    private lateinit var root: FrameLayout
    private lateinit var ninja: Ninja
    private lateinit var settings: Settings
    private var layout = 0
    private var step = Step.NONE
    private var dialog: Dialog? = null
    private var help: Dialog? = null
    private var camera: QrCamera? = null
    private var front = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AppLog.open(this)
        settings = Settings(this)
        root = fullScreen()
        ninja = Ninja(this)
        root.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            // 折りたたみなどで大きさが変わっても、画面が作り直されないことがある
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) root.post(::fit)
        }
        // 画面の作り直しや、履歴から開いたときに、前のリンクをもう一度使わない
        val again = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        show()
        if (!again) open(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    override fun onResume() {
        super.onResume()
        front = true
        LinkService.onChange = ::show
        LinkService.onReceived = ninja::scroll
        LinkService.current?.opened()
        show()
    }

    override fun onPause() {
        front = false
        LinkService.onChange = null
        LinkService.onReceived = null
        if (step == Step.SCAN) go(Step.NONE) // カメラは、映している間だけ使う
        super.onPause()
    }

    override fun onStop() {
        ninja.leave()
        super.onStop()
    }

    override fun onDestroy() {
        dialog?.dismiss()
        help?.dismiss()
        super.onDestroy()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        when (step) {
            Step.SCAN, Step.DONE -> go(Step.NONE)
            else -> @Suppress("DEPRECATION") super.onBackPressed()
        }
    }

    private fun go(next: Step) {
        if (step == Step.SCAN && next != Step.SCAN) closeCamera()
        step = next
        show()
    }

    // ---- 画面 ----

    /** 状態に合う見た目。ninja は忍者の動き（なければ立ち姿）、alert は「！」（忍者は静かにさせる） */
    private class Look(val title: Int, val note: Int, val back: Int, val ninja: Ninja.Event? = null,
                       val alert: Boolean = false, val action: Int = 0)

    private fun look(): Look {
        val service = LinkService.current
        val status = service?.status ?: Status.CONNECTING
        return when {
            step == Step.REGISTERING -> Look(R.string.registering, 0, R.color.back_waiting)
            service == null -> Look(R.string.access, R.string.access_note, R.color.back_access, Ninja.Event.SLEEP, action = R.string.open_settings)
            !settings.enabled -> Look(R.string.off_title, R.string.off_note, R.color.back_off, Ninja.Event.SLEEP)
            else -> when (status) {
                Status.CONNECTED -> Look(R.string.connected, 0, R.color.back_connected)
                Status.CONNECTING -> Look(R.string.connecting, 0, R.color.back_waiting)
                Status.SEARCHING -> Look(R.string.searching, 0, R.color.back_away, Ninja.Event.SEARCH)
                Status.NO_ANSWER -> Look(R.string.no_answer, R.string.no_answer_note, R.color.back_waiting, Ninja.Event.MAC_ASLEEP)
                Status.AWAY -> Look(R.string.away, R.string.away_note, R.color.back_away, Ninja.Event.SEARCH)
                Status.UPDATE_MAC -> Look(R.string.update_mac, R.string.update_mac_note, R.color.back_attention, alert = true)
                Status.UPDATE_PHONE -> Look(R.string.update_phone, R.string.update_phone_note, R.color.back_attention, alert = true)
                Status.UNVERIFIED -> Look(R.string.unverified, R.string.unverified_note, R.color.back_attention, Ninja.Event.SEARCH, action = R.string.scan)
            }
        }
    }

    private fun show() {
        if (LinkService.current != null) help?.dismiss() // オンにできた
        if (step == Step.DONE && settings.macName == null) step = Step.NONE // すぐに Mac の側で外された
        when {
            step == Step.DONE -> {
                put(R.layout.done, R.color.back_connected)
                find<TextView>(R.id.title).text = getString(R.string.registered, settings.macName)
                // ユーザー補助がオフなら、まだ終わりではないと伝える。押すと、オンにする画面になる
                val isOver = LinkService.current != null
                find<TextView>(R.id.note).setText(if (isOver) R.string.registered_note else R.string.registered_next)
                find<Button>(R.id.action).run {
                    setText(if (isOver) R.string.start else R.string.next)
                    setOnClickListener { go(Step.NONE) }
                }
            }
            step == Step.SCAN -> {
                put(R.layout.scan, R.color.back_scan)
                find<Button>(R.id.action).setOnClickListener { go(Step.NONE) }
            }
            step == Step.NONE && settings.macName == null -> {
                put(R.layout.unregistered, R.color.back_unregistered, Ninja.Event.QR)
                find<View>(R.id.menu).setOnClickListener { menu() }
                find<Button>(R.id.action).setOnClickListener { scan() }
            }
            else -> home(look())
        }
    }

    private fun home(look: Look) {
        put(R.layout.home, look.back, look.ninja, look.alert)
        find<View>(R.id.menu).run {
            visibility = if (step == Step.NONE) View.VISIBLE else View.INVISIBLE
            setOnClickListener { menu() }
        }
        find<View>(R.id.alert).visibility = if (look.alert) View.VISIBLE else View.GONE
        write(find(R.id.title), getString(look.title))
        write(find(R.id.note), when {
            look.title == R.string.connected -> settings.macName.orEmpty()
            look.note != 0 -> getString(look.note)
            else -> ""
        })
        find<Button>(R.id.action).run {
            visibility = if (look.action != 0) View.VISIBLE else View.GONE
            if (look.action != 0) setText(look.action)
            setOnClickListener {
                if (look.action == R.string.scan) scan()
                else openAccess()
            }
        }
        find<Button>(R.id.help).run {
            visibility = if (look.title == R.string.access && isFromFile()) View.VISIBLE else View.GONE
            setOnClickListener { help() }
        }
        find<BigSwitch>(R.id.share).run {
            visibility = if (step == Step.NONE && look.action == 0) View.VISIBLE else View.GONE
            setOnCheckedChangeListener(null)
            isChecked = settings.enabled
            setOnCheckedChangeListener { _, on ->
                LinkService.share(settings, on)
                show()
            }
        }
    }

    /** 変わったときだけ書く（読み上げを繰り返さない）。新しい文は、背景と同じ速さで浮かび上がらせる */
    private fun write(view: TextView, text: String) {
        if (view.text.toString() == text) return
        val first = view.text.isEmpty()
        view.text = text
        view.animate().cancel()
        view.alpha = 1f
        if (first || !ValueAnimator.areAnimatorsEnabled()) return
        view.alpha = 0f
        view.animate().alpha(1f).duration = FADE
    }

    private fun put(next: Int, back: Int, event: Ninja.Event? = null, calm: Boolean = false) {
        ninja.event = event
        ninja.calm = calm
        val scanning = next == R.layout.scan || layout == R.layout.scan // 暗い画面との行き来は、すぐに変える
        paint(root, getColor(back), next != R.layout.scan, fade = layout != 0 && !scanning)
        if (layout == next) return
        layout = next
        (ninja.parent as? ViewGroup)?.removeView(ninja)
        root.removeAllViews()
        layoutInflater.inflate(next, root)
        root.findViewById<FrameLayout>(R.id.frame)?.addView(ninja, 0)
        fit()
    }

    /** 忍者の大きさと位置を、画面に合わせる。小さい画面では、下のボタンまで見えるように縮める。縦に余裕があれば、少し下げて中央に寄せる */
    private fun fit() {
        val frame = root.findViewById<FrameLayout>(R.id.frame) ?: return
        val place = frame.layoutParams as ViewGroup.MarginLayoutParams
        val margin = frame.tag as? Int ?: place.topMargin.also { frame.tag = it } // レイアウトに書いた値
        val screen = resources.displayMetrics
        val spare = screen.heightPixels / screen.density - 700
        val part = if (layout == R.layout.unregistered) 0.38f else 0.46f
        place.height = minOf(screen.widthPixels, (screen.heightPixels * part).toInt())
        place.topMargin = margin + (spare.coerceIn(0f, 40f) * screen.density).toInt()
        frame.layoutParams = place
    }

    private fun <T : View> find(id: Int): T = root.findViewById(id)

    private fun tell(title: Int, note: Int, yes: Int = R.string.ok, action: (() -> Unit)? = null) {
        dialog?.dismiss()
        dialog = ask(getString(title), getString(note), yes, action = action)
    }

    // ---- メニュー ----

    private fun menu() {
        dialog?.dismiss()
        dialog = Dialog(this, R.style.Panel).apply {
            setContentView(R.layout.menu)
            window!!.run {
                val density = resources.displayMetrics.density
                attributes = attributes.apply {
                    gravity = Gravity.TOP or Gravity.END
                    x = (16 * density).toInt()
                    y = (56 * density).toInt()
                    dimAmount = 0.45f
                }
                setLayout(minOf((348 * density).toInt(), resources.displayMetrics.widthPixels - (32 * density).toInt()), -2)
            }
            findViewById<TextView>(R.id.access_state).setText(if (LinkService.current != null) R.string.on else R.string.off)
            findViewById<View>(R.id.access).setOnClickListener { dismiss(); openAccess() }
            findViewById<View>(R.id.clipboard).run {
                if (!hasClipboardNotice()) visibility = View.GONE
                setOnClickListener { dismiss(); clipboardNotice() }
            }
            findViewById<Switch>(R.id.logging).run {
                isChecked = settings.logging
                setOnCheckedChangeListener { _, on -> settings.logging = on }
            }
            findViewById<View>(R.id.log).setOnClickListener { dismiss(); startActivity(Intent(context, LogActivity::class.java)) }
            findViewById<View>(R.id.about).setOnClickListener { dismiss(); startActivity(Intent(context, AboutActivity::class.java)) }
            val registered = if (settings.macName == null) View.GONE else View.VISIBLE
            for (id in listOf(R.id.again, R.id.unpair_line, R.id.unpair)) findViewById<View>(id).visibility = registered
            findViewById<View>(R.id.again).setOnClickListener { dismiss(); scanAgain() }
            findViewById<View>(R.id.unpair).setOnClickListener { dismiss(); unpair() }
            show()
        }
    }

    private fun openAccess() = openSettings(Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS))

    private fun openInfo() = openSettings(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

    /** Android 13 は、ほかのアプリから「アプリ情報」を直接開くと、右上の ⋮ が出ない。一覧から開いてもらう */
    private val infoFromList = Build.VERSION.SDK_INT == 33

    private fun openAppList() = openSettings(Intent(android.provider.Settings.ACTION_MANAGE_APPLICATIONS_SETTINGS))

    /** ファイルから入れたか。そのときだけ、Android（13 から）がユーザー補助を止める */
    private fun isFromFile() = Build.VERSION.SDK_INT >= 33 && packageManager.getInstallSourceInfo(packageName).packageSource in
        setOf(PackageInstaller.PACKAGE_SOURCE_LOCAL_FILE, PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)

    /** 止められたときの手順。設定から戻ったときに続きを読めるよう、オンになるまで開いておく */
    private fun help() {
        help?.dismiss()
        help = Dialog(this, R.style.Panel).apply {
            setContentView(R.layout.help)
            val screen = resources.displayMetrics
            window!!.setLayout(screen.widthPixels - (48 * screen.density).toInt(), ViewGroup.LayoutParams.WRAP_CONTENT)
            findViewById<View>(R.id.access).setOnClickListener { openAccess() }
            findViewById<Button>(R.id.info).run {
                if (infoFromList) setText(R.string.help_list)
                setOnClickListener { if (infoFromList) openAppList() else openInfo() }
            }
            if (infoFromList) findViewById<TextView>(R.id.step_2).setText(R.string.help_2_list)
            findViewById<View>(R.id.close).setOnClickListener { dismiss() }
            show()
        }
    }

    /**
     * アクセス通知の設定がある端末か（Android 12 から）。値はアプリから読めない。
     * 端末が知っている設定なら断られ、知らない名前なら、断られずに null が返る
     */
    private fun hasClipboardNotice() = Build.VERSION.SDK_INT >= 31 && try {
        android.provider.Settings.Secure.getString(contentResolver, CLIPBOARD_NOTICE) != null
    } catch (_: SecurityException) {
        true
    }

    /** アプリからは切り替えられないので、注意書きを見せてから端末の設定を開く */
    private fun clipboardNotice() = tell(R.string.clipboard_title, R.string.clipboard_note, R.string.open_settings) {
        openSettings(Intent("android.settings.PRIVACY_CONTROLS"), Intent(android.provider.Settings.ACTION_PRIVACY_SETTINGS))
    }

    /** 端末の設定を開く。その画面がない端末もあるので、順に試し、だめなら設定の最初の画面、それもなければ案内を出す */
    private fun openSettings(vararg screens: Intent) {
        for (screen in listOf(*screens, Intent(android.provider.Settings.ACTION_SETTINGS))) {
            try {
                return startActivity(screen)
            } catch (_: ActivityNotFoundException) { // この端末にはない
            } catch (_: SecurityException) { // ほかのアプリからは開けない
            }
        }
        tell(R.string.no_settings, R.string.no_settings_note)
    }

    private fun unpair() {
        dialog = ask(getString(R.string.unpair_title, settings.macName), getString(R.string.unpair_note), R.string.unpair_yes, danger = true) {
            settings.forgetMac()
            AppLog.add(Event.UNREGISTERED, Why.BY_PHONE)
            LinkService.current?.settingsChanged(Why.UNREGISTERED)
            show()
        }
    }

    /** 登録し直す。今の登録は、新しい登録が済むまで残る（Settings.saveMac で入れ替わる） */
    private fun scanAgain() {
        val name = settings.macName ?: return
        dialog = ask(getString(R.string.again_title), getString(R.string.again_note, name), R.string.again_yes) { scan() }
    }

    // ---- QR コードを読み取る ----

    /** カメラの許可は、ボタンを押したときだけ聞く */
    private fun scan() {
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) startScan()
        else requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, names, results)
        when (results.firstOrNull()) {
            PackageManager.PERMISSION_GRANTED -> startScan()
            null -> {} // 答える前に閉じられた
            else -> tell(R.string.camera_denied, R.string.camera_denied_note, R.string.open_settings) {
                openInfo()
            }
        }
    }

    private fun startScan() {
        go(Step.SCAN)
        val view = find<TextureView>(R.id.preview)
        val qr = QrCamera(this, { text ->
            go(Step.NONE)
            read(Uri.parse(text))?.let(::register) // 自分でカメラを向けたので、改めて聞かない
        }, ::cameraFailed)
        val size = qr.size ?: return cameraFailed()
        camera = qr
        view.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
                if (camera !== qr) return
                texture.setDefaultBufferSize(size.width, size.height)
                // 縦向きの画面では、カメラの絵は縦長になる。つぶれないよう、上下のはみ出す分を切る
                view.setTransform(Matrix().apply {
                    setScale(1f, size.width.toFloat() / size.height * width / height, width / 2f, height / 2f)
                })
                qr.start(Surface(texture))
            }

            override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) {}
            override fun onSurfaceTextureUpdated(texture: SurfaceTexture) {}
            override fun onSurfaceTextureDestroyed(texture: SurfaceTexture) = true
        }
    }

    private fun cameraFailed() {
        go(Step.NONE)
        if (front) tell(R.string.camera_failed, R.string.camera_failed_note)
    }

    private fun closeCamera() {
        camera?.stop()
        camera = null
    }

    // ---- 登録 ----

    /** リンクは、ウェブページなど QR コード以外からも開ける。知らない Mac を登録しないよう、必ず確かめる */
    private fun open(intent: Intent) {
        val link = intent.data ?: return
        if (step == Step.REGISTERING) return
        go(Step.NONE)
        val registration = read(link) ?: return
        val note = getString(R.string.link_note) + settings.macName?.let { "\n" + getString(R.string.link_replace, it) }.orEmpty()
        dialog?.dismiss()
        dialog = ask(getString(R.string.link_title), note, R.string.link_yes) { register(registration) }
    }

    private fun read(link: Uri): Registration? = try {
        Registration.read(link)
    } catch (e: RefusedException) {
        failed(e.why)
        null
    }

    private fun register(registration: Registration) {
        if (step == Step.REGISTERING) return
        go(Step.REGISTERING)
        val number = settings.phoneNumber()
        Thread {
            val why = try {
                val mac = registration.run(number)
                settings.saveMac(mac)
                AppLog.add(Event.REGISTERED, mac.name)
                null
            } catch (e: RefusedException) {
                e.why
            } catch (_: IOException) {
                Why.NOT_REACHED
            } catch (e: GeneralSecurityException) {
                AppLog.trace("鍵をしまえない ${e.javaClass.simpleName}")
                Why.KEY_STORE
            } catch (e: RuntimeException) { // 保管庫は、こちらの種類の失敗も出す（ProviderException など）
                AppLog.trace("登録で想定外の失敗 ${e.javaClass.simpleName}")
                Why.KEY_STORE
            }
            runOnUiThread {
                if (why == null) LinkService.current?.settingsChanged(Why.CHANGED)
                if (isDestroyed) return@runOnUiThread
                go(if (why == null) Step.DONE else Step.NONE)
                why?.let(::failed)
            }
        }.start()
    }

    private fun failed(why: Why) {
        AppLog.add(Event.NOT_REGISTERED, why)
        tell(R.string.failed, when (why) {
            Why.WRONG_QR -> R.string.failed_wrong_qr
            Why.USED_QR -> R.string.failed_used_qr
            Why.NOT_REACHED -> R.string.failed_not_reached
            Why.CANNOT_SAVE -> R.string.failed_mac_save
            Why.KEY_STORE -> R.string.failed_key_store
            Why.UPDATE_MAC -> R.string.failed_update_mac
            Why.UPDATE_PHONE -> R.string.failed_update_phone
            else -> R.string.failed_unverified
        })
    }

    private companion object {
        const val CLIPBOARD_NOTICE = "clipboard_show_access_notifications"
    }
}
