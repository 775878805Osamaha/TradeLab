import '../data/secure_record_queue.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import '../pine_runtime/pine_workspace_chart.dart';
import '../widgets/trade_design_system.dart';
import 'ep40_mtf_layout.dart' show ep40AggregateCloses;
import 'preview34_history_jump.dart';
import 'preview34_line_break_panel.dart';
import 'preview34_deep_replay.dart';
import 'preview34_history_target.dart' show preview34HistoryUtcMinute;
import 'preview34_session.dart';
import 'preview34_ui.dart';

const _minute = 60000;
const _pageSize = 128;
// End of the last reviewed period in the shipped public catalog, exclusive.
final _reviewedThrough = DateTime.utc(2026, 12, 13).millisecondsSinceEpoch;
const _symbols = ['BTCUSDT', 'ETHUSDT'];

bool preview34SupportsPublicHistorySymbol(String symbol) =>
    _symbols.contains(symbol);
final _first = DateTime.utc(2017, 8, 17, 4).millisecondsSinceEpoch;
const _ack = {
  'version',
  'generation',
  'ok',
  'cursor',
  'length',
  'running',
  'public_window'
};
final _decimal = RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$');

typedef PreviewPublicArchiveWorkerFactory = Future<Preview34PublicHistoryWorker>
    Function();
typedef _Gap = ({int start, int end, String reason});

/// Only an untrusted request hint: no archive bytes, prices, path or authority.
final class PreviewPublicPendingDownload {
  const PreviewPublicPendingDownload._(
      this.symbol, this.start, this.end, this.token);

  static var _sequence = 0;
  final String symbol, token;
  final int start, end;

  static PreviewPublicPendingDownload? prepare(
          String symbol, int start, int end, int closed) =>
      _checked(symbol, start, end,
          '${DateTime.now().microsecondsSinceEpoch}-${++_sequence}', closed);

  static PreviewPublicPendingDownload? _checked(
      Object? symbol, Object? start, Object? end, Object? token, int closed) {
    if (symbol is! String ||
        !_symbols.contains(symbol) ||
        start is! int ||
        end is! int ||
        start < _first ||
        end > closed ||
        end <= start ||
        end - start > _pageSize * _minute ||
        start % _minute != 0 ||
        end % _minute != 0 ||
        token is! String ||
        !RegExp(r'^[0-9]{1,20}-[0-9]{1,20}$').hasMatch(token)) {
      return null;
    }
    return PreviewPublicPendingDownload._(symbol, start, end, token);
  }

  String encode() => jsonEncode({
        'version': 1,
        'symbol': symbol,
        'start': start,
        'end': end,
        'token': token,
      });

  static PreviewPublicPendingDownload? decode(String? encoded, int closed) {
    if (encoded == null || encoded.length > 220) return null;
    try {
      final raw = jsonDecode(encoded);
      if (raw is! Map<String, Object?> ||
          raw.length != 5 ||
          raw['version'] != 1) return null;
      return _checked(
          raw['symbol'], raw['start'], raw['end'], raw['token'], closed);
    } on FormatException {
      return null;
    }
  }
}

abstract interface class PreviewPublicBookmarkStore {
  Future<String?> read();
  Future<void> save(String bookmark);
  Future<void> clearIf(String bookmark);
}

final class PlatformPublicBookmarkStore implements PreviewPublicBookmarkStore {
  const PlatformPublicBookmarkStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'preview34-public-history-pending-v1';
  Future<T> _ordered<T>(Future<T> Function() call) =>
      SecureRecordQueue.run(_key, call);

  @override
  Future<String?> read() => _ordered(() => _storage.read(key: _key));
  @override
  Future<void> save(String bookmark) =>
      _ordered(() async {
        final now = DateTime.now().millisecondsSinceEpoch ~/ _minute * _minute;
        final prior = await _storage.read(key: _key);
        if (PreviewPublicPendingDownload.decode(bookmark, now) == null ||
            (prior != null && PreviewPublicPendingDownload.decode(prior, now) == null)) {
          throw const FormatException('Unsupported history bookmark');
        }
        if (prior != bookmark) await _storage.write(key: _key, value: bookmark);
      });
  @override
  Future<void> clearIf(String bookmark) => _ordered(() async {
        if (PreviewPublicPendingDownload.decode(bookmark, DateTime.now().millisecondsSinceEpoch) != null &&
            await _storage.read(key: _key) == bookmark)
          await _storage.delete(key: _key);
      });
}

final class PreviewPublicArchivePage {
  PreviewPublicArchivePage._(
      this.symbol, this.start, this.end, this.candles, this.gaps);
  final String symbol;
  final int start, end;
  final List<PineChartCandle> candles;
  final List<_Gap> gaps;
  int get requestedMinutes => (end - start) ~/ _minute;
  int get missingMinutes => requestedMinutes - candles.length;
  bool get canChart => candles.isNotEmpty && gaps.isEmpty;

  static PreviewPublicArchivePage verify(
    Map<String, Object?> requested,
    Map<String, Object?> reply,
  ) {
    Never invalid() => throw const FormatException('Unverified public history');
    if (reply.length != _ack.length ||
        !reply.keys.every(_ack.contains) ||
        reply['version'] != 1 ||
        reply['generation'] != 0 ||
        reply['ok'] != true ||
        reply['running'] != false ||
        reply['cursor'] != null ||
        reply['length'] != null) invalid();
    final raw = reply['public_window'];
    if (raw is! Map<String, Object?> ||
        raw.length != requested.length + 2 ||
        !requested.entries.every((e) => raw[e.key] == e.value)) invalid();
    final rows = raw['rows'];
    final gaps = raw['gaps'];
    final start = requested['start_ms'];
    final end = requested['end_ms'];
    final closed = requested['closed_at_ms'];
    final symbol = requested['symbol'];
    if (requested.length != 7 ||
        requested['provider'] != 'binance' ||
        requested['venue'] != 'spot' ||
        requested['timeframe_ms'] != _minute ||
        symbol is! String ||
        !_symbols.contains(symbol) ||
        rows is! List ||
        gaps is! List ||
        rows.length > _pageSize ||
        gaps.length > _pageSize ||
        start is! int ||
        end is! int ||
        closed is! int ||
        start < _first ||
        start % _minute != 0 ||
        end % _minute != 0 ||
        end <= start ||
        end > closed ||
        end - start > _pageSize * _minute) invalid();
    double price(Object? raw) {
      if (raw is! String || raw.length > 80 || !_decimal.hasMatch(raw))
        invalid();
      final value = double.tryParse(raw);
      if (value == null || !value.isFinite) invalid();
      return value;
    }

    var prior = start;
    final verified = <PineChartCandle>[];
    for (final row in rows) {
      if (row is! List || row.length != 7 || row[0] is! int || row[1] is! int)
        invalid();
      final open = row[0] as int, close = row[1] as int;
      if (open % _minute != 0 ||
          open < prior ||
          close != open + _minute ||
          close > end) invalid();
      final o = price(row[2]),
          h = price(row[3]),
          l = price(row[4]),
          c = price(row[5]),
          v = price(row[6]);
      if (l <= 0 || h < o || h < c || l > o || l > c) invalid();
      final candle = PineChartCandle(
          TradeCandle(o, h, l, c, sourceVolume: v), open, close);
      candle.toPineBar();
      verified.add(candle);
      prior = close;
    }
    prior = start;
    final verifiedGaps = <_Gap>[];
    for (final gap in gaps) {
      if (gap is! List ||
          gap.length != 3 ||
          gap[0] is! int ||
          gap[1] is! int ||
          !const {
            'unreviewed_period',
            'quarantined_period',
            'absent_in_verified_archive'
          }.contains(gap[2])) invalid();
      final left = gap[0] as int, right = gap[1] as int;
      if (left % _minute != 0 ||
          right % _minute != 0 ||
          left < prior ||
          right <= left ||
          right > end) invalid();
      verifiedGaps.add((start: left, end: right, reason: gap[2] as String));
      prior = right;
    }
    // Each requested slot must be represented by exactly one admitted candle
    // or one explicit gap. Never stretch or invent an absent candle.
    var ri = 0, gi = 0, at = start;
    while (at < end) {
      final row = ri < verified.length ? verified[ri] : null;
      final gap = gi < verifiedGaps.length ? verifiedGaps[gi] : null;
      if (row?.openUtcMs == at &&
          (gap == null || gap.start >= row!.closeUtcMs)) {
        at = row!.closeUtcMs;
        ri++;
      } else if (gap?.start == at &&
          (row == null || row.openUtcMs >= gap!.end)) {
        at = gap!.end;
        gi++;
      } else {
        invalid();
      }
    }
    if (ri != verified.length || gi != verifiedGaps.length) invalid();
    return PreviewPublicArchivePage._(symbol, start, end,
        List.unmodifiable(verified), List.unmodifiable(verifiedGaps));
  }
}

Future<void> showPreview34PublicHistory(
  BuildContext context, {
  required PreviewPublicArchiveWorkerFactory openWorker,
  String initialSymbol = 'BTCUSDT',
}) =>
    Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        fullscreenDialog: true,
        pageBuilder: (_, __, ___) => Preview34PublicHistoryPane(
          openWorker: openWorker,
          initialSymbol: initialSymbol,
          bookmarks: const PlatformPublicBookmarkStore(),
        ),
      ),
    );

/// Price-only Replay over the reviewed archive. It cannot authenticate a
/// private script, restore a strategy checkpoint, or read past its cursor.
final class PreviewPublicArchiveReplay
    implements Preview34BoundedDeepReplayDriver {
  PreviewPublicArchiveReplay(
      this.symbol, this.sealedThroughMs, this.openWorker);
  final String symbol;
  final PreviewPublicArchiveWorkerFactory openWorker;
  @override
  final int sealedThroughMs;
  @override
  int get firstOpenUtcMs => _first;
  @override
  int get durationMs => _minute;
  @override
  String get interval => '1m';
  @override
  String get seriesIdentity => 'BINANCE:$symbol · $interval';
  Preview34PublicHistoryWorker? _worker;
  Future<void>? _retiring;
  List<PineChartCandle> _verifiedPrefix = const [];
  var _epoch = 0;
  var _busy = false, _closed = false;

  Future<void> _disposeWorker(Preview34PublicHistoryWorker? worker) async {
    try {
      await worker?.dispose();
    } on Object {
      // The retired worker can never contribute another frame.
    }
  }

  Future<void> _retireWorker() {
    final retiring = _retiring;
    if (retiring != null) return retiring;
    final worker = _worker;
    _worker = null;
    return _retiring = _disposeWorker(worker);
  }

  bool _sameClosedCandle(PineChartCandle prior, PineChartCandle supplied) {
    final a = prior.candle, b = supplied.candle;
    return prior.openUtcMs == supplied.openUtcMs &&
        prior.closeUtcMs == supplied.closeUtcMs &&
        a.open == b.open &&
        a.high == b.high &&
        a.low == b.low &&
        a.close == b.close &&
        a.sourceVolume == b.sourceVolume;
  }

  @override
  Future<List<PineChartCandle>> read(int closeUtcMs) async {
    if (_busy ||
        _closed ||
        !_symbols.contains(symbol) ||
        closeUtcMs <= _first ||
        closeUtcMs > sealedThroughMs ||
        closeUtcMs > _reviewedThrough ||
        closeUtcMs % _minute != 0) {
      throw const FormatException('Causal archive cursor unavailable');
    }
    final stamp = ++_epoch;
    _busy = true;
    try {
      final worker = _worker ?? await openWorker();
      if (_closed || stamp != _epoch) {
        await _disposeWorker(worker);
        throw const FormatException('Archive seek retired');
      }
      _worker = worker;
      final fullStart = (closeUtcMs - _pageSize * _minute)
          .clamp(_first, closeUtcMs - _minute);
      final previous = _verifiedPrefix;
      // Only a single forward step within this verified worker lease reuses a
      // prefix. Re-read the last closed candle with the new one, never future
      // slots. Date jumps, retries and rewinds require a fresh full window.
      final advance = previous.isNotEmpty &&
          previous.last.closeUtcMs + _minute == closeUtcMs;
      final request = <String, Object?>{
        'provider': 'binance',
        'venue': 'spot',
        'symbol': symbol,
        'timeframe_ms': _minute,
        'start_ms': advance ? previous.last.openUtcMs : fullStart,
        'end_ms': closeUtcMs,
        'closed_at_ms': closeUtcMs,
      };
      final response = await worker.publicHistoryWindow(request);
      if (_closed || stamp != _epoch) {
        throw const FormatException('Archive seek retired');
      }
      final page = PreviewPublicArchivePage.verify(request, response);
      if (page.gaps.isNotEmpty) {
        throw const FormatException('Gapped archive frame');
      }
      final List<PineChartCandle> rows;
      if (advance) {
        if (page.candles.length != 2 ||
            !_sameClosedCandle(previous.last, page.candles.first)) {
          throw const FormatException(
              'Archive continuation changed its anchor');
        }
        rows = [
          for (final row in previous)
            if (row.openUtcMs >= fullStart) row,
          page.candles.last,
        ];
      } else {
        rows = page.candles;
      }
      return _verifiedPrefix = verifyPreview34DeepReplayPage(rows,
          closeUtcMs: closeUtcMs,
          durationMs: _minute,
          sealedThroughMs: sealedThroughMs);
    } on Object {
      _verifiedPrefix = const [];
      await _retireWorker();
      rethrow;
    } finally {
      _retiring = null;
      _busy = false;
    }
  }

  @override
  void cancel() {
    if (!_busy || _retiring != null) return;
    _epoch++;
    _verifiedPrefix = const [];
    unawaited(_retireWorker());
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _verifiedPrefix = const [];
    if (_busy) {
      cancel();
    } else {
      unawaited(_retireWorker());
    }
  }
}

final class Preview34PublicHistoryPane extends StatefulWidget {
  const Preview34PublicHistoryPane({
    super.key,
    required this.openWorker,
    this.initialSymbol = 'BTCUSDT',
    this.clock,
    this.bookmarks,
  });

  final PreviewPublicArchiveWorkerFactory openWorker;
  final String initialSymbol;
  final DateTime Function()? clock;
  final PreviewPublicBookmarkStore? bookmarks;

  @override
  State<Preview34PublicHistoryPane> createState() =>
      _Preview34PublicHistoryPaneState();
}

enum _HistoryFailure { unavailable, busy, rejected }

final class _Download {
  bool cancelled = false;
  bool discardBookmark = false;
  Future<void>? retirement;
}

class _Preview34PublicHistoryPaneState
    extends State<Preview34PublicHistoryPane> {
  late String _symbol;
  Preview34PublicHistoryWorker? _worker;
  // One verified window at most, owned by this pane, never serialized.
  PreviewPublicArchivePage? _page;
  PreviewPublicArchivePage? get _selectedPage {
    final page = _page;
    return page?.symbol == _symbol && page!.end <= _closed ? page : null;
  }

  _Download? _active;
  PreviewPublicPendingDownload? _pending;
  int _bookmarkEpoch = 0;
  bool _bookmarkUnavailable = false;
  _HistoryFailure? _failure;
  var _choosing = false;

  int get _closed =>
      (widget.clock ?? DateTime.now)().millisecondsSinceEpoch ~/
      _minute *
      _minute;

  @override
  void initState() {
    super.initState();
    _symbol = _symbols.contains(widget.initialSymbol)
        ? widget.initialSymbol
        : _symbols.first;
    final store = widget.bookmarks;
    if (store != null) unawaited(_restoreBookmark(store));
  }

  Future<void> _restoreBookmark(PreviewPublicBookmarkStore store) async {
    final epoch = ++_bookmarkEpoch;
    try {
      final raw = await store.read();
      final hint = PreviewPublicPendingDownload.decode(raw, _closed);
      if (mounted && _bookmarkEpoch == epoch) {
        setState(() {
          _pending = hint;
          _bookmarkUnavailable = raw != null && hint == null;
        });
      }
    } on Object {
      if (mounted && _bookmarkEpoch == epoch) {
        setState(() => _bookmarkUnavailable = true);
      }
    }
  }

  Future<void> _clearBookmark(PreviewPublicPendingDownload hint) async {
    final epoch = ++_bookmarkEpoch;
    final store = widget.bookmarks;
    try {
      if (store != null && !_bookmarkUnavailable) {
        await store.clearIf(hint.encode());
      }
    } on Object {
      // Do not show a successful discard when storage threw. A retained
      // hint only ever enables a fresh verification request.
      if (mounted && epoch == _bookmarkEpoch) {
        setState(() => _bookmarkUnavailable = true);
      }
      return;
    }
    if (mounted && epoch == _bookmarkEpoch && identical(_pending, hint)) {
      setState(() => _pending = null);
    }
  }

  Future<void> _resume() async {
    final hint = _pending;
    if (hint == null || _active != null || _choosing || hint.end > _closed)
      return;
    setState(() => _symbol = hint.symbol);
    await _load(hint.start, hint.end, resume: hint);
  }

  Future<void> _close(Preview34PublicHistoryWorker? worker) async {
    try {
      await worker?.dispose();
    } on Object {
      // Never expose native messages or permit reuse of a failed worker.
    }
  }

  Future<void> _retireDownloadWorker(_Download task) {
    final retiring = task.retirement;
    if (retiring != null) return retiring;
    final worker = _worker;
    _worker = null;
    return task.retirement = _close(worker);
  }

  Future<void> _cancel() async {
    final active = _active;
    if (active == null || active.cancelled) return;
    setState(() {
      active.cancelled = true;
      active.discardBookmark = true;
    });
    // Do not clear busy until the pending call has unwound.
    await _retireDownloadWorker(active);
  }

  @override
  void dispose() {
    final task = _active;
    if (task != null) {
      task.cancelled = true;
      unawaited(_retireDownloadWorker(task));
    } else {
      final worker = _worker;
      _worker = null;
      unawaited(_close(worker));
    }
    _page = null;
    super.dispose();
  }

  Future<void> _load(int start, int end,
      {PreviewPublicPendingDownload? resume}) async {
    final closed = _closed;
    if (_active != null || start < _first || end > closed || end <= start)
      return;
    final symbol = _symbol;
    final retained = _selectedPage;
    // A bookmark is never evidence; explicit Resume always goes to the
    // verifier. Only a complete, same-scope page may skip a repeated read.
    if (resume == null &&
        retained != null &&
        retained.canChart &&
        retained.start == start &&
        retained.end == end) {
      if (_failure != null) setState(() => _failure = null);
      return;
    }
    final task = _Download();
    final hint = resume ??
        PreviewPublicPendingDownload.prepare(symbol, start, end, closed);
    if (hint == null ||
        hint.symbol != symbol ||
        hint.start != start ||
        hint.end != end) return;
    _bookmarkEpoch++;
    setState(() {
      _failure = null;
      _active = task;
      _pending = hint;
    });
    final request = <String, Object?>{
      'provider': 'binance',
      'venue': 'spot',
      'symbol': symbol,
      'timeframe_ms': _minute,
      'start_ms': start,
      'end_ms': end,
      'closed_at_ms': closed,
    };
    var verifying = false;
    try {
      try {
        if (!_bookmarkUnavailable) await widget.bookmarks?.save(hint.encode());
      } on Object {
        if (mounted) setState(() => _bookmarkUnavailable = true);
      }
      if (!mounted || task.cancelled) return;
      final worker = _worker ?? await widget.openWorker();
      if (!mounted || task.cancelled) {
        await _close(worker);
        return;
      }
      _worker = worker;
      final result = await worker.publicHistoryWindow(request);
      if (!mounted || task.cancelled) return;
      final issue = result['error'];
      if (result['ok'] == false &&
          result['version'] == 1 &&
          result['generation'] == 0 &&
          issue is Map &&
          issue['type'] == 'PublicHistoryUnavailable') {
        final failure = issue['message'] == 'busy'
            ? _HistoryFailure.busy
            : _HistoryFailure.unavailable;
        await _retireDownloadWorker(task);
        if (mounted && !task.cancelled) setState(() => _failure = failure);
        return;
      }
      verifying = true;
      final page = PreviewPublicArchivePage.verify(request, result);
      await _clearBookmark(hint);
      if (mounted && !task.cancelled) setState(() => _page = page);
    } on Object {
      await _retireDownloadWorker(task);
      if (mounted && !task.cancelled) {
        setState(() => _failure =
            verifying ? _HistoryFailure.rejected : _HistoryFailure.unavailable);
      }
    } finally {
      if (task.discardBookmark) await _clearBookmark(hint);
      if (task.cancelled) await _retireDownloadWorker(task);
      if (mounted) setState(() => _active = null);
    }
  }

  Future<void> _loadLatestReviewed() async {
    if (_choosing || _active != null) return;
    final end = _closed < _reviewedThrough ? _closed : _reviewedThrough;
    if (end <= _first) return;
    final start = (end - _pageSize * _minute).clamp(_first, end - _minute);
    await _load(start, end);
  }

  Future<void> _pick() async {
    if (_active != null || _choosing) return;
    _choosing = true;
    try {
      final page = _selectedPage;
      final target = await showPreview34HistoryJump(
        context,
        interval: '1m',
        firstOpenUtcMs: _first,
        initialOpenUtcMs: page == null ? _first : page.end - _minute,
        clock: widget.clock,
      );
      if (!mounted || target == null) return;
      final end = target.closeUtcMs;
      final start = (end - _pageSize * _minute).clamp(_first, end - _minute);
      await _load(start, end);
    } finally {
      _choosing = false;
    }
  }

  Future<void> _openVerifiedChart(PreviewPublicArchivePage page) async {
    if (_active != null ||
        _choosing ||
        !identical(_selectedPage, page) ||
        page.symbol != _symbol ||
        !page.canChart) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _VerifiedArchiveChart(page)),
    );
  }

  Future<void> _openReplay() async {
    if (_active != null || _choosing) return;
    final task = _Download();
    final worker = _worker;
    _worker = null;
    setState(() => _active = task);
    await _close(worker);
    if (!mounted) return;
    setState(() => _active = null);
    if (task.cancelled) return;
    final cutoff = _closed < _reviewedThrough ? _closed : _reviewedThrough;
    final driver =
        PreviewPublicArchiveReplay(_symbol, cutoff, widget.openWorker);
    await Navigator.of(context).push<void>(PageRouteBuilder<void>(
      pageBuilder: (page, _, __) => Scaffold(
          body: SafeArea(
        child: Preview34DeepReplayPane(
            driver: driver, onExit: () => Navigator.of(page).pop()),
      )),
    ));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final palette = PreviewPalette.of(context);
    final page = _selectedPage;
    final busy = _active != null;
    final reviewedEnd = _closed < _reviewedThrough ? _closed : _reviewedThrough;
    final canPrevious = !busy && page != null && page.start > _first;
    final canNext = !busy && page != null && page.end < _closed;
    String when(int ms) => '\u2066${preview34HistoryUtcMinute(ms)} UTC\u2069';
    String reason(String raw) => switch (raw) {
          'quarantined_period' => l('فترة معزولة', 'Quarantined period'),
          'absent_in_verified_archive' =>
            l('شموع غائبة من المصدر الموثّق', 'Absent from verified archive'),
          _ => l('فترة غير مدققة', 'Unreviewed period'),
        };
    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
          child: Column(children: [
        PreviewChromeBar(
          title: l('تنزيل تاريخ Binance', 'Binance history downloads'),
          allowTwoTitleLines: true,
          actions: [
            PreviewAction(
              label: l('رجوع', 'Back'),
              icon: Icons.arrow_back,
              onPressed: () => Navigator.of(context).maybePop(),
            )
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            for (final symbol in _symbols)
              Expanded(
                  child: PreviewAction(
                key: ValueKey('public-history-$symbol'),
                label: symbol,
                showLabel: true,
                flatSelection: true,
                selected: _symbol == symbol,
                onPressed: busy
                    ? null
                    : () {
                        if (_symbol != symbol) {
                          setState(() {
                            _symbol = symbol;
                            _failure = null;
                          });
                        }
                      },
              )),
            PreviewAction(
              key: const Key('public-history-date'),
              label: l('اختر تاريخ UTC', 'Choose UTC date'),
              icon: Icons.calendar_today_outlined,
              onPressed: busy ? null : _pick,
            ),
          ]),
        ),
        Expanded(
            child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
          children: [
            if (page == null)
              WorkbenchSurface(
                key: const Key('public-history-source'),
                highlight: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        l('مدير البيانات التاريخية', 'Historical Data Manager'),
                        style: Theme.of(context).textTheme.titleMedium),
                    Text('Binance Spot · $_symbol · 1m',
                        textDirection: TextDirection.ltr),
                    const SizedBox(height: 6),
                    Text(l(
                      'أرشيف الشموع المغلقة. لا يعرض أسعارًا مباشرة ولا يدعم أرشيف الاستراتيجيات.',
                      'Closed candle archive. Not a live quote or strategy archive.',
                    )),
                    const SizedBox(height: 6),
                    PreviewAction(
                      key: const Key('public-history-latest-reviewed'),
                      icon: Icons.history,
                      label: l('أحدث نافذة مدققة', 'Latest reviewed window'),
                      showLabel: true,
                      onPressed: busy || reviewedEnd <= _first
                          ? null
                          : _loadLatestReviewed,
                    ),
                  ],
                ),
              )
            else
              Text(l(
                'Binance Spot · دقيقة واحدة · تنزيل عند الطلب، وليس سعرًا مباشرًا أو أرشيف استراتيجيات.',
                'Binance Spot · 1 minute · Download on demand, not live or a strategy archive.',
              )),
            if (_bookmarkUnavailable && !busy && widget.bookmarks != null)
              TextButton.icon(
                key: const Key('public-history-retry-bookmark'),
                icon: const Icon(Icons.sync_problem),
                label: Text(l('تعذّر تأكيد حفظ طلب الاستئناف. أعد قراءة السجل',
                    'Resume state unavailable. Check saved request again')),
                onPressed: () => _restoreBookmark(widget.bookmarks!),
              ),
            if (_pending case final pending? when !busy && !_bookmarkUnavailable)
              PreviewRow(
                key: const Key('public-history-resume'),
                title: _failure != null && pending.symbol == _symbol
                    ? l('إعادة محاولة الطلب نفسه', 'Retry the same request')
                    : l('متابعة طلب تنزيل محفوظ', 'Resume saved download'),
                subtitle:
                    '${pending.symbol} · ${when(pending.start)}\n${when(pending.end)}',
                onTap: _resume,
                trailing: PreviewAction(
                  label: l('تجاهل الطلب المحفوظ', 'Forget saved download'),
                  icon: Icons.close,
                  onPressed: () => unawaited(_clearBookmark(pending)),
                ),
              ),
            PreviewRow(
              key: const Key('public-history-replay'),
              title: l('Replay من الأرشيف', 'Replay the archive'),
              subtitle: l('الشموع المغلقة فقط، دون استراتيجيات',
                  'Closed candles only, without strategies'),
              onTap: busy ? null : _openReplay,
            ),
            if (busy)
              Semantics(
                  liveRegion: true,
                  child: PreviewRow(
                    key: const Key('public-history-loading'),
                    title: _active!.cancelled
                        ? l('جارٍ إيقاف التنزيل…', 'Stopping the download…')
                        : l('جارٍ تنزيل الأرشيف والتحقق منه…',
                            'Downloading and verifying the archive…'),
                  )),
            if (_failure case final failure?)
              Semantics(
                liveRegion: true,
                child: PreviewRow(
                  key: const Key('public-history-error'),
                  title: switch (failure) {
                    _HistoryFailure.unavailable => l(
                        'تعذّر جلب نافذة Binance من الأرشيف المدقق.',
                        'Could not retrieve the Binance window from the reviewed archive.'),
                    _HistoryFailure.busy => l(
                        'الأرشيف مشغول بطلب آخر. أعد المحاولة.',
                        'Another archive request is active. Try again.'),
                    _HistoryFailure.rejected => l(
                        'رُفضت نافذة Binance لعدم اجتياز التحقق.',
                        'The Binance window failed verification.'),
                  },
                  subtitle: page == null
                      ? l('لم تُعرض بيانات بديلة.', 'No fallback data shown.')
                      : l('المعروض هو آخر نافذة موثّقة، وليس نتيجة الطلب الفاشل.',
                          'Showing the last verified window, not the failed request.'),
                ),
              ),
            if (page != null) ...[
              _ArchiveBounds(
                key: const Key('public-history-coverage'),
                title: l('شموع مغلقة موثّقة: ${page.candles.length}',
                    'Verified closed candles: ${page.candles.length}'),
                caption: l(
                    '${page.symbol} · ${page.requestedMinutes} دقيقة مطلوبة',
                    '${page.symbol} · ${page.requestedMinutes} requested minutes'),
                startLabel: l('بداية الطلب', 'Requested start'),
                endLabel:
                    l('نهاية الطلب (غير مشمولة)', 'Requested end (exclusive)'),
                start: page.start,
                end: page.end,
              ),
              if (page.candles.isNotEmpty)
                _ArchiveBounds(
                  key: const Key('public-history-verified-bounds'),
                  title: l('حدود الشموع الموثّقة', 'Verified candle bounds'),
                  startLabel: l('أول افتتاح موثّق', 'First verified open'),
                  endLabel: l('آخر إغلاق موثّق', 'Last verified close'),
                  start: page.candles.first.openUtcMs,
                  end: page.candles.last.closeUtcMs,
                ),
              if (page.canChart) ...[
                PreviewRow(
                  key: const Key('public-history-open-verified-chart'),
                  title: l('افتح الشارت الموثّق', 'Open verified chart'),
                  subtitle: l(
                      'نافذة الأرشيف الحالية فقط', 'This archive window only'),
                  onTap: busy ? null : () => _openVerifiedChart(page),
                ),
                SizedBox(
                    height: 270,
                    child: PineWorkspaceChart(
                      key: ValueKey((page.symbol, page.start, page.end)),
                      lanes: const [],
                      historicalCandles: page.candles,
                      fillAvailableSpace: true,
                      navigationWitness: true,
                    )),
              ] else if (page.gaps.isNotEmpty) ...[
                PreviewSectionLabel(l('فجوات الأرشيف', 'Archive gaps')),
                PreviewRow(
                  key: const Key('public-history-missing-minutes'),
                  title: l('دقائق بلا شموع موثّقة: ${page.missingMinutes}',
                      'Minutes without verified candles: ${page.missingMinutes}'),
                  subtitle: l('الشارت غير متاح لهذه النافذة المتقطعة.',
                      'Chart unavailable for this gapped window.'),
                ),
                for (final gap in page.gaps)
                  PreviewRow(
                      title: reason(gap.reason),
                      subtitle: '${when(gap.start)}\n${when(gap.end)}'),
              ],
              PreviewAction(
                key: const Key('public-history-latest-reviewed'),
                icon: Icons.history,
                label: l('أحدث نافذة مدققة', 'Latest reviewed window'),
                showLabel: true,
                onPressed:
                    busy || reviewedEnd <= _first ? null : _loadLatestReviewed,
              ),
            ],
          ],
        )),
        Row(children: [
          Expanded(
              child: PreviewAction(
            key: const Key('public-history-previous'),
            label: l('السابق', 'Previous'),
            showLabel: true,
            onPressed: canPrevious
                ? () => unawaited(_load(
                      (page.start - _pageSize * _minute)
                          .clamp(_first, page.start - _minute),
                      page.start,
                    ))
                : null,
          )),
          if (busy)
            PreviewAction(
              key: const Key('public-history-cancel'),
              label: l('إلغاء', 'Cancel'),
              showLabel: true,
              onPressed: _active!.cancelled ? null : _cancel,
            ),
          Expanded(
              child: PreviewAction(
            key: const Key('public-history-next'),
            label: l('التالي', 'Next'),
            showLabel: true,
            onPressed: canNext
                ? () => unawaited(_load(
                      page.end,
                      (page.end + _pageSize * _minute)
                          .clamp(page.end + _minute, _closed),
                    ))
                : null,
          )),
        ]),
      ])),
    );
  }
}

class _ArchiveBounds extends StatelessWidget {
  const _ArchiveBounds({
    super.key,
    required this.title,
    this.caption,
    required this.startLabel,
    required this.endLabel,
    required this.start,
    required this.end,
  });

  final String title, startLabel, endLabel;
  final String? caption;
  final int start, end;

  @override
  Widget build(BuildContext context) {
    final p = PreviewPalette.of(context);
    return DecoratedBox(
      decoration:
          BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title,
                style: TextStyle(
                    color: p.ink, fontSize: 15, fontWeight: FontWeight.w600)),
            if (caption case final text?)
              Text(text, style: TextStyle(color: p.muted, fontSize: 12)),
            for (final (label, ms) in [
              (startLabel, start),
              (endLabel, end)
            ]) ...[
              const SizedBox(height: 5),
              Text(label, style: TextStyle(color: p.muted, fontSize: 12)),
              Text('${preview34HistoryUtcMinute(ms)} UTC',
                  textDirection: TextDirection.ltr,
                  textAlign: Directionality.of(context) == TextDirection.rtl
                      ? TextAlign.right
                      : TextAlign.left,
                  style: TextStyle(color: p.ink, fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Exact in-memory page already verified by the worker. Opening it performs
/// no fetch and does not replace the tab's current market/interval.
class _VerifiedArchiveChart extends StatefulWidget {
  const _VerifiedArchiveChart(this.page);
  final PreviewPublicArchivePage page;
  @override
  State<_VerifiedArchiveChart> createState() => _VerifiedChartState();
}

class _VerifiedChartState extends State<_VerifiedArchiveChart> {
  PreviewPublicArchivePage get page => widget.page;
  int _minutes = 1;
  late final _series = <int, List<PineChartCandle>>{
    1: page.candles,
    for (final width in [3, 5, 15])
      width: ep40AggregateCloses(page.candles, 1, width),
  }..removeWhere((_, bars) => bars.isEmpty);
  List<PineChartCandle> get _rows => _series[_minutes]!;

  Future<void> _chooseEventChart(BuildContext context) async {
    if (!page.canChart || _rows.length < 2) return;
    final kind = await showPreviewPanel<Preview34HistoricalEventKind>(
      context,
      previewLabel(context, 'نوع شارت الأرشيف', 'Archive chart type'),
      Builder(builder: (menu) {
        String l(String ar, String en) => previewLabel(menu, ar, en);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PreviewRow(
              title: l('الشموع الأصلية', 'Original candles'),
              subtitle: l('الشارت الحالي', 'Current chart'),
              onTap: () => Navigator.of(menu).pop(),
            ),
            for (final (kind, ar, en) in const [
              (
                Preview34HistoricalEventKind.lineBreak,
                'كسر الخط',
                'Line Break'
              ),
              (Preview34HistoricalEventKind.kagi, 'كاغي', 'Kagi'),
              (
                Preview34HistoricalEventKind.pointAndFigure,
                'النقطة والشكل',
                'Point & Figure'
              ),
            ])
              PreviewRow(
                key: Key('public-history-event-${kind.name}'),
                title: l(ar, en),
                subtitle: l('الإغلاقات المؤكدة من هذه النافذة فقط',
                    'Confirmed closes from this window only'),
                onTap: () => Navigator.of(menu).pop(kind),
              ),
          ],
        );
      }),
      fitContent: true,
    );
    if (!context.mounted || kind == null) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Preview34HistoricalEventRoute(
        symbol: 'BINANCE:${page.symbol}',
        interval: '${_minutes}m',
        source: _rows,
        kind: kind,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final p = PreviewPalette.of(context);
    String when(int ms) => '${preview34HistoryUtcMinute(ms)} UTC';
    final identity = 'BINANCE:${page.symbol} · ${_minutes}m';
    final excluded = page.candles.length - _rows.length * _minutes;
    return Scaffold(
      key: const Key('public-history-verified-chart-route'),
      backgroundColor: p.surface,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PreviewChromeBar(
              title: l('شارت الأرشيف الموثّق', 'Verified archive chart'),
              allowTwoTitleLines: true,
              actions: [
                if (_rows.length >= 2)
                  PreviewAction(
                    key: const Key('public-history-verified-chart-type'),
                    label: l('نوع شارت الأرشيف', 'Archive chart type'),
                    icon: Icons.candlestick_chart,
                    onPressed: () => _chooseEventChart(context),
                  ),
                PreviewAction(
                  key: const Key('public-history-verified-chart-back'),
                  label: l('رجوع إلى سجل التنزيل', 'Back to downloads'),
                  icon: Icons.arrow_back,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(child: Text(identity,
                        key: const Key('public-history-verified-chart-identity'),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(color: p.ink, fontSize: 16,
                            fontWeight: FontWeight.w700))),
                    if (_series.length > 1)
                      DropdownButton<int>(
                        key: const Key('archive-timeframe'),
                        isDense: true,
                        value: _minutes,
                        items: [
                          for (final width in _series.keys)
                            DropdownMenuItem<int>(
                              value: width,
                              child: Text('${width}m', textDirection: TextDirection.ltr),
                            ),
                        ],
                        onChanged: (width) {
                          if (width != null && width != _minutes) {
                            setState(() => _minutes = width);
                          }
                        },
                      ),
                  ]),
                  Text(
                    '${when(_rows.first.openUtcMs)}\n${when(_rows.last.closeUtcMs)}',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(color: p.muted, fontSize: 12),
                  ),
                  if (excluded > 0)
                    Text(l('دقائق مستبعدة عند حدود الفترة · $excluded',
                        'Boundary minutes excluded · $excluded'),
                        key: const Key('archive-partial-buckets')),
                  Text(
                      l('شموع مغلقة من الأرشيف فقط؛ لا يوجد بث مباشر.',
                          'Closed archive candles only; no live feed.'),
                      style: TextStyle(color: p.muted, fontSize: 12)),
                ],
              ),
            ),
            Expanded(
              child: PineWorkspaceChart(
                key: ValueKey(identity),
                lanes: const [],
                historicalCandles: _rows,
                fillAvailableSpace: true,
                navigationWitness: true,
                fullWitnessLabel: identity,
                verifiedTradedVolume: true,
                tradedVolumeIntervalMs: _minutes * Duration.millisecondsPerMinute,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
