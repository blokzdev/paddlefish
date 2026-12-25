package app.paddlefish

import android.content.ClipData
import android.content.Intent
import android.content.IntentSender
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.view.MotionEvent
import android.view.WindowManager
import androidx.core.content.FileProvider
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors

/** Hosts the app and answers the `app.paddlefish/files` channel. The file work itself is in [DocumentStore]. */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private var reader: TextReader? = null
    private val store by lazy { DocumentStore(applicationContext) }
    private val worker = Executors.newSingleThreadExecutor()

    /** The picker we are waiting on. Only one can be open at a time. */
    private var pending: Pending? = null

    /** Whether the app has asked what it was started for. It can't hear of anything before that. */
    private var hasAsked = false

    /** What came of a picker after its asker was gone. Only [worker] touches it. */
    private var late = emptyList<Map<String, Any?>>()

    private class Pending(
        /** Null once Android closed the app behind the picker, to make room. What was picked still arrives, in a new start. */
        val result: MethodChannel.Result?,
        val path: String? = null,
        /** What goes into a folder. */
        val names: List<String> = emptyList(),
        val paths: List<String> = emptyList(),
        val mime: String = "",
    ) {
        constructor(kept: Bundle) : this(
            null,
            kept.getString("path"),
            kept.getStringArrayList("names").orEmpty(),
            kept.getStringArrayList("paths").orEmpty(),
            kept.getString("mime").orEmpty(),
        )

        fun keep() = Bundle().apply {
            putString("path", path)
            putStringArrayList("names", ArrayList(names))
            putStringArrayList("paths", ArrayList(paths))
            putString("mime", mime)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pending = savedInstanceState?.getBundle(WAITING)?.let(::Pending)
        worker.execute(store::tidy)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        pending?.let { outState.putBundle(WAITING, it.keep()) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.paddlefish/files")
        channel.setMethodCallHandler(::handle)
        reader = TextReader(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val touch = event.byFinger() ?: return super.dispatchTouchEvent(event)
        return super.dispatchTouchEvent(touch).also { touch.recycle() }
    }

    override fun onDestroy() {
        worker.shutdown()
        reader?.close()
        super.onDestroy()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "launchedWith" -> {
                hasAsked = true
                val uris = if (intent.getBooleanExtra(HANDLED, false)) emptyList() else documentsIn(intent)
                intent.putExtra(HANDLED, true)
                val writable = intent.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0
                background(result) { late.also { late = emptyList() } + uris.map { store.receive(it, writable) } }
            }
            "pick" -> {
                val mime = call.argument<String>("mime")!!
                val kinds = mime.split('|').toTypedArray()
                val open = Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(kinds.singleOrNull() ?: "*/*")
                    .putExtra(Intent.EXTRA_MIME_TYPES, kinds)
                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, call.argument<Boolean>("many") == true)
                launch(open, REQUEST_OPEN, Pending(result, mime = mime))
            }
            "saveAs" -> {
                val mime = call.argument<String>("mime")!!
                val create = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(mime)
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                launch(create, REQUEST_CREATE, Pending(result, call.argument<String>("path"), mime = mime))
            }
            "saveAll" -> {
                val next = Pending(
                    result,
                    names = call.argument<List<String>>("names")!!,
                    paths = call.argument<List<String>>("paths")!!,
                    mime = call.argument<String>("mime")!!,
                )
                launch(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQUEST_FOLDER, next)
            }
            "scan" -> scan(Pending(result, call.arguments as String))
            "photo" -> takePhoto(Pending(result, call.arguments as String))
            "fetch" -> background(result) {
                store.copyIn(call.argument<String>("uri")!!, call.argument<String>("path")!!)
                null
            }
            "store" -> background(result) {
                store.copyOut(call.argument<String>("path")!!, call.argument<String>("uri")!!)
                null
            }
            "rename" -> background(result) {
                listOf(store.rename(call.argument<String>("uri")!!, call.argument<String>("name")!!))
            }
            "print" -> try {
                PdfPrintAdapter.print(this, call.argument<String>("path")!!, call.argument<String>("name")!!)
                result.success(null)
            } catch (e: RuntimeException) {
                "Printing is not available on this device.".let { note(it, e); result.error("print", it, null) }
            }
            "keepAwake" -> {
                if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Only one can wait at a time. An earlier one counts as called off. */
    private fun waitFor(next: Pending) {
        val earlier = pending
        pending = next
        earlier?.result?.success(emptyList<Any>())
    }

    /** Says why [one] could not be opened, unless it was called off by then. A result takes only one answer. */
    private fun fail(one: Pending, code: String, message: String, cause: Exception) {
        note(message, cause)
        if (pending !== one) return
        pending = null
        one.result?.error(code, message, null)
    }

    /** Opens the camera scanner of Google Play services, which runs on the device. Pages end up in the folder `next.path`. */
    private fun scan(next: Pending) {
        waitFor(next)
        try {
            val options = GmsDocumentScannerOptions.Builder()
                .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
                .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_JPEG)
                .setGalleryImportAllowed(true)
                .build()
            GmsDocumentScanning.getClient(options).getStartScanIntent(this)
                .addOnSuccessListener { if (pending === next) open(it, next) }
                .addOnFailureListener { fail(next, "scan", NO_SCANNER, it) }
        } catch (e: RuntimeException) {
            fail(next, "scan", NO_SCANNER, e)
        }
    }

    private fun open(scanner: IntentSender, next: Pending) {
        try {
            @Suppress("DEPRECATION")
            startIntentSenderForResult(scanner, REQUEST_SCAN, null, 0, 0, 0)
        } catch (e: IntentSender.SendIntentException) {
            fail(next, "scan", NO_SCANNER, e)
        }
    }

    /** Lets the camera app take one photo, straight into the file `next.path`. That needs no permission. */
    private fun takePhoto(next: Pending) {
        waitFor(next)
        try {
            val place = FileProvider.getUriForFile(this, "$packageName.photos", File(next.path!!))
            val take = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                .putExtra(MediaStore.EXTRA_OUTPUT, place)
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            // Android hands the right to write there on with this.
            take.clipData = ClipData.newRawUri(null, place)
            @Suppress("DEPRECATION")
            startActivityForResult(take, REQUEST_PHOTO)
        } catch (e: RuntimeException) {
            fail(next, "camera", "This device has no camera app. Choose existing pictures instead.", e)
        }
    }

    private fun launch(intent: Intent, code: Int, next: Pending) {
        waitFor(next)
        // Up to Android 10 the picker leaves out the device's own storage unless it is told not to. It has gone by two names.
        for (name in listOf("android.content.extra.SHOW_ADVANCED", "android.provider.extra.SHOW_ADVANCED")) {
            intent.putExtra(name, true)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, code)
        } catch (e: RuntimeException) {
            // No app for it, or one that may not be used.
            fail(next, "no_picker", "This device has no file picker.", e)
        }
    }

    @Deprecated("FlutterActivity is not a ComponentActivity, so the newer API is not available.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode !in setOf(REQUEST_OPEN, REQUEST_CREATE, REQUEST_SCAN, REQUEST_FOLDER, REQUEST_PHOTO)) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val waiting = pending ?: return
        pending = null
        if (requestCode == REQUEST_PHOTO) {
            // Some cameras say nothing about whether there is a photo. An empty file is none.
            finish(waiting) {
                val photo = File(waiting.path!!)
                if (resultCode == RESULT_OK && photo.length() > 0) listOf(photo.path) else emptyList<Any>().also { photo.delete() }
            }
            return
        }
        if (resultCode != RESULT_OK || data == null) {
            waiting.result?.success(emptyList<Any>())
            return
        }
        when (requestCode) {
            REQUEST_SCAN -> {
                val pages = GmsDocumentScanningResult.fromActivityResultIntent(data)?.pages.orEmpty().map { it.imageUri }
                // Without an asker, they lie where the app looks for pages that no PDF was made of yet.
                finish(waiting) { keepScans(pages, waiting.path!!) }
            }
            REQUEST_FOLDER -> finish(waiting) {
                listOfNotNull(data.data?.let { store.fill(it, waiting.names.zip(waiting.paths), waiting.mime) })
            }
            else -> {
                val clip = data.clipData
                val uris = if (clip != null) List(clip.itemCount) { clip.getItemAt(it).uri } else listOfNotNull(data.data)
                finish(waiting) {
                    val found = uris.map { uri ->
                        store.keepAccess(uri)
                        waiting.path?.let { store.fillNew(it, uri) }
                        store.describe(uri, writable = true)
                    }
                    // Someone who was opening a PDF, or saving one under another name, goes on with that.
                    if (waiting.result == null && waiting.mime == "application/pdf") late = found
                    found
                }
            }
        }
    }

    /** Moves scanned [pages] into [folder], named so that they sort in their order. */
    private fun keepScans(pages: List<Uri>, folder: String): List<String> {
        val time = System.currentTimeMillis()
        return pages.mapIndexed { i, page ->
            File(folder, "%d-%04d.jpg".format(Locale.ROOT, time, i)).also { store.takeScan(page, it) }.path
        }
    }

    /** Does what a picker was opened for, whether or not anyone is still waiting to hear of it. */
    private fun finish(waiting: Pending, work: () -> List<Any>) {
        if (waiting.result != null) background(waiting.result, work)
        else worker.execute { runCatching(work).onFailure(::explain) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Android may have closed the app in the background, and only starts it again for this. It asks when it is ready.
        if (!hasAsked) return
        val uris = documentsIn(intent)
        intent.putExtra(HANDLED, true)
        if (uris.isEmpty()) return
        val writable = intent.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0
        worker.execute {
            val outcome = runCatching { uris.map { store.receive(it, writable) } }
            runOnUiThread {
                outcome.fold(
                    onSuccess = { channel.invokeMethod("incoming", it) },
                    onFailure = { channel.invokeMethod("refused", explain(it)) },
                )
            }
        }
    }

    private fun documentsIn(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_VIEW -> listOfNotNull(intent.data)
        Intent.ACTION_SEND -> listOfNotNull(streams(intent).firstOrNull())
        Intent.ACTION_SEND_MULTIPLE -> streams(intent)
        else -> emptyList()
    }.filter { it.scheme == "content" || it.scheme == "file" }

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> {
        val typed = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
        if (intent.action == Intent.ACTION_SEND) {
            val one: Uri? = if (typed) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else intent.getParcelableExtra(Intent.EXTRA_STREAM)
            return listOfNotNull(one)
        }
        val many: List<Uri>? = if (typed) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
        return many.orEmpty()
    }

    /** Runs file work off the main thread and reports back on it. */
    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            val outcome = runCatching(work)
            runOnUiThread {
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("file", explain(it), null) },
                )
            }
        }
    }

    private fun explain(cause: Throwable) = store.explain(cause).also { note(it, cause) }

    private companion object {
        const val REQUEST_OPEN = 4101
        const val REQUEST_CREATE = 4102
        const val REQUEST_SCAN = 4103
        const val REQUEST_FOLDER = 4104
        const val REQUEST_PHOTO = 4105

        /** The app then does it with photos. */
        const val NO_SCANNER = "Google's scanner isn't ready on this device."
        const val HANDLED = "app.paddlefish.handled"
        const val WAITING = "app.paddlefish.waiting"
    }
}
