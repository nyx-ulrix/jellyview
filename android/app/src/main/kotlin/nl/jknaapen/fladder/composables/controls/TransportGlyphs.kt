package nl.jknaapen.fladder.composables.controls

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

// Same square-cornered play and pause as the Flutter side (Material sharp).
internal val PlayGlyph = glyph("Play", "M8,5v14l11,-7z")
internal val PauseGlyph = glyph("Pause", "M6,19h4L10,5L6,5v14zM14,5v14h4L18,5h-4z")
internal val ChaptersGlyph =
    glyph("Chapters", "M3,9h14V7H3v2zM3,13h14v-2H3v2zM3,17h14v-2H3v2zM19,17h2v-2h-2v2zM19,7v2h2V7h-2zM19,13h2v-2h-2v2z")

private fun glyph(name: String, path: String) =
    ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
        .addPath(addPathNodes(path), fill = SolidColor(Color.Black))
        .build()
