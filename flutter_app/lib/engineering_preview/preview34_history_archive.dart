import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'preview34_ui.dart';

enum PreviewArchiveState {
  idle,
  checking,
  unavailable,
  ready,
  installed,
  importing,
  cancelling,
}

enum PreviewArchiveNotice {
  none,
  cancelled,
  relaunch,
  busy,
  pickerUnavailable,
  rejected,
  unavailable,
  unknown,
  cancelUnavailable,
}

/// The owner archive service never returns URIs, account data or verification keys.
class PreviewArchiveController extends ChangeNotifier {
  PreviewArchiveController({
    MethodChannel channel = const MethodChannel(
      'tradelab.preview.ownerHistory',
    ),
  }) : _channel = channel;

  final MethodChannel _channel;
  var _state = PreviewArchiveState.idle;
  var _notice = PreviewArchiveNotice.none;
  var _installed = false;
  var _disposed = false;
  var _operation = 0;

  PreviewArchiveState get state => _state;
  PreviewArchiveNotice get notice => _notice;
  bool get importActive =>
      state == PreviewArchiveState.importing ||
      state == PreviewArchiveState.cancelling;
  bool get canImport =>
      state == PreviewArchiveState.ready ||
      state == PreviewArchiveState.installed;

  PreviewArchiveState get _normal =>
      _installed ? PreviewArchiveState.installed : PreviewArchiveState.ready;

  bool _current(int op) => !_disposed && op == _operation;
  void _set(PreviewArchiveState state, PreviewArchiveNotice notice) {
    if (_disposed) return;
    _state = state;
    _notice = notice;
    notifyListeners();
  }

  PreviewArchiveNotice _error(Object error) {
    // Never forward native message, details, URI or a stack trace to the UI.
    if (error is MissingPluginException) {
      return PreviewArchiveNotice.unavailable;
    }
    if (error is! PlatformException) return PreviewArchiveNotice.unknown;
    return switch (error.code) {
      'PREVIEW_HISTORY_NOT_AUTHORIZED' => PreviewArchiveNotice.unavailable,
      'PREVIEW_PICKER_BUSY' => PreviewArchiveNotice.busy,
      'PREVIEW_HISTORY_PICKER_UNAVAILABLE' =>
        PreviewArchiveNotice.pickerUnavailable,
      'PREVIEW_HISTORY_ADMISSION_FAILED' => PreviewArchiveNotice.rejected,
      _ => PreviewArchiveNotice.unknown,
    };
  }

  Future<void> refresh() async {
    if (_disposed || importActive || state == PreviewArchiveState.checking) {
      return;
    }
    final op = ++_operation;
    _set(PreviewArchiveState.checking, PreviewArchiveNotice.none);
    try {
      final allowed = await _channel.invokeMethod<bool>('available');
      if (!_current(op)) return;
      if (allowed != true) {
        _installed = false;
        _set(PreviewArchiveState.unavailable, PreviewArchiveNotice.unavailable);
        return;
      }
      final present = await _channel.invokeMethod<bool>('installed');
      if (!_current(op)) return;
      if (present == null) throw StateError('Unknown archive presence');
      _installed = present;
      _set(_normal, PreviewArchiveNotice.none);
    } catch (error) {
      if (!_current(op)) return;
      _installed = false;
      _set(PreviewArchiveState.unavailable, _error(error));
    }
  }

  Future<void> chooseArchive() async {
    if (!canImport || _disposed) return;
    final op = ++_operation;
    _set(PreviewArchiveState.importing, PreviewArchiveNotice.none);
    try {
      final result = await _channel.invokeMethod<String>('import');
      if (!_current(op)) return;
      switch (result) {
        case null:
          _set(_normal, PreviewArchiveNotice.cancelled);
        case 'installed_relaunch':
          _installed = true;
          _set(_normal, PreviewArchiveNotice.relaunch);
        default:
          _set(_normal, PreviewArchiveNotice.unknown);
      }
    } catch (error) {
      if (!_current(op)) return;
      final notice = _error(error);
      if (notice == PreviewArchiveNotice.unavailable) {
        _installed = false;
        _set(PreviewArchiveState.unavailable, notice);
        return;
      }
      _set(_normal, notice);
    }
  }

  Future<void> cancel() async {
    if (_disposed || state != PreviewArchiveState.importing) return;
    final op = _operation;
    _set(PreviewArchiveState.cancelling, PreviewArchiveNotice.none);
    try {
      final requested = await _channel.invokeMethod<bool>('cancel');
      // A late cancellation response must not replace completed installation.
      if (_current(op) &&
          state == PreviewArchiveState.cancelling &&
          requested != true) {
        _set(
          PreviewArchiveState.importing,
          PreviewArchiveNotice.cancelUnavailable,
        );
      }
    } catch (_) {
      if (_current(op) && state == PreviewArchiveState.cancelling) {
        _set(
          PreviewArchiveState.importing,
          PreviewArchiveNotice.cancelUnavailable,
        );
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _operation++;
    super.dispose();
  }
}

Future<void> showPreviewArchive(
  BuildContext context,
  PreviewArchiveController controller,
) {
  // Don't refresh on reopening while an operation/terminal message is live.
  if (controller.state == PreviewArchiveState.idle) {
    unawaited(controller.refresh());
  }
  return showPreviewPanel<void>(
    context,
    previewLabel(context, 'أرشيف السجل', 'History archive'),
    PreviewArchivePane(controller: controller),
    fitContent: true,
  );
}

/// Opens the same native, signature-checked importer, then lets Quant Desk
/// ask a fresh research worker to admit the archive without an app restart.
Future<bool> showPreviewResearchArchive(
  BuildContext context,
  PreviewArchiveController controller,
) async {
  if (!controller.importActive) unawaited(controller.refresh());
  return await showPreviewPanel<bool>(
        context,
        previewLabel(context, 'أرشيف البحث', 'Research archive'),
        PreviewArchivePane(controller: controller, research: true),
        fitContent: true,
        waitForDismissal: true,
      ) ??
      false;
}

class PreviewArchivePane extends StatelessWidget {
  const PreviewArchivePane({
    super.key,
    required this.controller,
    this.research = false,
  });

  final PreviewArchiveController controller;
  final bool research;

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final notice = controller.notice;
        final message = switch (state) {
          PreviewArchiveState.idle || PreviewArchiveState.checking => l(
            'جارٍ التحقق من توفر الاستيراد…',
            'Checking import availability…',
          ),
          PreviewArchiveState.unavailable => l(
            'لا يتوفر استيراد معتمد في هذه النسخة.',
            'Approved import is unavailable in this preview.',
          ),
          PreviewArchiveState.ready => l(
            'لا يوجد أرشيف مثبت.',
            'No archive installed.',
          ),
          PreviewArchiveState.installed => l(
            'تم العثور على أرشيف محلي. يفحص عامل الاختبار التوقيع والتغطية عند التشغيل.',
            'A local archive is present. The tester verifies its signature and coverage when launched.',
          ),
          PreviewArchiveState.importing => l(
            'اختر الملف، ثم انتظر التحقق والاستيراد.',
            'Select a file, then wait for verification and import.',
          ),
          PreviewArchiveState.cancelling => l(
            'جارٍ انتظار تأكيد الإلغاء…',
            'Waiting for cancellation confirmation…',
          ),
        };
        final detail = switch (notice) {
          PreviewArchiveNotice.none || PreviewArchiveNotice.unavailable => null,
          PreviewArchiveNotice.cancelled => l(
            'أُلغي الاستيراد.',
            'Import cancelled.',
          ),
          PreviewArchiveNotice.relaunch when research => l(
            'حُفظ الأرشيف. ارجع إلى مختبر البحث للتحقق من التغطية.',
            'Archive saved. Return to Research Lab to verify coverage.',
          ),
          PreviewArchiveNotice.relaunch => l(
            'حُفظ الأرشيف. أعد تشغيل المعاينة قبل استخدامه في اختبار الاستراتيجية.',
            'Archive saved. Relaunch the preview before using it in Strategy Tester.',
          ),
          PreviewArchiveNotice.busy => l(
            'يوجد اختيار ملف قيد التنفيذ بالفعل.',
            'Another file selection is in progress.',
          ),
          PreviewArchiveNotice.pickerUnavailable => l(
            'منتقي الملفات غير متاح.',
            'The file picker is unavailable.',
          ),
          PreviewArchiveNotice.rejected => l(
            'لم يجتز الأرشيف التحقق. لم يُعتمد للاستعمال.',
            'The archive did not pass validation and was not admitted.',
          ),
          PreviewArchiveNotice.cancelUnavailable => l(
            'لم يتأكد طلب الإلغاء. انتظر نتيجة الاستيراد.',
            'Cancellation was not confirmed. Wait for the import result.',
          ),
          PreviewArchiveNotice.unknown => l(
            'تعذر إتمام العملية. حاول مرة أخرى.',
            'The operation could not be completed. Try again.',
          ),
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            PreviewSectionLabel(l('التنزيل والاستيراد', 'Download and import')),
            _ArchiveText(
              key: const ValueKey('preview34-owner-history-download'),
              text: l(
                'لا يُنزّل هذا القسم الأرشيف. اختر ملفًا محليًا من مصدر معتمد.',
                'This screen does not download archives. Choose a local file from an approved source.',
              ),
            ),
            PreviewSectionLabel(l('الحالة', 'Status')),
            _ArchiveText(
              key: const ValueKey('preview34-owner-history-status'),
              text: message,
              announce: true,
            ),
            if (controller.importActive ||
                state == PreviewArchiveState.checking)
              const Padding(
                padding: EdgeInsetsDirectional.fromSTEB(16, 2, 16, 8),
                child: LinearProgressIndicator(
                  key: ValueKey('preview34-owner-history-progress'),
                  minHeight: 2,
                ),
              ),
            if (detail != null)
              _ArchiveText(
                key: const ValueKey('preview34-owner-history-notice'),
                text: detail,
                announce: true,
              ),
            if (research && state == PreviewArchiveState.installed)
              PreviewRow(
                key: const ValueKey('preview34-owner-history-check-research'),
                title: l('تحقّق في مختبر البحث', 'Verify in Research Lab'),
                onTap: () => Navigator.of(context).pop(true),
              ),
            if (controller.canImport &&
                (!research || state != PreviewArchiveState.installed)) ...[
              PreviewRow(
                key: const ValueKey('preview34-owner-history-choose'),
                title: l('اختيار أرشيف محلي', 'Choose local archive'),
                onTap: () => unawaited(controller.chooseArchive()),
              ),
            ],
            if (state == PreviewArchiveState.importing)
              PreviewRow(
                key: const ValueKey('preview34-owner-history-cancel'),
                title: l('إلغاء الاستيراد', 'Cancel import'),
                onTap: () => unawaited(controller.cancel()),
              ),
            if (!controller.importActive &&
                state != PreviewArchiveState.checking)
              PreviewRow(
                key: const ValueKey('preview34-owner-history-refresh'),
                title: l('تحديث الحالة', 'Refresh status'),
                onTap: () => unawaited(controller.refresh()),
              ),
          ],
        );
      },
    );
  }
}

class _ArchiveText extends StatelessWidget {
  const _ArchiveText({super.key, required this.text, this.announce = false});
  final String text;
  final bool announce;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
    child: Semantics(
      liveRegion: announce,
      child: Text(
        text,
        style: TextStyle(color: PreviewPalette.of(context).ink, fontSize: 13),
      ),
    ),
  );
}
