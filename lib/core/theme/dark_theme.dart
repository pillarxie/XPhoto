import 'package:flutter/material.dart';

import 'xphoto_theme.dart';

/// Backwards-compatible access to the shared workspace theme.
class DarkTheme {
  DarkTheme._();

  static ThemeData get theme => XPhotoTheme.theme;
}
