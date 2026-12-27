package io.github.none_nine.missho

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** クイック設定のタイル。押すと、共有のオン・オフを切り替える。見えている間だけ動く */
class ShareTile : TileService() {
    private lateinit var settings: Settings

    override fun onCreate() {
        super.onCreate()
        AppLog.open(this)
        settings = Settings(this)
    }

    override fun onStartListening() {
        shown = this
        update()
    }

    override fun onStopListening() {
        if (shown === this) shown = null
    }

    override fun onDestroy() {
        if (shown === this) shown = null
        super.onDestroy()
    }

    /** 切り替えても共有できない理由。なければ null */
    private fun obstacle() = when {
        settings.macName == null -> R.string.tile_unregistered
        LinkService.current == null -> R.string.tile_access_off
        else -> null
    }

    private fun update() {
        val tile = qsTile ?: return
        val obstacle = obstacle()
        val on = obstacle == null && settings.enabled
        tile.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.subtitle = getString(obstacle ?: if (on) R.string.tile_on else R.string.tile_off)
        tile.updateTile()
    }

    override fun onClick() {
        // 他人がロック画面から切り替えられないようにする
        if (isLocked) unlockAndRun(::press) else press()
    }

    private fun press() {
        if (obstacle() != null) return openApp()
        LinkService.share(settings, !settings.enabled)
        update()
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun openApp() {
        val app = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, app, PendingIntent.FLAG_IMMUTABLE))
        } else {
            @Suppress("DEPRECATION") startActivityAndCollapse(app)
        }
    }

    companion object {
        @SuppressLint("StaticFieldLeak") // 見えている間だけ持つ
        private var shown: ShareTile? = null

        fun refresh() { shown?.update() }
    }
}
