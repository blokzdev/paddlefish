package app.paddlefish

import android.app.Activity
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

/** Hands a finished PDF to Android's print screen, which takes care of printers, pages and paper. */
class PdfPrintAdapter private constructor(private val file: File, private val name: String) : PrintDocumentAdapter() {
    override fun onLayout(
        old: PrintAttributes?, new: PrintAttributes?, cancel: CancellationSignal?, callback: LayoutResultCallback, extras: Bundle?,
    ) {
        if (cancel?.isCanceled == true) return callback.onLayoutCancelled()
        val info = PrintDocumentInfo.Builder(name).setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).build()
        callback.onLayoutFinished(info, new != old)
    }

    override fun onWrite(
        pages: Array<out PageRange>?, destination: ParcelFileDescriptor, cancel: CancellationSignal?, callback: WriteResultCallback,
    ) {
        // Android asks on the thread that draws, and a long document would hold that up.
        thread {
            try {
                file.inputStream().use { from ->
                    ParcelFileDescriptor.AutoCloseOutputStream(destination).use { from.copyTo(it) }
                }
                callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            } catch (e: IOException) {
                if (cancel?.isCanceled == true) return@thread callback.onWriteCancelled()
                "This document could not be sent to the printer.".let { note(it, e); callback.onWriteFailed(it) }
            }
        }
    }

    override fun onFinish() {
        file.delete()
    }

    companion object {
        fun print(activity: Activity, path: String, name: String) {
            val manager = activity.getSystemService(PrintManager::class.java)
            manager.print(name, PdfPrintAdapter(File(path), name), PrintAttributes.Builder().build())
        }
    }
}
