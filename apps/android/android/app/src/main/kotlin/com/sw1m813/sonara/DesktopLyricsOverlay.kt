package com.sw1m813.sonara

import android.annotation.SuppressLint
import android.content.ComponentCallbacks
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.DisplayMetrics
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Floating system overlay window that renders synchronized lyrics above other apps.
 * Stores portrait and landscape (x, y, z) axes independently and switches automatically
 * when the display orientation changes.
 */
object DesktopLyricsOverlay {
    data class AxisConfig(
        var x: Double, // -1.0..1.0 where 0.0 is horizontally centered
        var y: Double, // 0.0..1.0 along available vertical travel
        var z: Double, // 0.30..1.0 fraction of current screen width
    )

    var channel: MethodChannel? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var windowManager: WindowManager? = null
    private var rootView: FrameLayout? = null
    private var contentLayout: LinearLayout? = null
    private var primaryView: TextView? = null
    private var translationView: TextView? = null
    private var layoutParams: WindowManager.LayoutParams? = null
    private var configCallbacks: ComponentCallbacks? = null

    private var visible = false
    private var locked = false
    private var transitionAnimation = true
    private var showTranslation = true
    private var fontSizeSp = 20f
    private var textColorArgb = 0xFF4ADE80.toInt()
    private var alignMode = "center"
    private var primaryText = ""
    private var translationText = ""
    private var emptyLabel = ""
    private var lastReportedLandscape: Boolean? = null

    private val portraitAxis = AxisConfig(x = 0.0, y = 0.12, z = 0.88)
    private val landscapeAxis = AxisConfig(x = 0.0, y = 0.08, z = 0.60)

    fun hasPermission(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)

    fun isLandscape(context: Context): Boolean {
        val (w, h) = screenBounds(context)
        if (w > 0 && h > 0 && w != h) return w > h
        return context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
    }

    fun setVisible(context: Context, show: Boolean): Boolean {
        val ctx = context.applicationContext
        appContext = ctx
        if (!show) {
            visible = false
            detachView()
            return true
        }
        if (!hasPermission(ctx)) {
            visible = false
            detachView()
            return false
        }
        visible = true
        ensureAttached(ctx)
        applyStyle()
        applyLyricText(animate = false)
        applyLayout()
        return true
    }

    fun updateStyle(context: Context, args: Map<*, *>) {
        val ctx = context.applicationContext
        appContext = ctx
        (args["locked"] as? Boolean)?.let { locked = it }
        (args["transitionAnimation"] as? Boolean)?.let { transitionAnimation = it }
        (args["showTranslation"] as? Boolean)?.let { showTranslation = it }
        (args["fontSize"] as? Number)?.let {
            fontSizeSp = it.toFloat().coerceIn(12f, 42f)
        }
        (args["textColor"] as? Number)?.let { textColorArgb = it.toInt() }
        (args["align"] as? String)?.let { alignMode = it }
        (args["portrait"] as? Map<*, *>)?.let { parseAxis(it, portraitAxis) }
        (args["landscape"] as? Map<*, *>)?.let { parseAxis(it, landscapeAxis) }

        if (visible && rootView != null) {
            applyStyle()
            applyLyricText(animate = false)
            applyLayout()
        }
    }

    fun updateLyric(context: Context, args: Map<*, *>) {
        val ctx = context.applicationContext
        appContext = ctx
        val nextPrimary = (args["primary"] as? String)?.trim() ?: ""
        val nextTranslation = (args["translation"] as? String)?.trim() ?: ""
        val nextEmpty = (args["emptyLabel"] as? String)?.trim() ?: emptyLabel
        val changed = nextPrimary != primaryText ||
            nextTranslation != translationText ||
            nextEmpty != emptyLabel
        primaryText = nextPrimary
        translationText = nextTranslation
        emptyLabel = nextEmpty
        if (visible && rootView != null && changed) {
            applyLyricText(animate = transitionAnimation)
            mainHandler.post { applyLayout() }
        }
    }

    private fun parseAxis(raw: Map<*, *>, target: AxisConfig) {
        (raw["x"] as? Number)?.let { target.x = it.toDouble().coerceIn(-1.0, 1.0) }
        (raw["y"] as? Number)?.let { target.y = it.toDouble().coerceIn(0.0, 1.0) }
        (raw["z"] as? Number)?.let { target.z = it.toDouble().coerceIn(0.30, 1.0) }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun ensureAttached(ctx: Context) {
        if (rootView != null) return
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = wm

        val primary = TextView(ctx).apply {
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            setShadowLayer(4.5f, 0f, 1.5f, Color.argb(215, 0, 0, 0))
        }
        val translation = TextView(ctx).apply {
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            setShadowLayer(3.5f, 0f, 1f, Color.argb(200, 0, 0, 0))
            visibility = View.GONE
        }
        val container = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            val padH = dp(ctx, 12)
            val padV = dp(ctx, 6)
            setPadding(padH, padV, padH, padV)
            addView(
                primary,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
            addView(
                translation,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(ctx, 2)
                },
            )
        }
        val root = FrameLayout(ctx).apply {
            addView(
                container,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
        }

        val touchSlop = ViewConfiguration.get(ctx).scaledTouchSlop
        var downRawX = 0f
        var downRawY = 0f
        var startParamX = 0
        var startParamY = 0
        var dragging = false

        root.setOnTouchListener { _, event ->
            if (locked) return@setOnTouchListener false
            val params = layoutParams ?: return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startParamX = params.x
                    startParamY = params.y
                    dragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        dragging = true
                    }
                    if (dragging) {
                        val (screenW, screenH) = screenBounds(ctx)
                        val w = params.width.coerceAtLeast(root.width)
                        val h = root.height.coerceAtLeast(dp(ctx, 36))
                        params.x = (startParamX + dx.roundToInt())
                            .coerceIn(0, max(0, screenW - w))
                        params.y = (startParamY + dy.roundToInt())
                            .coerceIn(0, max(0, screenH - h))
                        safeUpdateLayout()
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (dragging) {
                        dragging = false
                        commitDraggedPosition(ctx, params, root)
                    }
                    true
                }
                else -> false
            }
        }

        val overlayType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val (screenW, _) = screenBounds(ctx)
        val landscape = isLandscape(ctx)
        val axis = if (landscape) landscapeAxis else portraitAxis
        val initialW = (screenW * axis.z.coerceIn(0.30, 1.0))
            .roundToInt()
            .coerceAtLeast(dp(ctx, 120))

        val params = WindowManager.LayoutParams(
            initialW,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayType,
            buildFlags(locked),
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }

        rootView = root
        contentLayout = container
        primaryView = primary
        translationView = translation
        layoutParams = params

        try {
            wm.addView(root, params)
            registerOrientationCallbacks(ctx)
            lastReportedLandscape = landscape
        } catch (_: Exception) {
            rootView = null
            contentLayout = null
            primaryView = null
            translationView = null
            layoutParams = null
            visible = false
        }
    }

    private fun detachView() {
        val ctx = appContext
        configCallbacks?.let { cb ->
            try {
                ctx?.unregisterComponentCallbacks(cb)
            } catch (_: Exception) {}
        }
        configCallbacks = null
        val root = rootView
        val wm = windowManager
        if (root != null && wm != null) {
            try {
                wm.removeViewImmediate(root)
            } catch (_: Exception) {
                try {
                    wm.removeView(root)
                } catch (_: Exception) {}
            }
        }
        rootView = null
        contentLayout = null
        primaryView = null
        translationView = null
        layoutParams = null
    }

    private fun registerOrientationCallbacks(ctx: Context) {
        if (configCallbacks != null) return
        val cb = object : ComponentCallbacks {
            override fun onConfigurationChanged(newConfig: Configuration) {
                if (!visible || rootView == null) return
                // Wait one frame for WindowMetrics to settle after rotation.
                mainHandler.post {
                    if (!visible || rootView == null) return@post
                    val landscape = isLandscape(ctx)
                    applyLayout()
                    if (lastReportedLandscape != landscape) {
                        lastReportedLandscape = landscape
                        channel?.invokeMethod(
                            "onOrientationChanged",
                            mapOf("isLandscape" to landscape),
                        )
                    }
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onLowMemory() {}
        }
        configCallbacks = cb
        ctx.registerComponentCallbacks(cb)
    }

    private fun buildFlags(isLocked: Boolean): Int {
        var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        if (isLocked) {
            flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        }
        return flags
    }

    private fun applyStyle() {
        val ctx = appContext ?: return
        val primary = primaryView ?: return
        val translation = translationView ?: return
        val root = rootView ?: return
        val container = contentLayout ?: return

        primary.setTextSize(TypedValue.COMPLEX_UNIT_SP, fontSizeSp)
        primary.setTextColor(textColorArgb)

        val subSp = (fontSizeSp * 0.72f).coerceAtLeast(11f)
        translation.setTextSize(TypedValue.COMPLEX_UNIT_SP, subSp)
        translation.setTextColor(scaleAlpha(textColorArgb, 0.86f))

        val gravity = when (alignMode) {
            "left" -> Gravity.START
            "right" -> Gravity.END
            else -> Gravity.CENTER_HORIZONTAL
        }
        primary.gravity = gravity
        translation.gravity = gravity
        container.gravity = gravity

        if (locked) {
            root.background = null
        } else {
            // Subtle frame while unlocked so the user can see Z-width and drag smoothly.
            root.background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(ctx, 12).toFloat()
                setColor(Color.argb(48, 0, 0, 0))
                setStroke(dp(ctx, 1), Color.argb(72, 255, 255, 255))
            }
        }
    }

    private fun applyLyricText(animate: Boolean) {
        val ctx = appContext ?: return
        val primary = primaryView ?: return
        val translation = translationView ?: return
        val container = contentLayout ?: return

        val shownPrimary = primaryText.ifEmpty { emptyLabel }
        val shownTrans = if (showTranslation && primaryText.isNotEmpty()) translationText else ""

        primary.text = shownPrimary
        if (shownTrans.isNotEmpty()) {
            translation.text = shownTrans
            translation.visibility = View.VISIBLE
        } else {
            translation.text = ""
            translation.visibility = View.GONE
        }

        container.animate().cancel()
        if (animate && transitionAnimation) {
            container.alpha = 0f
            container.translationY = dp(ctx, 8).toFloat()
            container.animate()
                .alpha(1f)
                .translationY(0f)
                .setDuration(220L)
                .setInterpolator(DecelerateInterpolator())
                .start()
        } else {
            container.alpha = 1f
            container.translationY = 0f
        }
    }

    private fun applyLayout() {
        val ctx = appContext ?: return
        val root = rootView ?: return
        val params = layoutParams ?: return
        val (screenW, screenH) = screenBounds(ctx)
        if (screenW <= 0 || screenH <= 0) return

        val landscape = isLandscape(ctx)
        val axis = if (landscape) landscapeAxis else portraitAxis
        val overlayW = (screenW * axis.z.coerceIn(0.30, 1.0))
            .roundToInt()
            .coerceIn(dp(ctx, 120), screenW)

        root.measure(
            View.MeasureSpec.makeMeasureSpec(overlayW, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val overlayH = max(root.measuredHeight, dp(ctx, 36))

        val centerLeft = (screenW - overlayW) / 2.0
        val maxShift = max(0.0, centerLeft)
        val pixelX = (centerLeft + axis.x.coerceIn(-1.0, 1.0) * maxShift)
            .roundToInt()
            .coerceIn(0, max(0, screenW - overlayW))

        val maxY = max(0, screenH - overlayH)
        val pixelY = (axis.y.coerceIn(0.0, 1.0) * maxY)
            .roundToInt()
            .coerceIn(0, maxY)

        params.width = overlayW
        params.x = pixelX
        params.y = pixelY
        params.flags = buildFlags(locked)
        safeUpdateLayout()
    }

    private fun commitDraggedPosition(
        ctx: Context,
        params: WindowManager.LayoutParams,
        root: FrameLayout,
    ) {
        val (screenW, screenH) = screenBounds(ctx)
        val landscape = isLandscape(ctx)
        val axis = if (landscape) landscapeAxis else portraitAxis
        val overlayW = params.width.coerceAtLeast(root.width)
        val overlayH = max(root.height, dp(ctx, 36))

        val centerLeft = (screenW - overlayW) / 2.0
        val maxShift = max(0.0, centerLeft)
        val newX = if (maxShift > 0.5) {
            ((params.x - centerLeft) / maxShift).coerceIn(-1.0, 1.0)
        } else {
            0.0
        }
        val maxY = max(0, screenH - overlayH)
        val newY = if (maxY > 0) {
            (params.y.toDouble() / maxY).coerceIn(0.0, 1.0)
        } else {
            0.0
        }

        axis.x = newX
        axis.y = newY
        channel?.invokeMethod(
            "onPositionChanged",
            mapOf(
                "isLandscape" to landscape,
                "x" to newX,
                "y" to newY,
            ),
        )
    }

    private fun safeUpdateLayout() {
        val wm = windowManager ?: return
        val root = rootView ?: return
        val params = layoutParams ?: return
        try {
            wm.updateViewLayout(root, params)
        } catch (_: Exception) {}
    }

    private fun screenBounds(ctx: Context): Pair<Int, Int> {
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = wm.currentWindowMetrics.bounds
            bounds.width() to bounds.height()
        } else {
            val dm = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(dm)
            dm.widthPixels to dm.heightPixels
        }
    }

    private fun scaleAlpha(argb: Int, factor: Float): Int {
        val a = (Color.alpha(argb) * factor).roundToInt().coerceIn(0, 255)
        return Color.argb(a, Color.red(argb), Color.green(argb), Color.blue(argb))
    }

    private fun dp(ctx: Context, value: Int): Int =
        (value * ctx.resources.displayMetrics.density).roundToInt()
}
