import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../model/entities/image_item.dart';
import '../../../service/image_edit_service.dart';
import '../cubit.dart' show safeErrorText;

class BatchExportDialog extends StatefulWidget {
  const BatchExportDialog({
    required this.images,
    required this.directory,
    required this.options,
    required this.loadImage,
    super.key,
  });

  final List<ImageItem> images;
  final String directory;
  final ImageExportOptions options;
  final Future<ui.Image> Function(String) loadImage;

  @override
  State<BatchExportDialog> createState() => _BatchExportDialogState();
}

class _BatchExportDialogState extends State<BatchExportDialog> {
  final _results = <({String name, String detail, bool succeeded})>[];

  @override
  void initState() {
    super.initState();
    unawaited(_export());
  }

  Future<void> _export() async {
    const service = ImageEditService();
    for (final item in widget.images) {
      ui.Image? image;
      String detail;
      var succeeded = false;
      try {
        image = await widget.loadImage(item.path);
        detail = await service.export(
          sourcePath: item.path,
          sourceImage: image,
          directory: widget.directory,
          options: widget.options,
        );
        succeeded = true;
      } catch (error) {
        detail = safeErrorText(error);
      } finally {
        image?.dispose();
      }
      if (!mounted) return;
      setState(
        () => _results.add((
          name: item.fileName,
          detail: detail,
          succeeded: succeeded,
        )),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.images.length;
    final done = _results.length == total;
    final success = _results.where((result) => result.succeeded).length;
    return PopScope(
      canPop: done,
      child: AlertDialog(
        title: Text(
          done
              ? '已导出 $success / $total 张'
              : '正在导出 ${_results.length} / $total 张',
        ),
        content: SizedBox(
          width: 520,
          height: 290,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.directory,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (!done) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: _results.length / total),
              ],
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: _results.length,
                  itemBuilder: (context, index) {
                    final result = _results[index];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        result.succeeded
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                      ),
                      title: Text(result.name),
                      subtitle: Text(result.detail),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: done ? () => Navigator.pop(context) : null,
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }
}
