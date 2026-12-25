import 'package:flutter/material.dart';

import 'journal_style.dart';

class AppUpdateOffer {
  const AppUpdateOffer({
    required this.installed,
    required this.version,
    required this.destination,
    this.size,
  });

  final String installed;
  final String version;
  final Uri destination;
  final int? size;
}

typedef UpdateProgress = void Function(int received, int? total);

class AppUpdateSheet extends StatefulWidget {
  const AppUpdateSheet({
    super.key,
    required this.offer,
    required this.download,
    required this.install,
  });

  final AppUpdateOffer offer;
  final Future<String> Function(UpdateProgress) download;
  final Future<void> Function(String) install;

  @override
  State<AppUpdateSheet> createState() => _AppUpdateSheetState();
}

enum _Phase { offer, downloading, opening, ready, failed }

class _AppUpdateSheetState extends State<AppUpdateSheet> {
  _Phase _phase = _Phase.offer;
  int _received = 0;
  int? _total;
  String? _apk;

  bool get _busy => _phase == _Phase.downloading || _phase == _Phase.opening;
  int? get _percent => switch (_total) {
    final total? when total > 0 =>
      (_received * 100 / total).clamp(0, 100).floor(),
    _ => null,
  };

  void _report(int received, int? total) {
    if (!mounted) return;
    setState(() {
      _received = received;
      _total = total ?? widget.offer.size;
    });
  }

  Future<void> _update() async {
    if (_busy) return;
    try {
      if (_apk == null) {
        setState(() {
          _received = 0;
          _total = widget.offer.size;
          _phase = _Phase.downloading;
        });
        _apk = await widget.download(_report);
      }
      if (!mounted) return;
      setState(() => _phase = _Phase.opening);
      await widget.install(_apk!);
      if (mounted) setState(() => _phase = _Phase.ready);
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.failed);
    }
  }

  String _formatSize(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    final title = switch (_phase) {
      _Phase.offer => 'Có bản cập nhật mới',
      _Phase.downloading => 'Đang tải bản cập nhật',
      _Phase.opening => 'Đang mở trình cài đặt',
      _Phase.ready => 'Sẵn sàng cài đặt',
      _Phase.failed =>
        _apk == null
            ? 'Chưa tải được bản cập nhật'
            : 'Chưa mở được trình cài đặt',
    };
    final detail = switch (_phase) {
      _Phase.offer => 'Android sẽ hỏi bạn xác nhận cài đặt sau khi tải xong.',
      _Phase.downloading => 'Giữ ứng dụng mở đến khi tải xong.',
      _Phase.opening ||
      _Phase.ready => 'Xác nhận trong cửa sổ cài đặt của Android để hoàn tất.',
      _Phase.failed => _apk == null ? 'Kiểm tra kết nối rồi thử tải lại.' : 'Nếu Android hỏi quyền cài đặt, hãy cho phép rồi mở lại trình cài đặt.',
    };
    final action = switch (_phase) {
      _Phase.offer => 'Cập nhật ngay',
      _Phase.downloading => 'Đang tải…',
      _Phase.opening => 'Đang mở…',
      _Phase.ready => 'Mở lại trình cài đặt',
      _Phase.failed => _apk == null ? 'Thử tải lại' : 'Mở lại trình cài đặt',
    };
    final icon = switch (_phase) {
      _Phase.offer => Icons.system_update_alt_rounded,
      _Phase.downloading => Icons.downloading_rounded,
      _Phase.opening => Icons.open_in_new_rounded,
      _Phase.ready => Icons.check_rounded,
      _Phase.failed => Icons.refresh_rounded,
    };

    return PopScope(
      canPop: !_busy,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _phase == _Phase.failed
                        ? const Color(0xFFF8E4E9)
                        : lavender,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(13),
                    child: Icon(
                      icon,
                      color: _phase == _Phase.failed ? clay : plum,
                      size: 27,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(title, style: journalTitle),
              ),
              const SizedBox(height: 6),
              Text(detail, style: const TextStyle(color: muted, height: 1.4)),
              const SizedBox(height: 18),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: cream,
                  border: Border.all(color: journalLine),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Wrap(
                    spacing: 20,
                    runSpacing: 10,
                    children: [
                      _VersionLabel('Đang dùng', 'v${offer.installed}'),
                      _VersionLabel(
                        'Bản mới',
                        'v${offer.version}',
                        highlight: true,
                      ),
                      if (offer.size case final size?)
                        _VersionLabel('Dung lượng', _formatSize(size)),
                    ],
                  ),
                ),
              ),
              if (_phase == _Phase.downloading) ...[
                const SizedBox(height: 18),
                LinearProgressIndicator(
                  value: _percent == null ? null : _percent! / 100,
                  semanticsLabel: 'Tiến trình tải bản cập nhật',
                  backgroundColor: lavender,
                  color: plum,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(6),
                ),
                const SizedBox(height: 7),
                Text(
                  _percent == null
                      ? _formatSize(_received)
                      : '$_percent% · ${_formatSize(_received)} / ${_formatSize(_total!)}',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy ? null : _update,
                icon: Icon(
                  _apk == null
                      ? Icons.download_rounded
                      : Icons.open_in_new_rounded,
                ),
                label: Text(action, textAlign: TextAlign.center),
              ),
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: Text(_phase == _Phase.offer ? 'Để sau' : 'Đóng'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VersionLabel extends StatelessWidget {
  const _VersionLabel(this.label, this.value, {this.highlight = false});

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: const TextStyle(color: muted, fontSize: 12)),
      const SizedBox(height: 3),
      Text(
        value,
        style: TextStyle(
          color: highlight ? plum : ink,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );
}
