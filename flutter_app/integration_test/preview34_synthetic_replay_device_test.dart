import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tradelab_flutter/engineering_preview/preview34_full_replay_ipc.dart';

enum _Step {
  launch,
  open,
  seek,
  rewind,
  remember,
  retire,
  reopen,
  restore,
  cancelPrepare,
  recoverAfterCancel,
  finishIndex,
  retireIndexedWorker,
  reopenIndexedWorker,
  auditPersistedIndex,
  restoreFromDisk,
  rewindAfterDiskRestore,
  retireFinalWorker,
}

final class _Unexpected {
  const _Unexpected();
}

void _check(bool passed) {
  if (!passed) throw const _Unexpected();
}

bool _causalFrame(PreviewFullReplayFrame frame, int cursor) {
  return frame.cursor == cursor &&
      frame.rejectedAnchors == 0 &&
      frame.candles.length == (cursor < 128 ? cursor : 128) &&
      frame.candles.last.closeUtcMs == cursor * 60000 &&
      frame.candles.first.openUtcMs ==
          (cursor - frame.candles.length) * 60000 &&
      frame.plot == 500 + 2 * ((cursor - 1) % 29);
}

/// Runs without chart quotes, production data, network credentials or a
/// simulated channel. It verifies real Android Binder/JNI transport if run
/// from the separately approved Preview 34 profile host. Never run against
/// an owner installation or reuse its persisted state for acceptance.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('Android Preview 34: cancel → finish index → cold disk restore', (
    tester,
  ) async {
    const deviceOptIn = bool.fromEnvironment('TRADELAB_PREVIEW34_PHYSICAL_QA');
    expect(
      deviceOptIn &&
          kProfileMode &&
          Platform.isAndroid &&
          PreviewFullReplayClient.enabled,
      isTrue,
      reason: 'Explicit approval and isolated Android profile host required.',
    );
    var step = _Step.launch;
    final completed = <String>[];
    PreviewReplayStage? failure;
    var unexpected = false;
    PreviewFullReplayClient? owned;
    int? authenticatedAnchors;
    var coldDiskRestored = false;
    var acknowledgedRetirements = 0;
    void next(_Step upcoming) {
      completed.add(step.name);
      step = upcoming;
    }

    try {
      final initial = await PreviewFullReplayClient.launch();
      owned = initial;
      next(_Step.open);
      await initial.open();
      // Do not overwrite a previous (possibly owner) bookmark.
      _check(
        initial.canBookmark &&
            initial.bookmarkedCursor == null &&
            !initial.rejectedBookmark,
      );

      next(_Step.seek);
      _check(_causalFrame(await initial.seek(129).$2, 129));
      next(_Step.rewind);
      _check(_causalFrame(await initial.seek(1).$2, 1));
      next(_Step.remember);
      await initial.remember(1);
      _check(initial.bookmarkedCursor == 1);

      next(_Step.retire);
      // The replacement cannot launch while the old worker still owns its
      // Binder claim. Do not sleep/retry here to conceal a failed retirement.
      await initial.dispose();
      _check(initial.isClosed && initial.transportCloseAcknowledged);
      acknowledgedRetirements++;
      owned = null;

      next(_Step.reopen);
      final fresh = await PreviewFullReplayClient.launch();
      owned = fresh;
      await fresh.open();
      _check(
        fresh.canBookmark &&
            fresh.bookmarkedCursor == 1 &&
            !fresh.rejectedBookmark,
      );
      next(_Step.restore);
      _check(_causalFrame(await fresh.seek(1).$2, 1));

      next(_Step.cancelPrepare);
      // Cancel at the first validated progress signal. A faster completed
      // prepare is not recorded as cancellation. No fabricated delay/stub.
      final firstProgress = Completer<void>();
      final job = fresh.prepare((saved) {
        if (saved > 0 && !firstProgress.isCompleted) {
          firstProgress.complete();
        }
      });
      final stopped = job.$2.then<PreviewReplayStage?>(
        (_) => null,
        onError: (Object error) => error is PreviewReplayFailure
            ? error.stage
            : PreviewReplayStage.otherOperation,
      );
      final canCancel = await Future.any<bool>([
        firstProgress.future.then((_) => true),
        stopped.then((_) => false),
      ]).timeout(const Duration(seconds: 45));
      _check(canCancel);
      await fresh.cancel(job.$1).timeout(const Duration(seconds: 15));
      _check(
        await stopped.timeout(const Duration(seconds: 15)) ==
            PreviewReplayStage.cancelled,
      );

      next(_Step.recoverAfterCancel);
      _check(_causalFrame(await fresh.seek(18).$2, 18));

      // Resume the interrupted write on the same authenticated workspace.
      // No test hook sets the cancellation result or the persisted count.
      next(_Step.finishIndex);
      _check(await fresh.prepare((_) {}).$2 == 638);
      next(_Step.retireIndexedWorker);
      await fresh.dispose();
      _check(fresh.isClosed && fresh.transportCloseAcknowledged);
      acknowledgedRetirements++;
      owned = null;

      next(_Step.reopenIndexedWorker);
      final indexed = await PreviewFullReplayClient.launch();
      owned = indexed;
      await indexed.open();
      _check(
        indexed.canBookmark &&
            indexed.bookmarkedCursor == 1 &&
            !indexed.rejectedBookmark,
      );
      next(_Step.auditPersistedIndex);
      // No new build in the third worker. The wire audit checks exactly the
      // authorized IDs and restores all 638 authenticated records.
      await indexed.verify();
      authenticatedAnchors = 638;

      next(_Step.restoreFromDisk);
      final cold = await indexed.seek(11481).$2;
      _check(cold.restoredFromDisk && _causalFrame(cold, 11481));
      coldDiskRestored = true;

      next(_Step.rewindAfterDiskRestore);
      _check(_causalFrame(await indexed.seek(1).$2, 1));
      next(_Step.retireFinalWorker);
      await indexed.dispose();
      _check(indexed.isClosed && indexed.transportCloseAcknowledged);
      acknowledgedRetirements++;
      owned = null;
      completed.add(step.name);
    } on PreviewReplayFailure catch (error) {
      failure = error.stage;
    } on Object {
      unexpected = true;
    } finally {
      await owned?.dispose();
      // Report only fixed labels and booleans. A failed test never gets a
      // success receipt and no frame, ID or path is exported on failure.
      binding.reportData = {
        'preview34_synthetic_replay': {
          'schema': 'tradelab.preview34.android-synthetic-replay.v3',
          'platform': 'android',
          'build_mode': 'profile',
          'completed': completed,
          'failed_step':
              completed.length == _Step.values.length ? null : step.name,
          'diagnostic_stage': failure?.name,
          'unexpected': unexpected,
          'authenticated_anchors': authenticatedAnchors,
          'cold_worker_disk_restore_observed': coldDiskRestored,
          'worker_close_acknowledgements': acknowledgedRetirements,
          'display_fps_verified': false,
          'touch_to_present_verified': false,
        },
      };
    }

    if (completed.length != _Step.values.length ||
        failure != null ||
        unexpected) {
      fail(
        'Synthetic Android Replay stopped at ${step.name}'
        '${failure == null ? '' : ' (${failure.name})'}.',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
