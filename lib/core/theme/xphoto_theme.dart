import 'package:flutter/material.dart';

/// Shared colors and compact controls for the macOS photo workspace.
class XPhotoTheme {
  XPhotoTheme._();

  static const canvas = Color(0xFF161719);
  static const chrome = Color(0xFF232426);
  static const elevated = Color(0xFF2D2E31);
  static const border = Color(0xFF393A3D);
  static const text = Color(0xFFECECEE);
  static const secondary = Color(0xFF9B9CA2);
  static const muted = Color(0xFF9698A1);
  static const accent = Color(0xFF7199C9);
  static const danger = Color(0xFFE3928B);

  static ThemeData get theme {
    final base = ThemeData(
      brightness: Brightness.dark,
      platform: TargetPlatform.macOS,
      fontFamily: '.AppleSystemUIFont',
      visualDensity: VisualDensity.compact,
      scaffoldBackgroundColor: canvas,
      colorScheme: const ColorScheme.dark(
        primary: accent,
        onPrimary: Color(0xFF111A25),
        surface: chrome,
        onSurface: text,
        onSurfaceVariant: secondary,
        outline: border,
        error: danger,
      ),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.white.withValues(alpha: .05),
      dividerColor: border,
      iconTheme: const IconThemeData(color: secondary, size: 18),
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 30),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: shape,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: text,
          minimumSize: const Size(52, 30),
          shape: shape,
          textStyle: const TextStyle(fontSize: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          backgroundColor: elevated,
          side: const BorderSide(color: border),
          shape: shape,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          textStyle: const TextStyle(fontSize: 12),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: border),
        ),
        textStyle: const TextStyle(color: text, fontSize: 13),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: chrome,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: border),
        ),
        titleTextStyle: const TextStyle(
          color: text,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: const TextStyle(
          color: secondary,
          fontSize: 13,
          height: 1.6,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        textStyle: const TextStyle(color: text, fontSize: 11),
        decoration: BoxDecoration(
          color: elevated,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: elevated,
        contentTextStyle: const TextStyle(color: text, fontSize: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: canvas,
        hintStyle: const TextStyle(color: muted, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: accent),
        ),
      ),
    );
  }
}
