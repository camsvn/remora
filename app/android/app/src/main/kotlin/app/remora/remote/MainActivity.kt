package app.remora.remote

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var volumeKeys: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        volumeKeys = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tvremote/volume_keys")
    }

    /**
     * While the remote is in the foreground, the phone's volume buttons control
     * the TV: consume them (so the phone's volume doesn't change) and forward
     * them to Dart. The system handles volume before the Flutter view sees it,
     * so this has to happen here.
     */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val key = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> "KEY_VOLUP"
            KeyEvent.KEYCODE_VOLUME_DOWN -> "KEY_VOLDOWN"
            else -> null
        }
        val channel = volumeKeys
        if (key == null || channel == null) return super.dispatchKeyEvent(event)
        if (event.action == KeyEvent.ACTION_DOWN) {
            channel.invokeMethod("key", mapOf("key" to key, "repeat" to (event.repeatCount > 0)))
        }
        return true
    }
}
