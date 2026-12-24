package app.paddlefish

import android.view.InputDevice
import android.view.MotionEvent

/**
 * This touch as one of a finger if it doesn't say what it was, or else null.
 *
 * That is how Android passes on the touches of Voice Access, Switch Access and the like. Holding a word, or dragging what
 * was picked, is only for hands.
 */
fun MotionEvent.byFinger(): MotionEvent? {
    val all = 0 until pointerCount
    if (!isFromSource(InputDevice.SOURCE_TOUCHSCREEN) || all.none { getToolType(it) == MotionEvent.TOOL_TYPE_UNKNOWN }) {
        return null
    }
    val fingers = Array(pointerCount) { i ->
        MotionEvent.PointerProperties().also {
            getPointerProperties(i, it)
            it.toolType = MotionEvent.TOOL_TYPE_FINGER
        }
    }
    val places = Array(pointerCount) { i -> MotionEvent.PointerCoords().also { getPointerCoords(i, it) } }
    return MotionEvent.obtain(
        downTime, eventTime, action, pointerCount, fingers, places, metaState, buttonState, xPrecision, yPrecision, deviceId,
        edgeFlags, source, flags,
    )
}
