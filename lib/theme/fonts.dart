import 'package:flutter/material.dart';

/// Button labels and section headings.
const monoLabel = TextStyle(
  fontFamily: 'Space Mono',
  // Space Mono has no Cyrillic, Greek or Vietnamese; those fall through to Geist, then the system font.
  fontFamilyFallback: ['Geist'],
  fontWeight: FontWeight.w700,
  fontSize: 13,
  letterSpacing: 0,
);

/// Two faces: Space Mono Bold for titles and button labels, Geist for everything that is read.
TextTheme fladderTextTheme() {
  TextStyle mono(double size, {double spacing = -0.5}) => monoLabel.copyWith(fontSize: size, letterSpacing: spacing);

  TextStyle geist(double weight) => TextStyle(
        fontFamily: 'Geist',
        fontVariations: [FontVariation('wght', weight)],
      );

  return TextTheme(
    // Sizes sit a step under Material's because monospace letters run wider.
    displayLarge: mono(44, spacing: -2),
    displayMedium: mono(38, spacing: -1.5),
    displaySmall: mono(32, spacing: -1),
    headlineLarge: mono(28, spacing: -1),
    headlineMedium: mono(25),
    headlineSmall: mono(21),
    titleLarge: mono(19),
    titleMedium: geist(600),
    titleSmall: geist(600),
    bodyLarge: geist(400),
    bodyMedium: geist(500),
    bodySmall: geist(400),
    labelLarge: geist(500),
    labelMedium: geist(500),
    labelSmall: geist(500).copyWith(letterSpacing: 0.2),
  );
}
