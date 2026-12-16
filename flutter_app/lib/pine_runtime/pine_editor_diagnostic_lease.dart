import 'dart:async';

import 'package:flutter/foundation.dart';

import 'pine_models.dart';

/// Holds only a current failed-run diagnostic from the unchanged lane owner,
/// never a copy of user source or script output.
final class PineEditorDiagnosticLease extends ChangeNotifier {
  PineEditorDiagnosticLease(this._read);

  final PineDiagnostic? Function() _read;
  bool _retired = false;
  bool _closed = false;

  PineDiagnostic? read() => _retired || _closed ? null : _read();

  void retire() {
    if (_retired || _closed) return;
    _retired = true;
    // The chart may retire the lease during a build/lifecycle callback.
    scheduleMicrotask(() {
      if (!_closed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
