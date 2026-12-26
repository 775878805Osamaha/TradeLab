import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Models an interrupted commit, not OS process death.
class FaultRecords implements FlutterSecureStorage {
  String? data;
  bool unreadable = false, interrupted = false;
  Completer<void>? gate;
  int writes = 0;
  Future<void> commit(String? next) async {
    if (gate != null) await gate!.future;
    if (interrupted) throw StateError('precommit');
    data = next;
    writes++;
  }
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #read) {
      if (unreadable) throw StateError('locked');
      return Future<String?>.value(data);
    }
    if (call.memberName == #write) return commit(call.namedArguments[#value] as String);
    if (call.memberName == #delete) return commit(null);
    throw UnsupportedError('unexpected method');
  }
}
