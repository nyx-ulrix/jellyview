package nl.jknaapen.fladder

import android.os.Build
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import com.materialkolor.PaletteStyle
import com.materialkolor.dynamiccolor.ColorSpec
import com.materialkolor.rememberDynamicColorScheme
import nl.jknaapen.fladder.objects.PlayerSettingsObject

// The default theme's pink. Same inks as FladderTheme.neonScheme in lib/theme.dart; a generated palette would shift both.
private val NeonPink = Color(0xFFF53E9C)
private val NeonScheme = darkColorScheme(
    primary = NeonPink,
    onPrimary = Color(0xFF1A0010),
    primaryContainer = Color(0xFF301C29),
    onPrimaryContainer = Color(0xFFFAF7F2),
    secondary = Color(0xFF23F659),
    onSecondary = Color(0xFF00170A),
    secondaryContainer = Color(0xFF0E3319),
    onSecondaryContainer = Color(0xFFB2FFC4),
    tertiary = Color(0xFFF5E663),
    onTertiary = Color(0xFF171400),
    error = Color(0xFFFF8A4C),
    onError = Color(0xFF1C0900),
    background = Color(0xFF0F0F0F),
    onBackground = Color(0xFFFAF7F2),
    surface = Color(0xFF0F0F0F),
    onSurface = Color(0xFFFAF7F2),
    surfaceVariant = Color(0xFF301C29),
    onSurfaceVariant = Color(0xFFCBB7C3),
    surfaceContainerLow = Color(0xFF170A13),
    surfaceContainer = Color(0xFF1E0F19),
    surfaceContainerHigh = Color(0xFF271521),
    surfaceContainerHighest = Color(0xFF301C29),
    outline = Color(0xFF947A8A),
    outlineVariant = Color(0xFF4A3040),
)

@Composable
fun VideoPlayerTheme(
    content: @Composable () -> Unit
) {
    val context = LocalContext.current

    val themeColor by PlayerSettingsObject.themeColor.collectAsState(null)

    val generatedScheme = rememberDynamicColorScheme(
        seedColor = themeColor ?: NeonPink,
        isDark = true,
        specVersion = ColorSpec.SpecVersion.SPEC_2025,
        style = PaletteStyle.Expressive,
    )

    val chosenScheme: ColorScheme =
        if (themeColor == NeonPink) {
            NeonScheme
        } else if (themeColor == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            dynamicDarkColorScheme(context)
        } else {
            generatedScheme
        }

    MaterialTheme(
        colorScheme = chosenScheme,
        typography = customTypography
    ) {
        content()
    }
}

val customTypography: Typography
    @Composable
    get() {
        val rubikFamily = FontFamily(
            Font(R.font.rubik_light, FontWeight.Light),
            Font(R.font.rubik_normal, FontWeight.Normal),
            Font(R.font.rubik_italic, FontWeight.Normal, FontStyle.Italic),
            Font(R.font.rubik_medium, FontWeight.Medium),
            Font(R.font.rubik_bold, FontWeight.Bold)
        )

        val defaultTypography = MaterialTheme.typography

        return defaultTypography.copy(
            displayLarge = defaultTypography.displayLarge.copy(fontFamily = rubikFamily),
            displayMedium = defaultTypography.displayMedium.copy(fontFamily = rubikFamily),
            displaySmall = defaultTypography.displaySmall.copy(fontFamily = rubikFamily),

            headlineLarge = defaultTypography.headlineLarge.copy(fontFamily = rubikFamily),
            headlineMedium = defaultTypography.headlineMedium.copy(fontFamily = rubikFamily),
            headlineSmall = defaultTypography.headlineSmall.copy(fontFamily = rubikFamily),

            titleLarge = defaultTypography.titleLarge.copy(fontFamily = rubikFamily),
            titleMedium = defaultTypography.titleMedium.copy(fontFamily = rubikFamily),
            titleSmall = defaultTypography.titleSmall.copy(fontFamily = rubikFamily),

            bodyLarge = defaultTypography.bodyLarge.copy(fontFamily = rubikFamily),
            bodyMedium = defaultTypography.bodyMedium.copy(fontFamily = rubikFamily),
            bodySmall = defaultTypography.bodySmall.copy(fontFamily = rubikFamily),

            labelLarge = defaultTypography.labelLarge.copy(fontFamily = rubikFamily),
            labelMedium = defaultTypography.labelMedium.copy(fontFamily = rubikFamily),
            labelSmall = defaultTypography.labelSmall.copy(fontFamily = rubikFamily)
        )
    }