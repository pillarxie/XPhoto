import 'package:flutter/material.dart';

import '../../service/image_edit_service.dart';

Future<ImageExportOptions?> chooseExportOptions(
  BuildContext context, {
  int count = 1,
}) => showDialog<ImageExportOptions>(
  context: context,
  builder: (_) => _ExportOptionsDialog(count: count),
);

class _ExportOptionsDialog extends StatefulWidget {
  const _ExportOptionsDialog({required this.count});

  final int count;

  @override
  State<_ExportOptionsDialog> createState() => _ExportOptionsDialogState();
}

class _ExportOptionsDialogState extends State<_ExportOptionsDialog> {
  final _longEdge = TextEditingController();
  final _form = GlobalKey<FormState>();
  var _format = ImageExportFormat.png;
  var _quality = 85;

  @override
  void dispose() {
    _longEdge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.count > 1 ? '导出 ${widget.count} 张图片' : '导出设置'),
      content: SizedBox(
        width: 320,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField(
                decoration: const InputDecoration(labelText: '格式'),
                initialValue: _format,
                items: const [
                  DropdownMenuItem(
                    value: ImageExportFormat.png,
                    child: Text('PNG'),
                  ),
                  DropdownMenuItem(
                    value: ImageExportFormat.jpeg,
                    child: Text('JPEG'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _format = value);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _longEdge,
                decoration: const InputDecoration(
                  labelText: '长边上限（像素）',
                  hintText: '留空保留原尺寸',
                ),
                keyboardType: TextInputType.number,
                validator: (value) {
                  final text = value?.trim() ?? '';
                  final pixels = int.tryParse(text);
                  return text.isEmpty ||
                          (pixels != null && pixels > 0 && pixels <= 65535)
                      ? null
                      : '请输入 1 至 65535';
                },
              ),
              if (_format == ImageExportFormat.jpeg) ...[
                const SizedBox(height: 14),
                Text('JPEG 质量  $_quality%'),
                Slider(
                  value: _quality.toDouble(),
                  min: 1,
                  max: 100,
                  label: '$_quality%',
                  divisions: 99,
                  onChanged: (value) =>
                      setState(() => _quality = value.round()),
                ),
                const Text('透明区域会填充为白色'),
              ],
              const SizedBox(height: 10),
              const Text('GIF 导出为静态图片'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState?.validate() != true) return;
            Navigator.pop(
              context,
              ImageExportOptions(
                format: _format,
                longEdge: int.tryParse(_longEdge.text.trim()),
                quality: _quality,
              ),
            );
          },
          child: const Text('选取导出位置…'),
        ),
      ],
    );
  }
}
