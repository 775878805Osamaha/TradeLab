import 'dart:convert';
import 'dart:io';

import '../../flutter_app/lib/pine_runtime/pine_runtime.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

PineBar decodeBar(Object? raw) {
  final row = raw as List<Object?>;
  return PineBar(
    openUtcMs: row[0] as int,
    closeUtcMs: row[1] as int,
    open: row[2] as num,
    high: row[3] as num,
    low: row[4] as num,
    close: row[5] as num,
    volume: row[6] as num,
    confirmed: row[7] as bool,
  );
}

PineBar confirmedFeedBar(Object? raw) =>
    decodeBar([...(raw as List<Object?>), true]);

PineRequest load(String root, String name) {
  final raw = jsonDecode(
    File('$root/$name.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final context = raw['context'] as Map<String, Object?>;
  return PineRequest(
    script: raw['script'] as String,
    symbol: context['symbol'] as String,
    timeframe: context['timeframe'] as String,
    bars: (raw['updates'] as List<Object?>).map(decodeBar),
    mode: PineMode.values.byName(context['mode'] as String),
    response: PineResponseMode.values.byName(raw['response'] as String),
    statementBudget: context['statement_budget'] as int,
    feeds: ((raw['feeds'] as List<Object?>?) ?? const []).map((value) {
      final feed = value as Map<String, Object?>;
      return PineFeed(
        symbol: feed['symbol'] as String,
        timeframe: feed['timeframe'] as String,
        bars: (feed['rows'] as List<Object?>).map(confirmedFeedBar),
      );
    }),
    inputs: (raw['inputs'] as Map<String, Object?>).cast<String, Object>(),
  );
}

Future<bool> isCancelled(Future<PineResult> result) async {
  try {
    await result;
    return false;
  } on PineCancelled {
    return true;
  }
}

Future<void> main(List<String> args) async {
  final [bridge, home, modules, fixtures] = args;
  final watch = Stopwatch()..start();
  final service = await PineRuntimeService.start(
    bridgePath: bridge,
    pythonHome: home,
    modulesPath: modules,
    workerCount: 2,
    maxQueued: 1,
  );
  final initUs = watch.elapsedMicroseconds;
  // First three frames use two simultaneous isolates and one queued job.
  final names = ['historical', 'replay', 'realtime', 'strategy'];
  final futures = [
    for (final name in names.take(3))
      service.submit(load(fixtures, name)).result,
  ];
  final witnessed = <String, String>{};
  try {
    final early = await Future.wait(futures);
    for (var i = 0; i < early.length; i++) {
      witnessed[names[i]] = early[i].outputSha256;
    }
    check(early.first.drawings.visible.isNotEmpty, 'no actual drawings');
    check(
      early.last.events.any((m) => (m['tick'] as Map)['confirmed'] == false),
      'no unconfirmed realtime updates',
    );
    final strategy = await service.submit(load(fixtures, 'strategy')).result;
    check(
      strategy.events.any((e) => e['strategy'] != null),
      'no strategy records',
    );
    witnessed['strategy'] = strategy.outputSha256;
    final linked = load(fixtures, 'supplemental');
    final multisymbol = await service.submit(linked).result;
    check(multisymbol.events.length == 4, 'supplemental chart lost its rows');
    witnessed['supplemental'] = multisymbol.outputSha256;
    final peerEditor = PinePreviewController(service, linked.script);
    final peerPrefix = await peerEditor.evaluate(
      symbol: linked.symbol,
      timeframe: linked.timeframe,
      supplied: linked.bars,
      mode: PineMode.replay,
      cursorExclusive: 3,
      feeds: linked.feeds,
    );
    witnessed['supplemental_replay_prefix'] = peerPrefix.outputSha256;
    peerEditor.close();
    try {
      await service.submit(load(fixtures, 'compile_error')).result;
      throw StateError('accepted invalid Pine');
    } on PineDiagnostic catch (error) {
      check(
        error.phase == 'compile' && error.line == 3,
        'lost source diagnostic',
      );
    }
    final editorReq = load(fixtures, 'replay');
    final editor = PinePreviewController(service, editorReq.script);
    final replay = await editor.evaluate(
      symbol: editorReq.symbol,
      timeframe: editorReq.timeframe,
      supplied: editorReq.bars,
      mode: PineMode.replay,
      cursorExclusive: 3,
    );
    check(replay.cursor['updates'] == 3, 'replay consumed suffix');
    witnessed['editor_replay_prefix'] = replay.outputSha256;
    final long = load(fixtures, 'cancel_inflight');
    final a = service.submit(long);
    final b = service.submit(long);
    final queued = service.submit(load(fixtures, 'recovery'));
    final aCancelled = isCancelled(a.result);
    final bCancelled = isCancelled(b.result);
    final qCancelled = isCancelled(queued.result);
    var bounded = false;
    try {
      service.submit(load(fixtures, 'recovery'));
    } on StateError {
      bounded = true;
    }
    a.cancel();
    b.cancel();
    queued.cancel();
    check(bounded, 'pool accepted surplus work');
    check(
      (await Future.wait([aCancelled, bCancelled, qCancelled])).every((v) => v),
      'cancelled work published a result',
    );
    final pending = editor.evaluate(
      symbol: long.symbol,
      timeframe: long.timeframe,
      supplied: long.bars,
      mode: PineMode.realtime,
      response: PineResponseMode.summary,
    );
    final stale = isCancelled(pending);
    editor.setSource('//@version=6\nindicator("edited")\nplot(close + 1)');
    check(await stale, 'stale generation published a result');
    final recovery = await service.submit(load(fixtures, 'recovery')).result;
    witnessed['recovery'] = recovery.outputSha256;
    editor.close();
  } finally {
    await service.close();
  }
  await service.close();
  print(
    jsonEncode({
      'digests': witnessed,
      'cancelled': 4,
      'bounded_queue': true,
      'closed_and_drained': true,
      'startup_us': initUs,
      'all_jobs_wall_us': watch.elapsedMicroseconds - initUs,
    }),
  );
}
