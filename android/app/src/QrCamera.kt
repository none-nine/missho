package io.github.none_nine.missho

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Size
import android.view.Surface
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.GlobalHistogramBinarizer
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader

/**
 * 背面のカメラの絵から QR コードを探す。start / stop と知らせは、メインスレッド。
 * 絵は調べたら捨て、どこにも保存しない。
 */
class QrCamera(context: Context, private val onFound: (String) -> Unit, private val onFailed: () -> Unit) {
    private val manager = context.getSystemService(CameraManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val worker = HandlerThread("qr").apply { start() }
    private val background = Handler(worker.looper)
    private var camera: CameraDevice? = null
    private var stopped = false
    private var found = false
    private var frames = 0
    private val id: String? = attempt {
        manager.cameraIdList.firstOrNull {
            manager.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == CameraCharacteristics.LENS_FACING_BACK
        }
    }

    /** 調べる絵の大きさ。1280x720 があればそれ、なければ 1920x1080 以下で一番大きいもの */
    val size: Size? = attempt {
        val all = id?.let { manager.getCameraCharacteristics(it)[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP] }
            ?.getOutputSizes(ImageFormat.YUV_420_888).orEmpty()
        all.firstOrNull { s -> s.width == 1280 && s.height == 720 }
            ?: all.filter { s -> s.width <= 1920 && s.height <= 1080 }.maxByOrNull { s -> s.width * s.height }
    }

    private val reader = size?.let { ImageReader.newInstance(it.width, it.height, ImageFormat.YUV_420_888, 2) }

    /** 許可を得てから呼ぶ。preview は、画面に映す先 */
    @SuppressLint("MissingPermission")
    fun start(preview: Surface) {
        val id = id ?: return fail("カメラがない")
        val reader = reader ?: return fail("使える大きさがない")
        reader.setOnImageAvailableListener({ source ->
            source.acquireLatestImage()?.use { look(it) }
        }, background)
        try {
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    if (stopped) return device.close()
                    camera = device
                    try {
                        watch(device, preview, reader.surface)
                    } catch (e: CameraAccessException) {
                        fail(device, "カメラを始められない ${e.reason}")
                    } catch (e: RuntimeException) { // 始める直前に使えなくなった
                        fail(device, "カメラを始められない ${e.javaClass.simpleName}")
                    }
                }

                override fun onDisconnected(device: CameraDevice) = fail(device, "ほかのアプリがカメラを使った")
                override fun onError(device: CameraDevice, error: Int) = fail(device, "カメラの失敗 $error")
            }, main)
        } catch (e: CameraAccessException) {
            fail("カメラを開けない ${e.reason}")
        } catch (e: RuntimeException) {
            fail("カメラを開けない ${e.javaClass.simpleName}")
        }
    }

    /** カメラを調べる途中の失敗は、カメラがないのと同じに扱う */
    private fun <T> attempt(action: () -> T?): T? = try {
        action()
    } catch (e: CameraAccessException) {
        null
    } catch (e: RuntimeException) {
        null
    }

    private fun fail(device: CameraDevice, why: String) {
        device.close()
        camera = null
        fail(why)
    }

    private fun fail(why: String) {
        AppLog.trace("カメラ: $why")
        if (!stopped) onFailed()
    }

    private fun watch(device: CameraDevice, preview: Surface, analysis: Surface) {
        val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
            addTarget(preview)
            addTarget(analysis)
            set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
        }.build()
        @Suppress("DEPRECATION") // 新しい書き方と動きは同じ
        device.createCaptureSession(listOf(preview, analysis), object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                if (stopped) return
                try {
                    session.setRepeatingRequest(request, null, background)
                } catch (_: CameraAccessException) {
                    fail("カメラを始められない")
                } catch (_: IllegalStateException) {
                    // 始める直前に閉じられた
                }
            }

            override fun onConfigureFailed(session: CameraCaptureSession) = fail("カメラの準備に失敗")
        }, main)
    }

    private fun look(image: Image) {
        if (found) return
        val plane = image.planes[0] // 明るさだけの面
        val bytes = ByteArray(plane.buffer.remaining()).also { plane.buffer.get(it) }
        // 行の幅（rowStride）は、絵の幅より広いことがある。最後の行は途中で終わることがあるので足す
        val full = if (bytes.size >= plane.rowStride * image.height) bytes else bytes.copyOf(plane.rowStride * image.height)
        val source = PlanarYUVLuminanceSource(full, plane.rowStride, image.height, 0, 0, image.width, image.height, false)
        // 白黒の分け方は、得意な写り方が違う2種類を交互に使う
        val black = if (frames++ % 2 == 0) HybridBinarizer(source) else GlobalHistogramBinarizer(source)
        val text = try {
            QRCodeReader().decode(BinaryBitmap(black), mapOf(DecodeHintType.TRY_HARDER to true)).text
        } catch (_: ReaderException) {
            return
        }
        if (!text.startsWith(PREFIX)) return // 関係のない QR
        found = true
        main.post { if (!stopped) onFound(text) }
    }

    fun stop() {
        stopped = true
        camera?.close()
        camera = null
        background.post { reader?.close(); worker.quitSafely() }
    }

    private companion object {
        const val PREFIX = "missho://pair?"
    }
}
