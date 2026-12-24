package app.paddlefish

import android.content.ActivityNotFoundException
import android.util.Log

/**
 * Keeps [cause] in the device's own log, as the reader only gets to see [what] it means. What a device lacks or an owner
 * forbids is a warning. Anything else is our own mistake, and fails `tool/smoke/android.py`.
 */
fun note(what: String, cause: Throwable) {
    val isOurs = when (cause) {
        is ActivityNotFoundException, is SecurityException -> false
        else -> cause is RuntimeException || cause is Error
    }
    Log.println(if (isOurs) Log.ERROR else Log.WARN, "Paddlefish", "$what\n${Log.getStackTraceString(cause)}")
}
