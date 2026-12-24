import 'package:flutter/material.dart';

class FladderFonts {
  static TextTheme rubikTextTheme([TextTheme? textTheme]) {
    textTheme ??= ThemeData.light().textTheme;

    return TextTheme(
      displayLarge: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.displayLarge?.fontSize,
        fontVariations: [
          const FontVariation('wght', 300),
        ],
      ),
      displayMedium: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.displayMedium?.fontSize,
        fontVariations: [
          const FontVariation('wght', 400),
        ],
      ),
      displaySmall: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.displaySmall?.fontSize,
        fontVariations: [
          const FontVariation('wght', 500),
        ],
      ),
      headlineLarge: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.headlineLarge?.fontSize,
        fontVariations: [
          const FontVariation('wght', 600),
        ],
      ),
      headlineMedium: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.headlineMedium?.fontSize,
        fontVariations: [
          const FontVariation('wght', 700),
        ],
      ),
      headlineSmall: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.headlineSmall?.fontSize,
        fontVariations: [
          const FontVariation('wght', 800),
        ],
      ),
      titleLarge: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.titleLarge?.fontSize,
        fontVariations: [
          const FontVariation('wght', 400),
        ],
      ),
      titleMedium: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.titleMedium?.fontSize,
        fontVariations: [
          const FontVariation('wght', 500),
        ],
      ),
      titleSmall: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.titleSmall?.fontSize,
        fontVariations: [
          const FontVariation('wght', 600),
        ],
      ),
      bodyLarge: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.bodyLarge?.fontSize,
        fontVariations: [
          const FontVariation('wght', 400),
        ],
      ),
      bodyMedium: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.bodyMedium?.fontSize,
        fontVariations: [
          const FontVariation('wght', 500),
        ],
      ),
      bodySmall: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.bodySmall?.fontSize,
        fontVariations: [
          const FontVariation('wght', 400),
        ],
      ),
      labelLarge: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.labelLarge?.fontSize,
        fontVariations: [
          const FontVariation('wght', 600),
        ],
      ),
      labelMedium: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.labelMedium?.fontSize,
        fontVariations: [
          const FontVariation('wght', 500),
        ],
      ),
      labelSmall: TextStyle(
        fontFamily: 'Geist',
        fontSize: textTheme.labelSmall?.fontSize,
        fontVariations: [
          const FontVariation('wght', 400),
        ],
      ),
    );
  }
}
