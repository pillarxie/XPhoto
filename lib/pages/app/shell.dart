import 'package:flutter/material.dart';
import '../viewer/view.dart';
import '../../core/theme/xphoto_theme.dart';

/// 应用壳 — MaterialApp 包裹层
class AppShell extends StatelessWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'XPhoto',
      debugShowCheckedModeBanner: false,
      theme: XPhotoTheme.theme,
      home: const ViewerPage(),
    );
  }
}
