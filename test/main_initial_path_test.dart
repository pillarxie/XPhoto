import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/platform/file_open_channel.dart';
import 'package:xphoto/main.dart' as app;

void main() {
  test('authorizeInitialPathSafely returns an authorized path', () async {
    final result = await app.authorizeInitialPathSafely(
      '/Pictures',
      authorize: (path) async => path,
    );

    expect(result, '/Pictures');
  });

  test('authorizeInitialPathSafely reports a native file error', () async {
    String? message;

    final result = await app.authorizeInitialPathSafely(
      '/Pictures/notes.txt',
      authorize: (_) async => throw const FileOpenException('请选择受支持的图片'),
      onError: (value) => message = value,
    );

    expect(result, isNull);
    expect(message, '无法打开：请选择受支持的图片');
  });

  test(
    'authorizeInitialPathSafely catches unexpected platform failures',
    () async {
      String? message;

      final result = await app.authorizeInitialPathSafely(
        '/Pictures',
        authorize: (_) async => throw StateError('channel unavailable'),
        onError: (value) => message = value,
      );

      expect(result, isNull);
      expect(message, contains('channel unavailable'));
    },
  );
}
