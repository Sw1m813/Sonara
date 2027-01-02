// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import android.graphics.Bitmap
import android.os.Build
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Explore
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import com.sw1m813.sonara.tv.player.TVTab
import kotlin.math.roundToInt

/**
 * Airy ambient backdrop driven by desktop `CoverPalette.fromPixels` (`L = 0.30`).
 * Renders pre-blurred cover art directly underneath a gentle veil so colors breathe cleanly.
 */
@Composable
fun BlurBackground(artwork: Bitmap?) {
    val liquidGlass = LocalLiquidGlass.current
    val glassBackdrop = LocalGlassBackdrop.current
    val deepTarget = remember(artwork) { extractDeepCoverTone(artwork) }
    val deepColor by animateColorAsState(
        targetValue = deepTarget,
        animationSpec = tween(durationMillis = 800),
        label = "deepCoverTone",
    )

    Box(modifier = Modifier.fillMaxSize().background(deepColor)) {
        if (glassBackdrop != null && artwork != null) {
            val img = remember(glassBackdrop.bitmap) { glassBackdrop.bitmap.asImageBitmap() }
            Image(
                bitmap = img,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else if (artwork != null) {
            val imageAlpha = if (liquidGlass) 0.50f else 0.44f
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val imageBitmap = remember(artwork) { artwork.asImageBitmap() }
                Image(
                    bitmap = imageBitmap,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxSize()
                        .scale(1.16f)
                        .alpha(imageAlpha)
                        .blur(44.dp),
                )
            } else {
                val soft = remember(artwork) {
                    val w = 64
                    val h = ((artwork.height.toFloat() / artwork.width.coerceAtLeast(1)) * w).toInt().coerceIn(32, 64)
                    Bitmap.createScaledBitmap(artwork, w, h, true).asImageBitmap()
                }
                Image(
                    bitmap = soft,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxSize()
                        .scale(1.18f)
                        .alpha(imageAlpha),
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(if (liquidGlass) SonaraColors.BackdropVeilGlass else SonaraColors.BackdropVeilFlat),
            )
        }
    }
}

/**
 * Dual surface style:
 * - **Flat (default)**: airy translucent slate (`0x47121722` / `0x66121722`) + crisp hairline border.
 * - **Liquid Glass (optional)**: real AGSL `RuntimeShader` port of desktop `glass.glsl` (API 33+)
 *   refract-sampling the pre-blurred backdrop with zero per-frame blur cost, falling back cleanly
 *   to cropped pre-blurred backdrop on API 24–32, topped with desktop `_TransportRim` diagonal glints.
 */
@Composable
fun Modifier.surfaceStyle(
    shape: Shape,
    isPanel: Boolean = false,
    cornerRadiusDp: Dp? = null,
): Modifier {
    val liquidGlass = LocalLiquidGlass.current
    if (!liquidGlass) {
        val fill = if (isPanel) SonaraColors.PanelFlatFill else SonaraColors.CapsuleFlatFill
        val stroke = if (isPanel) SonaraColors.PanelFlatBorder else SonaraColors.CapsuleFlatBorder
        return this
            .clip(shape)
            .background(fill)
            .border(1.dp, stroke, shape)
    }

    val backdrop = LocalGlassBackdrop.current
    val density = LocalDensity.current.density
    var paneBounds by remember { mutableStateOf<Rect?>(null) }
    val runtimeShader = remember {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            LiquidGlassAgsl.createShader()
        } else {
            null
        }
    }
    val fallbackFill = if (isPanel) SonaraColors.PanelGlassFill else SonaraColors.CapsuleGlassFill
    val fallbackImage = remember(backdrop?.bitmap) { backdrop?.bitmap?.asImageBitmap() }

    return this
        .onGloballyPositioned { coords ->
            paneBounds = coords.boundsInRoot()
        }
        .clip(shape)
        .drawBehind {
            val bounds = paneBounds
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                runtimeShader != null &&
                backdrop != null &&
                bounds != null &&
                backdrop.rootWidth > 0f &&
                backdrop.rootHeight > 0f
            ) {
                val rPx = (cornerRadiusDp?.toPx() ?: (size.minDimension / 2f)).coerceAtMost(size.minDimension / 2f)
                LiquidGlassAgsl.updateUniforms(
                    shader = runtimeShader,
                    backdrop = backdrop,
                    paneWidth = size.width,
                    paneHeight = size.height,
                    offsetX = bounds.left,
                    offsetY = bounds.top,
                    density = density,
                    cornerRadiusPx = rPx,
                    isPanel = isPanel,
                )
                drawRect(brush = ShaderBrush(runtimeShader))
            } else if (fallbackImage != null && backdrop != null && bounds != null && backdrop.rootWidth > 0f && backdrop.rootHeight > 0f) {
                val texW = backdrop.bitmap.width.toFloat()
                val texH = backdrop.bitmap.height.toFloat()
                val srcX = ((bounds.left / backdrop.rootWidth) * texW).toInt().coerceIn(0, backdrop.bitmap.width - 1)
                val srcY = ((bounds.top / backdrop.rootHeight) * texH).toInt().coerceIn(0, backdrop.bitmap.height - 1)
                val srcW = ((bounds.width / backdrop.rootWidth) * texW).toInt().coerceIn(1, backdrop.bitmap.width - srcX)
                val srcH = ((bounds.height / backdrop.rootHeight) * texH).toInt().coerceIn(1, backdrop.bitmap.height - srcY)
                drawImage(
                    image = fallbackImage,
                    srcOffset = IntOffset(srcX, srcY),
                    srcSize = IntSize(srcW, srcH),
                    dstSize = IntSize(size.width.toInt().coerceAtLeast(1), size.height.toInt().coerceAtLeast(1)),
                )
                drawRect(color = fallbackFill)
            } else {
                drawRect(color = fallbackFill)
            }
        }
        .drawWithContent {
            drawContent()
            if (size.minDimension < 6f) return@drawWithContent
            val rPx = (cornerRadiusDp?.toPx() ?: (size.minDimension / 2f)).coerceAtMost(size.minDimension / 2f)

            // Subtle desktop _TransportRim diagonal bevel + specular glints
            val bevelInset = 2.2.dp.toPx()
            val bevelW = (size.width - bevelInset * 2f).coerceAtLeast(1f)
            val bevelH = (size.height - bevelInset * 2f).coerceAtLeast(1f)
            val bevelR = (rPx - bevelInset).coerceAtLeast(0f)
            drawRoundRect(
                brush = Brush.linearGradient(
                    colorStops = SonaraColors.GlassOuterBevelStops,
                    start = Offset.Zero,
                    end = Offset(size.width, size.height),
                ),
                topLeft = Offset(bevelInset, bevelInset),
                size = Size(bevelW, bevelH),
                cornerRadius = CornerRadius(bevelR, bevelR),
                style = Stroke(width = 2.6.dp.toPx()),
            )

            val rimInset = 0.8.dp.toPx()
            val rimW = (size.width - rimInset * 2f).coerceAtLeast(1f)
            val rimH = (size.height - rimInset * 2f).coerceAtLeast(1f)
            val rimR = (rPx - rimInset).coerceAtLeast(0f)
            drawRoundRect(
                brush = Brush.linearGradient(
                    colorStops = SonaraColors.GlassInnerRimStops,
                    start = Offset.Zero,
                    end = Offset(size.width, size.height),
                ),
                topLeft = Offset(rimInset, rimInset),
                size = Size(rimW, rimH),
                cornerRadius = CornerRadius(rimR, rimR),
                style = Stroke(width = 1.0.dp.toPx()),
            )
        }
}

/**
 * Contiguous connected capsule container used for grouped tabs, transport
 * controls, quick utilities, and segmented switches.
 */
@Composable
fun ConnectedCapsule(
    modifier: Modifier = Modifier,
    height: Dp = 48.dp,
    contentPadding: Dp = 3.dp,
    content: @Composable RowScope.() -> Unit,
) {
    Row(
        modifier = modifier
            .height(height)
            .surfaceStyle(CircleShape, isPanel = false)
            .padding(contentPadding),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

@Composable
fun ConnectedCapsuleDivider(height: Dp = 18.dp) {
    Box(
        modifier = Modifier
            .width(1.dp)
            .height(height)
            .background(SonaraColors.Divider),
    )
}

/**
 * A single segment living seamlessly inside a [ConnectedCapsule].
 * Includes desktop `_BarButton`'s animated active dot indicator.
 */
@Composable
fun CapsuleSegmentButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    label: String? = null,
    icon: ImageVector? = null,
    contentDescription: String? = null,
    selected: Boolean = false,
    activeDot: Boolean = false,
    enabled: Boolean = true,
    horizontalPadding: Dp = 16.dp,
    iconSize: Dp = 20.dp,
    showSelectedPill: Boolean = true,
) {
    val liquidGlass = LocalLiquidGlass.current
    var focused by remember { mutableStateOf(false) }
    val bg by animateColorAsState(
        when {
            selected && showSelectedPill && liquidGlass -> SonaraColors.SelectedPillGlass
            selected && showSelectedPill -> SonaraColors.SelectedPillFlat
            focused && selected && !showSelectedPill -> Color.Transparent
            focused -> SonaraColors.FocusedSegmentFill
            else -> Color.Transparent
        },
        label = "segBg",
    )
    val borderColor by animateColorAsState(
        when {
            focused -> SonaraColors.FocusedSegmentBorder
            selected && showSelectedPill -> SonaraColors.SelectedPillBorder
            else -> Color.Transparent
        },
        label = "segBorder",
    )
    val fg by animateColorAsState(
        when {
            focused -> Color.White
            selected -> Color.White
            !enabled -> SonaraColors.TextMuted.copy(alpha = 0.50f)
            else -> Color.White.copy(alpha = 0.88f)
        },
        label = "segFg",
    )
    val dotScale by animateFloatAsState(
        targetValue = if (activeDot) 1f else 0f,
        animationSpec = spring(dampingRatio = 0.55f, stiffness = 420f),
        label = "dotScale",
    )

    Box(
        modifier = modifier
            .fillMaxHeight()
            .clip(CircleShape)
            .background(bg)
            .then(
                when {
                    focused -> Modifier.border(1.75.dp, borderColor, CircleShape)
                    selected && showSelectedPill -> Modifier.border(1.dp, borderColor, CircleShape)
                    else -> Modifier
                },
            )
            .onFocusChanged { focused = it.isFocused }
            .tvClickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = horizontalPadding),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            if (icon != null) {
                Icon(
                    imageVector = icon,
                    contentDescription = contentDescription ?: label,
                    tint = fg,
                    modifier = Modifier.size(iconSize),
                )
            }
            if (!label.isNullOrEmpty()) {
                Text(
                    text = label,
                    color = fg,
                    fontSize = 14.sp,
                    fontWeight = if (selected || focused) FontWeight.SemiBold else FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
        if (dotScale > 0.01f) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 5.dp)
                    .scale(dotScale)
                    .size(4.dp)
                    .clip(CircleShape)
                    .background(if (focused) Color.White else SonaraColors.Accent),
            )
        }
    }
}

/**
 * Top centered connected capsule housing all 4 primary sections:
 * 正在播放 | (发现) | 播放队列 | 连接 | 设置
 * Uses a single translucent sliding pill indicator keyed by [TVTab] so it glides
 * smoothly even when `发现` dynamically appears or disappears.
 */
@Composable
fun TopTabBar(
    selectedTab: TVTab,
    showDiscover: Boolean,
    onSelectTab: (TVTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    val liquidGlass = LocalLiquidGlass.current
    val density = LocalDensity.current
    val items = remember(showDiscover) {
        buildList {
            add(TVTab.PLAYER to Icons.Rounded.PlayCircle)
            if (showDiscover) add(TVTab.DISCOVER to Icons.Rounded.Explore)
            add(TVTab.QUEUE to Icons.AutoMirrored.Rounded.QueueMusic)
            add(TVTab.CONNECT to Icons.Rounded.Devices)
            add(TVTab.SETTINGS to Icons.Rounded.Settings)
        }
    }
    val tabBounds = remember { mutableStateMapOf<TVTab, Pair<Float, Float>>() }
    val indicatorX = remember { Animatable(0f) }
    val indicatorW = remember { Animatable(0f) }
    var initialized by remember { mutableStateOf(false) }

    val target = tabBounds[selectedTab]
    LaunchedEffect(selectedTab, showDiscover, target) {
        val (tx, tw) = target ?: return@LaunchedEffect
        if (!initialized || tw <= 0f) {
            indicatorX.snapTo(tx)
            indicatorW.snapTo(tw)
            initialized = true
        } else {
            val spec = spring<Float>(dampingRatio = 0.80f, stiffness = 360f)
            launch { indicatorX.animateTo(tx, spec) }
            launch { indicatorW.animateTo(tw, spec) }
        }
    }

    ConnectedCapsule(modifier = modifier, height = 42.dp, contentPadding = 3.dp) {
        Box(modifier = Modifier.fillMaxHeight()) {
            // Single shared translucent sliding indicator pill
            if (initialized && indicatorW.value > 0f) {
                Box(
                    modifier = Modifier
                        .offset { IntOffset(indicatorX.value.roundToInt(), 0) }
                        .width(with(density) { indicatorW.value.toDp() })
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(if (liquidGlass) SonaraColors.SelectedPillGlass else SonaraColors.SelectedPillFlat)
                        .border(1.dp, SonaraColors.SelectedPillBorder, CircleShape),
                )
            }

            Row(
                modifier = Modifier.fillMaxHeight(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                items.forEachIndexed { idx, (tab, icon) ->
                    if (idx > 0) {
                        val hideDivider = tab == selectedTab || items[idx - 1].first == selectedTab
                        val divAlpha by animateFloatAsState(
                            targetValue = if (hideDivider) 0f else 1f,
                            animationSpec = tween(durationMillis = 180),
                            label = "divAlpha${tab.name}",
                        )
                        Box(
                            modifier = Modifier
                                .alpha(divAlpha)
                                .width(1.dp)
                                .height(16.dp)
                                .background(SonaraColors.Divider),
                        )
                    }
                    CapsuleSegmentButton(
                        label = tab.title,
                        icon = icon,
                        selected = tab == selectedTab,
                        showSelectedPill = false,
                        horizontalPadding = 18.dp,
                        iconSize = 16.dp,
                        modifier = Modifier.onGloballyPositioned { coords ->
                            val x = coords.positionInParent().x
                            val w = coords.size.width.toFloat()
                            val prev = tabBounds[tab]
                            if (prev == null || prev.first != x || prev.second != w) {
                                tabBounds[tab] = x to w
                            }
                        },
                        onClick = { onSelectTab(tab) },
                    )
                }
            }
        }
    }
}

@Composable
fun SettingsPanel(
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier = modifier
            .surfaceStyle(RoundedCornerShape(28.dp), isPanel = true, cornerRadiusDp = 28.dp)
            .padding(horizontal = 24.dp, vertical = 20.dp),
        content = content,
    )
}

@Composable
fun PanelHeader(
    title: String,
    topPadding: Dp = 8.dp,
) {
    Text(
        text = title,
        color = SonaraColors.TextSecondary,
        fontSize = 13.sp,
        fontWeight = FontWeight.Medium,
        modifier = Modifier.padding(start = 16.dp, top = topPadding, bottom = 8.dp),
    )
}

@Composable
fun TvRow(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    leadingIcon: ImageVector? = null,
    trailingText: String? = null,
    showChevron: Boolean = false,
    selected: Boolean = false,
    destructive: Boolean = false,
    enabled: Boolean = true,
    trailingContent: (@Composable (Color) -> Unit)? = null,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val bg by animateColorAsState(
        when {
            focused && destructive -> Color(0x2EFF6B6B)
            focused -> SonaraColors.FocusedRowFill
            destructive -> Color(0x18FF6B6B)
            selected -> SonaraColors.SelectedRowFill
            else -> Color.Transparent
        },
        label = "rowBg",
    )
    val borderColor by animateColorAsState(
        when {
            focused && destructive -> SonaraColors.Destructive
            focused -> SonaraColors.FocusedSegmentBorder
            else -> Color.Transparent
        },
        label = "rowBorder",
    )
    val fg by animateColorAsState(
        when {
            focused -> Color.White
            !enabled -> SonaraColors.TextMuted
            destructive -> SonaraColors.Destructive
            else -> SonaraColors.TextPrimary
        },
        label = "rowFg",
    )
    val subColor = when {
        focused -> SonaraColors.TextPrimary.copy(alpha = 0.78f)
        !enabled -> SonaraColors.TextMuted
        else -> SonaraColors.TextSecondary
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 2.dp, vertical = 1.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(bg)
            .then(
                if (focused) Modifier.border(1.75.dp, borderColor, RoundedCornerShape(14.dp))
                else Modifier,
            )
            .onFocusChanged { focused = it.isFocused }
            .tvClickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (leadingIcon != null) {
            Icon(leadingIcon, contentDescription = null, tint = fg, modifier = Modifier.size(22.dp))
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                color = fg,
                fontSize = 16.sp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!subtitle.isNullOrEmpty()) {
                Text(
                    text = subtitle,
                    color = subColor,
                    fontSize = 12.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (trailingContent != null) {
            trailingContent(fg)
        } else {
            if (!trailingText.isNullOrEmpty()) {
                Text(
                    text = trailingText,
                    color = subColor,
                    fontSize = 14.sp,
                    maxLines = 1,
                )
            }
            if (selected) {
                Icon(Icons.Rounded.Check, contentDescription = null, tint = fg, modifier = Modifier.size(18.dp))
            }
            if (showChevron) {
                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = subColor, modifier = Modifier.size(20.dp))
            }
        }
    }
}

@Composable
fun TvToggleRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    enabled: Boolean = true,
    leadingIcon: ImageVector? = null,
) {
    TvRow(
        title = title,
        modifier = modifier,
        subtitle = subtitle,
        leadingIcon = leadingIcon,
        enabled = enabled,
        trailingText = if (checked) "打开" else "关闭",
        trailingContent = { fg ->
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = if (checked) "打开" else "关闭",
                    color = fg.copy(alpha = 0.78f),
                    fontSize = 14.sp,
                )
                Switch(
                    checked = checked,
                    onCheckedChange = null,
                    enabled = enabled,
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = SonaraColors.FocusedContent,
                        checkedTrackColor = SonaraColors.Accent,
                        uncheckedThumbColor = SonaraColors.TextSecondary,
                        uncheckedTrackColor = Color(0x44FFFFFF),
                    ),
                )
            }
        },
        onClick = { onCheckedChange(!checked) },
    )
}

@Composable
fun TvActionButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    leadingIcon: ImageVector? = null,
    prominent: Boolean = false,
    destructive: Boolean = false,
    enabled: Boolean = true,
) {
    val liquidGlass = LocalLiquidGlass.current
    var focused by remember { mutableStateOf(false) }
    val bg by animateColorAsState(
        when {
            focused && destructive -> Color(0x38FF6B6B)
            focused && prominent -> Color(0x26FFFFFF)
            focused -> SonaraColors.FocusedRowFill
            prominent -> SonaraColors.ActivePillFlat
            destructive -> SonaraColors.DestructiveBg
            !enabled -> Color(0x14FFFFFF)
            liquidGlass -> SonaraColors.CapsuleGlassFill
            else -> SonaraColors.CapsuleFlatFill
        },
        label = "btnBg",
    )
    val fg by animateColorAsState(
        when {
            focused -> Color.White
            prominent -> SonaraColors.ActivePillContent
            destructive -> SonaraColors.Destructive
            !enabled -> SonaraColors.TextMuted
            else -> SonaraColors.TextPrimary
        },
        label = "btnFg",
    )
    val scale by animateFloatAsState(if (focused) 1.02f else 1f, label = "btnScale")

    Row(
        modifier = modifier
            .scale(scale)
            .clip(CircleShape)
            .background(bg)
            .border(
                width = if (focused) 1.75.dp else 1.dp,
                color = when {
                    focused && destructive -> SonaraColors.Destructive
                    focused -> SonaraColors.FocusedSegmentBorder
                    liquidGlass -> Color(0x44FFFFFF)
                    else -> SonaraColors.CapsuleFlatBorder
                },
                shape = CircleShape,
            )
            .onFocusChanged { focused = it.isFocused }
            .tvClickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 22.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (leadingIcon != null) {
            Icon(leadingIcon, contentDescription = null, tint = fg, modifier = Modifier.size(18.dp))
        }
        Text(
            text = text,
            color = fg,
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

@Composable
fun TvConfirmDialog(
    title: String,
    message: String? = null,
    confirmText: String,
    cancelText: String = "取消",
    destructive: Boolean = false,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    Dialog(onDismissRequest = onDismiss) {
        SettingsPanel(modifier = Modifier.width(440.dp)) {
            Text(title, color = SonaraColors.TextPrimary, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            if (!message.isNullOrEmpty()) {
                Spacer(Modifier.height(10.dp))
                Text(message, color = SonaraColors.TextSecondary, fontSize = 14.sp)
            }
            Spacer(Modifier.height(24.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                TvActionButton(
                    text = confirmText,
                    destructive = destructive,
                    prominent = !destructive,
                    onClick = onConfirm,
                )
                TvActionButton(text = cancelText, onClick = onDismiss)
            }
        }
    }
}

@Composable
fun <T> TvChoiceDialog(
    title: String,
    options: List<Pair<T, String>>,
    selected: T,
    onSelect: (T) -> Unit,
    onDismiss: () -> Unit,
) {
    Dialog(onDismissRequest = onDismiss) {
        SettingsPanel(modifier = Modifier.width(420.dp).heightIn(max = 480.dp)) {
            Text(
                title,
                color = SonaraColors.TextPrimary,
                fontSize = 19.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(bottom = 12.dp),
            )
            LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                items(options) { (value, label) ->
                    TvRow(
                        title = label,
                        selected = value == selected,
                        onClick = {
                            onSelect(value)
                            onDismiss()
                        },
                    )
                }
            }
            Spacer(Modifier.height(14.dp))
            TvActionButton(text = "关闭", onClick = onDismiss)
        }
    }
}

@Composable
fun SmallSpinner(modifier: Modifier = Modifier) {
    CircularProgressIndicator(
        modifier = modifier.size(20.dp),
        strokeWidth = 2.dp,
        color = SonaraColors.TextPrimary,
    )
}

/** Handles both touch/click and TV D-pad Enter / Center activation reliably. */
@Composable
fun Modifier.tvClickable(enabled: Boolean = true, onClick: () -> Unit): Modifier {
    val interaction = remember { MutableInteractionSource() }
    return this
        .focusable(enabled = enabled, interactionSource = interaction)
        .onKeyEvent { event ->
            if (!enabled) return@onKeyEvent false
            if (event.type == KeyEventType.KeyUp &&
                (event.key == Key.DirectionCenter || event.key == Key.Enter || event.key == Key.NumPadEnter)
            ) {
                onClick()
                true
            } else {
                false
            }
        }
        .clickable(
            enabled = enabled,
            interactionSource = interaction,
            indication = null,
            onClick = onClick,
        )
}

/** Moves initial D-pad focus into a newly opened page/sub-page after layout attaches. */
@Composable
fun RequestInitialFocus(
    requester: FocusRequester,
    vararg keys: Any?,
) {
    LaunchedEffect(*keys) {
        delay(50)
        runCatching { requester.requestFocus() }
    }
}
