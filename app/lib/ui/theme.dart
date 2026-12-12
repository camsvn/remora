import 'package:flutter/material.dart';

/// The web remote's palette (`.ph` CSS variables in web/samsung_remote.py).
abstract final class RemoteColors {
  static const night = Color(0xFF141317);
  static const surface = Color(0xFF1C1B20);
  static const key = Color(0xFF27262C);
  static const keyHi = Color(0xFF323138);
  static const line = Color(0xFF2E2D34);
  static const ink = Color(0xFFF2EFEA);
  static const dim = Color(0xFF9A96A0);
  static const live = Color(0xFF4FD8A4);
  static const power = Color(0xFFFF7A6B);
  static const amber = Color(0xFFE0BD4B);

  /// The home screen's tint, when no app is open.
  static const neutral = Color(0xFF77737D);

  // Older names, still used by the settings screens.
  static const bg = night;
  static const body = surface;
  static const accent = live;
  static const warn = power;
}

/// An app's brand: tile colour, the tint it gives the remote, a short label.
class Brand {
  const Brand(this.bg, this.tint, this.short, this.glyph);
  final Color bg;
  final Color tint;
  final String short;
  final Widget glyph;

  /// The web remote's `BRAND` table; null for apps without one.
  static Brand? of(String? appId) => switch (appId) {
    '3201907018807' => const Brand(
      Color(0xFFE50914),
      Color(0xFFE50914),
      'Netflix',
      _Letter('N'),
    ),
    '3201910019365' => const Brand(
      Color(0xFF0F79AF),
      Color(0xFF1A98FF),
      'Prime',
      _Letter('p'),
    ),
    '3202306031311' => const Brand(
      Color(0xFF5B3F8F),
      Color(0xFF8A5CF6),
      'Stremio',
      _Diamond(),
    ),
    '111299001912' => const Brand(
      Color(0xFFD9302B),
      Color(0xFFFF3B30),
      'YouTube',
      Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26),
    ),
    _ => null,
  };

  /// The tint for the open app, or neutral on the home screen.
  static Color tintFor(String? appId) =>
      of(appId)?.tint ?? RemoteColors.neutral;
}

class _Letter extends StatelessWidget {
  const _Letter(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      color: Colors.white,
      fontSize: 19,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
    ),
  );
}

class _Diamond extends StatelessWidget {
  const _Diamond();

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: 0.785398,
    child: Container(width: 13, height: 13, color: Colors.white),
  );
}

ThemeData remoteTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: RemoteColors.night,
    colorScheme: base.colorScheme.copyWith(
      primary: RemoteColors.live,
      surface: RemoteColors.surface,
      onSurface: RemoteColors.ink,
      error: RemoteColors.power,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: RemoteColors.ink,
      displayColor: RemoteColors.ink,
    ),
    iconTheme: const IconThemeData(color: RemoteColors.ink, size: 21),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Color(0xFF2A292F),
      contentTextStyle: TextStyle(color: RemoteColors.ink, fontSize: 13),
      behavior: SnackBarBehavior.floating,
    ),
  );
}
