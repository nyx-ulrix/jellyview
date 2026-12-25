package nl.jknaapen.fladder.composables.controls

import MediaSegment
import MediaSegmentType
import SegmentSkip
import SegmentType
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import nl.jknaapen.fladder.objects.Localized
import nl.jknaapen.fladder.objects.PlayerSettingsObject
import nl.jknaapen.fladder.objects.Translate
import nl.jknaapen.fladder.objects.VideoPlayerObject
import nl.jknaapen.fladder.utility.defaultSelected
import nl.jknaapen.fladder.utility.leanBackEnabled
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

@Composable
internal fun BoxScope.SegmentSkipOverlay(
    modifier: Modifier = Modifier,
    lastInteraction: Long = 0L,
    bottomPadding: Dp,
    endPadding: Dp,
) {
    val isAndroidTV = leanBackEnabled(LocalContext.current)
    val focusRequester = remember { FocusRequester() }

    val state by VideoPlayerObject.implementation.playbackData.collectAsState()
    val position by VideoPlayerObject.position.collectAsState(0L)

    val segments = state?.segments ?: emptyList()
    val player = VideoPlayerObject.implementation.player
    val skipMap by PlayerSettingsObject.skipMap.collectAsState(mapOf())
    val playing by VideoPlayerObject.playing.collectAsState(false)
    val skippedSegments = remember(state?.currentItem?.id) { mutableStateListOf<String>() }

    LaunchedEffect(segments, skipMap) { }

    if (segments.isEmpty() || player == null) return

    val activeSegment = segments.firstOrNull { it.start <= position && it.end >= position }

    val segmentType = activeSegment?.type?.toSegment
    val skip = skipMap[segmentType]
    val currentSegmentId = activeSegment?.let { "${it.type}-${it.start}-${it.end}" }

    fun skipSegment(segment: MediaSegment, segmentId: String) {
        player.seekTo(segment.end + 250.milliseconds.inWholeMilliseconds)
        skippedSegments.add(segmentId)
    }

    // Tried again every second, but only inside a segment.
    LaunchedEffect(activeSegment, if (activeSegment != null) position else 0L, skipMap) {
        if (skipMap.isEmpty()) return@LaunchedEffect
        if (activeSegment != null && currentSegmentId != null) {
            if (skip == SegmentSkip.SKIP || (skip == SegmentSkip.SKIP_ONCE && !skippedSegments.contains(
                    currentSegmentId
                ))
            ) {
                skipSegment(activeSegment, currentSegmentId)
            }
        }
    }

    // Press the skip button after 5 seconds without input; any input keeps the segment.
    val segmentEntered = remember(currentSegmentId) { System.currentTimeMillis() }
    LaunchedEffect(currentSegmentId, skip, playing, lastInteraction) {
        if (activeSegment == null || currentSegmentId == null) return@LaunchedEffect
        if (skip != SegmentSkip.ASK || !playing || skippedSegments.contains(currentSegmentId)) return@LaunchedEffect
        if (lastInteraction > segmentEntered) {
            skippedSegments.add(currentSegmentId)
            return@LaunchedEffect
        }
        delay(5.seconds)
        skipSegment(activeSegment, currentSegmentId)
    }

    LaunchedEffect(activeSegment) {
        if (activeSegment != null) {
            focusRequester.captureFocus()
        }
    }

    RoundedCornerShape(8.dp)

    AnimatedVisibility(
        activeSegment != null && skip == SegmentSkip.ASK,
        modifier = Modifier
            .align(alignment = Alignment.BottomEnd)
            .displayCutoutPadding()
            .padding(end = endPadding, bottom = bottomPadding)
    ) {
        CustomButton(
            modifier = modifier
                .focusRequester(focusRequester)
                .defaultSelected(true),
            backgroundColor = Color.Black.copy(alpha = 0.5f),
            enableScaledFocus = true,
            onClick = {
                activeSegment?.let {
                    player.seekTo(it.end)
                }
            }
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (isAndroidTV) {
                    Box(
                        modifier = Modifier
                            .size(24.dp)
                            .background(
                                color = Color.Black.copy(alpha = 0.15f),
                                shape = CircleShape,
                            )
                            .border(
                                width = 1.5.dp,
                                color = Color.Black.copy(alpha = 0.15f),
                                shape = CircleShape,
                            )
                    ) {
                        Box(
                            modifier = Modifier
                                .padding(7.dp)
                                .fillMaxSize()
                                .background(
                                    color = Color.White,
                                    shape = CircleShape,
                                )
                        ) {

                        }
                    }
                }
                activeSegment?.let { segment ->
                    Translate({ cb ->
                        Localized.skip(
                            segment.name.lowercase(),
                            cb
                        )
                    }) { translation ->
                        Text(
                            translation,
                            style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold)
                        )
                    }
                }
            }
        }
    }
}

private val MediaSegmentType.toSegment: SegmentType
    get() = when (this) {
        MediaSegmentType.COMMERCIAL -> SegmentType.COMMERCIAL
        MediaSegmentType.PREVIEW -> SegmentType.PREVIEW
        MediaSegmentType.RECAP -> SegmentType.RECAP
        MediaSegmentType.INTRO -> SegmentType.INTRO
        MediaSegmentType.OUTRO -> SegmentType.OUTRO
    }
