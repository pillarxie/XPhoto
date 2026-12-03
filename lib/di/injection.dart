import '../core/image_decoder/image_decoder_service.dart';
import '../core/image_decoder/flutter_image_decoder.dart';
import '../core/cache/image_cache_service.dart';
import '../core/clipboard/clipboard_service.dart';
import '../core/platform/trash_service.dart';
import '../core/platform/file_open_channel.dart';
import '../service/directory_scanner_service.dart';
import '../service/image_loader_service.dart';
import '../pages/viewer/cubit.dart' as v;

/// 依赖注入容器
class Injection {
  final ImageDecoderService decoder;
  final SimpleMemoryCache cache;
  final ClipboardService clipboard;
  final TrashService trash;
  final DirectoryScannerService scanner;
  final ImageLoaderService loader;
  v.ViewerCubit? _viewerCubit;

  Injection._({
    required this.decoder,
    required this.cache,
    required this.clipboard,
    required this.trash,
    required this.scanner,
    required this.loader,
  });

  static Injection setup() {
    final decoder = FlutterImageDecoder();
    final cache = SimpleMemoryCache(maxEntries: 5, maxBytes: 512 * 1024 * 1024);
    final clipboard = ClipboardService();
    final trash = TrashService();
    final scanner = DirectoryScannerService();
    final loader = ImageLoaderService(decoder: decoder, cache: cache);

    return Injection._(
      decoder: decoder,
      cache: cache,
      clipboard: clipboard,
      trash: trash,
      scanner: scanner,
      loader: loader,
    );
  }

  v.ViewerCubit createViewerCubit(String filePath) {
    _viewerCubit = v.ViewerCubit(
      initialPath: filePath,
      scanner: scanner,
      loader: loader,
      rememberPosition: FileOpenChannel.rememberDirectoryPosition,
      clipboard: clipboard,
      trash: trash,
    );
    return _viewerCubit!;
  }

  v.ViewerCubit? get viewerCubit => _viewerCubit;
}
