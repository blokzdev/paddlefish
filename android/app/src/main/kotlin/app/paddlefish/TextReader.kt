package app.paddlefish

import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Reads the words in a picture and answers the `app.paddlefish/reader` channel. The reader is part of the app. */
class TextReader(messenger: BinaryMessenger) {
    private val reader = lazy { TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS) }

    init {
        MethodChannel(messenger, "app.paddlefish/reader").setMethodCallHandler { call, result ->
            if (call.method == "read") {
                read(call.argument("pixels")!!, call.argument("width")!!, call.argument("height")!!, result)
            } else {
                result.notImplemented()
            }
        }
    }

    /** [pixels] are shades of gray, one byte each. */
    private fun read(pixels: ByteArray, width: Int, height: Int, result: MethodChannel.Result) {
        val picture = try {
            // The camera format the reader knows is a gray picture followed by its colors. 128 means no color.
            val frame = pixels.copyOf(width * height * 3 / 2).also { it.fill(-128, width * height) }
            InputImage.fromByteArray(frame, width, height, 0, InputImage.IMAGE_FORMAT_NV21)
        } catch (e: OutOfMemoryError) {
            result.error("reader", "There is not enough memory to read this page.", null)
            return
        }
        val reading = try {
            reader.value.process(picture)
        } catch (e: RuntimeException) {
            fail(result, e)
            return
        }
        reading
            .addOnSuccessListener { seen ->
                val words = ArrayList<String>()
                val lines = ArrayList<Int>()
                val corners = ArrayList<Double>()
                for ((number, line) in seen.textBlocks.flatMap { it.lines }.withIndex()) {
                    for (word in line.elements) {
                        val points = word.cornerPoints ?: continue
                        words += word.text
                        lines += number
                        points.forEach { corners += it.x.toDouble(); corners += it.y.toDouble() }
                    }
                }
                result.success(
                    mapOf("words" to words, "lines" to lines.toIntArray(), "corners" to corners.toDoubleArray()),
                )
            }
            .addOnFailureListener { fail(result, it) }
    }

    private fun fail(result: MethodChannel.Result, cause: Exception) {
        Log.e("Paddlefish", "The text reader failed", cause)
        result.error("reader", "The text on this page could not be read.", null)
    }

    fun close() {
        if (reader.isInitialized()) reader.value.close()
    }
}
