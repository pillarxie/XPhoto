import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/platform/file_open_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('xphoto/file_open');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('openPanel returns the selected path', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return '/Users/test/Pictures/photo.png';
    });

    final path = await FileOpenChannel.openPanel();

    expect(received?.method, 'openPanel');
    expect(received?.arguments, isNull);
    expect(path, '/Users/test/Pictures/photo.png');
  });

  test('authorizePath delegates command-line paths to native', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return '/Users/test/Pictures/photo.png';
    });

    final path = await FileOpenChannel.authorizePath(
      '/Users/test/Pictures/photo.png',
    );

    expect(received?.method, 'authorizePath');
    expect(received?.arguments, {'path': '/Users/test/Pictures/photo.png'});
    expect(path, '/Users/test/Pictures/photo.png');
  });

  test(
    'authorizePath returns null when directory authorization is cancelled',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async => null);

      expect(
        await FileOpenChannel.authorizePath('/Users/test/Pictures/photo.png'),
        isNull,
      );
    },
  );

  test('authorizePath exposes native authorization errors', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'UNSUPPORTED_FILE', message: '不支持该图片');
    });

    await expectLater(
      FileOpenChannel.authorizePath('/Users/test/Pictures/photo.raw'),
      throwsA(
        isA<FileOpenException>().having(
          (error) => error.message,
          'message',
          '不支持该图片',
        ),
      ),
    );
  });

  test(
    'authorizePath keeps direct-open fallback without a native plugin',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw MissingPluginException();
      });

      expect(
        await FileOpenChannel.authorizePath('/tmp/photo.png'),
        '/tmp/photo.png',
      );
    },
  );

  test('openPanel returns null when the user cancels', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);

    expect(await FileOpenChannel.openPanel(), isNull);
  });

  test('openPanel exposes a readable platform error', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'OPEN_FAILED', message: '没有访问权限');
    });

    await expectLater(
      FileOpenChannel.openPanel(),
      throwsA(
        isA<FileOpenException>().having(
          (error) => error.message,
          'message',
          '没有访问权限',
        ),
      ),
    );
  });

  test('openEmptySelectionPanel decodes an image selection', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return {
        'kind': 'images',
        'paths': ['/Pictures/a.png', '/Pictures/b.heic'],
        'anchorPath': '/Pictures/a.png',
      };
    });

    final selection = await FileOpenChannel.openEmptySelectionPanel();

    expect(received?.method, 'openEmptySelectionPanel');
    expect(received?.arguments, isNull);
    expect(selection?.kind, OpenSelectionKind.images);
    expect(selection?.paths, ['/Pictures/a.png', '/Pictures/b.heic']);
    expect(selection?.anchorPath, '/Pictures/a.png');
  });

  test('openEmptySelectionPanel decodes a directory selection', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return {
        'kind': 'directories',
        'paths': ['/Pictures/one', '/Pictures/two'],
      };
    });

    final selection = await FileOpenChannel.openEmptySelectionPanel();

    expect(selection?.kind, OpenSelectionKind.directories);
    expect(selection?.paths, ['/Pictures/one', '/Pictures/two']);
    expect(selection?.anchorPath, isNull);
  });

  test('openEmptySelectionPanel returns null when the user cancels', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);

    expect(await FileOpenChannel.openEmptySelectionPanel(), isNull);
  });

  test('openEmptySelectionPanel rejects an invalid native result', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'kind': 'images', 'paths': <String>[]},
    );

    await expectLater(
      FileOpenChannel.openEmptySelectionPanel(),
      throwsA(
        isA<FileOpenException>().having(
          (error) => error.message,
          'message',
          '文件选择器返回了无效结果',
        ),
      ),
    );
  });

  test('openEmptySelectionPanel requires an image anchor in paths', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      return {
        'kind': 'images',
        'paths': ['/Pictures/a.png'],
        'anchorPath': '/Pictures/missing.png',
      };
    });

    await expectLater(
      FileOpenChannel.openEmptySelectionPanel(),
      throwsA(isA<FileOpenException>()),
    );
  });

  test('openEmptySelectionPanel exposes a readable platform error', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'OPEN_FAILED', message: '没有访问权限');
    });

    await expectLater(
      FileOpenChannel.openEmptySelectionPanel(),
      throwsA(
        isA<FileOpenException>().having(
          (error) => error.message,
          'message',
          '没有访问权限',
        ),
      ),
    );
  });

  test('choosePngSavePath passes the suggested path to native', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return '/Users/test/Pictures/photo-edited.png';
    });

    final path = await FileOpenChannel.choosePngSavePath(
      '/Users/test/Pictures/photo-edited.png',
    );

    expect(received?.method, 'choosePngSavePath');
    expect(received?.arguments, {
      'suggestedPath': '/Users/test/Pictures/photo-edited.png',
    });
    expect(path, '/Users/test/Pictures/photo-edited.png');
  });

  test('choosePngSavePath returns null when the user cancels', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);

    expect(
      await FileOpenChannel.choosePngSavePath('/tmp/photo-edited.png'),
      isNull,
    );
  });

  test('choosePngSavePath exposes a readable platform error', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'SAVE_FAILED', message: '没有写入权限');
    });

    await expectLater(
      FileOpenChannel.choosePngSavePath('/tmp/photo-edited.png'),
      throwsA(
        isA<FileOpenException>().having(
          (error) => error.message,
          'message',
          '没有写入权限',
        ),
      ),
    );
  });

  test('atomicCommitTemporaryFile passes both paths to native', () async {
    MethodCall? received;
    messenger.setMockMethodCallHandler(channel, (call) async {
      received = call;
      return null;
    });

    await FileOpenChannel.atomicCommitTemporaryFile(
      '/tmp/photo.tmp',
      '/tmp/photo.png',
    );

    expect(received?.method, 'atomicCommitTemporaryFile');
    expect(received?.arguments, {
      'tempPath': '/tmp/photo.tmp',
      'targetPath': '/tmp/photo.png',
    });
  });

  test('atomicCommitTemporaryFile exposes target conflicts separately', () {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'TARGET_EXISTS', message: '保存目标已存在');
    });

    expect(
      FileOpenChannel.atomicCommitTemporaryFile(
        '/tmp/photo.tmp',
        '/tmp/photo.png',
      ),
      throwsA(
        isA<AtomicFileCommitConflictException>().having(
          (error) => error.targetPath,
          'targetPath',
          '/tmp/photo.png',
        ),
      ),
    );
  });

  test('atomicCommitTemporaryFile exposes other native failures', () {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'COMMIT_FAILED', message: '磁盘只读');
    });

    expect(
      FileOpenChannel.atomicCommitTemporaryFile(
        '/tmp/photo.tmp',
        '/tmp/photo.png',
      ),
      throwsA(
        isA<FileOpenException>().having(
          (error) => error.message,
          'message',
          '磁盘只读',
        ),
      ),
    );
  });

  test('registerListener dispatches directory authorization updates', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'registerListener') return <String>[];
      return null;
    });
    final authorized = <String>[];
    final cancelled = <String>[];

    await FileOpenChannel.registerListener(
      (_) {},
      onDirectoryAuthorized: authorized.add,
      onDirectoryAuthorizationCancelled: cancelled.add,
    );
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('directoryAuthorized', '/Pictures/a.png'),
      ),
      null,
    );
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('directoryAuthorizationCancelled', '/Pictures/b.png'),
      ),
      null,
    );

    expect(authorized, ['/Pictures/a.png']);
    expect(cancelled, ['/Pictures/b.png']);
  });
}
