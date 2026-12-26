import '../data/secure_record_queue.dart';
import 'preview_ctrader_foreground.dart';
import 'preview_ctrader_pending_return.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../data/market_api.dart';
import '../data/tradelab_data.dart';
import '../pine_runtime/pine_chart_adapter.dart';
import 'preview34_closed_candles.dart'
    show preview34ClosedCandleLimit, preview34HistoryPageSize;
import 'preview_fixture.dart';
import 'preview_owner_chart_cache.dart';

enum PreviewCTraderConnectionBlock {
  appLinkUnverified,
  ownerGateUnavailable,
  ownerGateNotFound,
}

enum Preview34CTraderPhase {
  unavailable,
  disconnected,
  checking,
  authorizing,
  selecting,
  ready,
  rejected,
}

enum PreviewCTraderPendingCancellation { idle, clearing, failed }

typedef Preview34CTraderAccount = ({String broker, bool live, String accountSuffix});
enum PreviewCTraderSnapshotResult { idle, requesting, accepted, stale, expired, unavailable }

enum PreviewCTraderSync { idle, checking, catalogReady, historyReady, sessionUnverified, failed }

const _prefix = '/auth/ctrader/preview34';
const _returnPath = '/tradelab-preview34/ctrader-return';
const _protocol = 'tradelab.preview34.ctrader.v1';
const _sessionMaximum = Duration(
  hours: 1,
); // Maximum in-app lease, not a refresh token.
const _verifiedLinkChannel = MethodChannel('tradelab.preview.ctraderLink');
final _tokenShape = RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$');
final _hostname = RegExp(r'^(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]+$');

bool _sealed(Object? value) =>
    value is String && value.length <= 6144 && _tokenShape.hasMatch(value);

Uri? _dedicatedOrigin(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host == 'tradelab-vercel-gateway.vercel.app' ||
      !_hostname.hasMatch(uri.host) ||
      uri.path.isNotEmpty ||
      uri.hasPort ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.userInfo.isNotEmpty ||
      uri.origin != value) {
    return null;
  }
  return uri;
}

const _ownerTicketRoute = '/v1/owner-read/ticket';
typedef _OwnerCatalogRow = ({int id, String? category, String? assetClass});
final _unsafeBrokerLabel = RegExp(
  r'[\x00-\x1F\x7F-\x9F\u200E-\u200F\u202A-\u202E\u2066-\u2069]',
);
bool _validBrokerLabel(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= 80 &&
    value.trim() == value &&
    !_unsafeBrokerLabel.hasMatch(value);

const _ownerSymbolsRoute = '/v1/owner-read/symbols';
const _ownerHistoryRoute = '/v1/owner-read/history';
const _ownerSessionRoute = '/v1/owner-read/session';
const _ownerSnapshotRoute = '/v1/owner-read/snapshot';
const _ownerRevokeRoute = '$_ownerSessionRoute/revoke';
const _ownerRedeemRoute = '$_prefix/data-redeem';
const _ownerStartRoute = '$_prefix/data-start';
const _ownerConnectRoute = '$_prefix/owner-connect';
const _ownerConnectReadiness = '$_ownerConnectRoute/readiness';
const _ownerConnectProtocol = 'tradelab.ctrader.owner-connect.v1';
final _ownerOpaque = RegExp(r'^[A-Za-z0-9_-]{43}$');
final _ownerInvitation = RegExp(
  r'^invite=([A-Za-z0-9_-]{43})&challenge=([A-Za-z0-9_-]{43})$',
);
const _ownerQuoteOrigin = 'https://tradelab-ctrader-preview-ro.vercel.app';
const previewCTraderOwnerQuotes = bool.fromEnvironment(
  'TRADELAB_PREVIEW_CTRADER_OWNER_QUOTES',
);

/// Prevent leaking app or account material to any auxiliary or redirected
/// origin. This scope has no mutation endpoints, including for live accounts.
final class _PinnedPreviewMarketClient extends http.BaseClient {
  _PinnedPreviewMarketClient(this.origin, this.inner, this.ownerData);
  final Uri origin;
  final http.Client inner;
  final bool ownerData;
  static const _readRoutes = {
    '$_prefix/readiness',
    '/v1/accounts',
    '/v1/symbols',
    '/v1/candles',
  };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url;
    if (url.scheme != 'https' ||
        url.origin != origin.origin ||
        url.userInfo.isNotEmpty ||
        url.hasFragment ||
        !(ownerData &&
                request.method == 'GET' &&
                url.path == _ownerHistoryRoute &&
                url.queryParametersAll.length == 4 &&
                const {'symbol', 'period', 'from', 'to'}.every(
                  (key) => url.queryParametersAll[key]?.length == 1,
                ) ||
            ownerData &&
                (request.method == 'GET' &&
                        url.path == _ownerSymbolsRoute &&
                        (!url.hasQuery || url.query == 'taxonomy=1') ||
                    request.method == 'GET' &&
                        const {_ownerSessionRoute, _ownerConnectReadiness}
                            .contains(url.path) && !url.hasQuery ||
                    request.method == 'GET' &&
                        url.path == _ownerSnapshotRoute &&
                        url.queryParametersAll.length == 1 &&
                        url.queryParametersAll['symbol']?.length == 1 ||
                    request.method == 'POST' &&
                        const {_ownerRedeemRoute, _ownerRevokeRoute}.contains(url.path) &&
                        !url.hasQuery) ||
            !ownerData &&
                request.method == 'GET' &&
                _readRoutes.contains(url.path) ||
            request.method == 'POST' &&
                (!ownerData && url.path == '$_prefix/redeem' ||
                    (previewCTraderOwnerQuotes || ownerData) &&
                        origin.origin == _ownerQuoteOrigin &&
                        url.path == _ownerTicketRoute &&
                        !url.hasQuery))) {
      throw const FormatException('Unapproved Preview cTrader route');
    }
    request.followRedirects = false;
    final response = await inner.send(request);
    if (response.headers.containsKey('x-tradelab-session') ||
        response.statusCode >= 300 && response.statusCode < 400) {
      // Never follow redirects or production refresh-token behavior.
      await response.stream.listen((_) {}).cancel();
      throw const FormatException('Unexpected Preview cTrader response');
    }
    // Readiness is a five-field discovery record, not broker data. Enforce
    // the smaller bound while streaming, before buffering or JSON decoding.
    final limit = url.path == _ownerConnectReadiness ? 1024 : 1024 * 1024;
    if ((response.contentLength ?? 0) > limit) {
      await response.stream.listen((_) {}).cancel();
      throw const FormatException('Preview cTrader response too large');
    }
    var bytes = 0;
    final bounded = response.stream.map((chunk) {
      bytes += chunk.length;
      if (bytes > limit) {
        throw const FormatException('Preview response too large');
      }
      return chunk;
    });
    return http.StreamedResponse(
      bounded,
      response.statusCode,
      headers: response.headers,
      contentLength: response.contentLength,
      request: request,
    );
  }

  @override
  void close() => inner.close();
}

/// No production token sharing, persistence or refresh. Configuration is a
/// build input, not a server URL supplied by a user or an incoming link.
final class Preview34CTrader extends ChangeNotifier {
  Preview34CTrader({
    required String dedicatedOrigin,
    required Future<bool> Function(String host) verifiedAppLink,
    required Future<bool> Function(Uri url) launch,
    http.Client? client,
    DateTime Function()? clock,
    bool ownerData = false,
    bool ownerSelfService = false,
    bool autoSync = false,
    PreviewOwnerChartCache? chartCache,
    PreviewCTraderPendingReturnStore? pendingReturnStore,
  })  : _origin = ownerData && dedicatedOrigin != _ownerQuoteOrigin
            ? null
            : _dedicatedOrigin(dedicatedOrigin),
        _ownerData = ownerData && dedicatedOrigin == _ownerQuoteOrigin,
        _ownerSelfService = ownerData && ownerSelfService,
        _chartCache = chartCache,
        _autoSync = autoSync,
        _pendingStore = pendingReturnStore,
        _verifiedLink = verifiedAppLink,
        _launch = launch,
        _clock = clock ?? DateTime.now {
    final origin = _origin;
    if (origin == null) {
      client?.close();
      return;
    }
    _client = _PinnedPreviewMarketClient(
      origin,
      client ?? http.Client(),
      _ownerData,
    );
    _market = MarketApi(client: _client, gateway: origin.origin);
    _phase = Preview34CTraderPhase.disconnected;
    if (_ownerData && _pendingStore != null) {
      _pendingRestore = _restorePendingReturn();
    }
  }

  factory Preview34CTrader.forBuild() {
    const origin = String.fromEnvironment('TRADELAB_PREVIEW_CTRADER_ORIGIN');
    final state = Preview34CTrader(
      dedicatedOrigin: origin,
      chartCache: PreviewOwnerChartCache.shared,
      autoSync: true,
      pendingReturnStore: const SecurePreviewCTraderPendingReturnStore(),
      ownerData: const bool.fromEnvironment(
        'TRADELAB_PREVIEW_CTRADER_OWNER_DATA',
      ),
      ownerSelfService: const bool.fromEnvironment(
        'TRADELAB_PREVIEW_CTRADER_OWNER_SELF_SERVICE',
      ),
      verifiedAppLink: (host) async =>
          await _verifiedLinkChannel.invokeMethod<bool>('verified', host) ==
          true,
      launch: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
    );
    if (state._origin != null) {
      final links = AppLinks();
      state._links = links.uriLinkStream.listen(
        (link) => unawaited(state.acceptReturn(link)),
        onError: (Object _) {},
      );
      unawaited(() async {
        try {
          final first = await links.getInitialLink();
          if (first != null) await state.acceptReturn(first);
        } on Object {
          // The warm link stream and local expiry still apply.
        }
      }());
    }
    return state;
  }

  final Uri? _origin;
  final bool _ownerData;
  final bool _ownerSelfService;
  final PreviewOwnerChartCache? _chartCache;
  final bool _autoSync;
  final PreviewCTraderPendingReturnStore? _pendingStore;
  String? _pendingProof;
  Future<void>? _pendingRestore;
  final Future<bool> Function(String host) _verifiedLink;
  final Future<bool> Function(Uri url) _launch;
  final DateTime Function() _clock;
  late final http.Client _client;
  late final MarketApi _market;
  StreamSubscription<Uri>? _links;
  Timer? _timer;
  var _generation = 0;
  var _closed = false;
  String? _verifier, _token, _ownerChallenge;
  bool _ownerFlowOpened = false;
  bool _ownerReturnArmed = false;
  DateTime? _flowUntil, _leaseUntil;
  int? _serverUntilMs;
  bool _expired = false, _revoking = false, _revokeFailed = false;
  PreviewCTraderSync _sync = PreviewCTraderSync.idle;
  int _catalogCount = 0, _sampleCandles = 0, _syncRevision = 0;
  TradeSymbol? _syncedSymbol;
  int? _snapshotSymbolId, _snapshotInFlightRevision, _lastSnapshotUtcMs;
  PreviewBidAsk? _snapshot;
  var _snapshotResult = PreviewCTraderSnapshotResult.idle;
  Timer? _snapshotExpiry;
  int? _snapshotUntilMs;
  List<CTraderAccount> _accounts = const [];
  int? _selected;
  var _phase = Preview34CTraderPhase.unavailable;

  PreviewCTraderConnectionBlock? _connectionBlock;
  PreviewCTraderConnectionBlock? get connectionBlock => _connectionBlock;

  Preview34CTraderPhase get phase => _phase;
  PreviewCTraderSync get sync => _sync;
  PreviewCTraderSnapshotResult get snapshotResult {
    if (!_ownerData || !canRead || _snapshotSymbolId == null) {
      return PreviewCTraderSnapshotResult.idle;
    }
    // Expiry only retires the quote; catalog and history remain verified.
    // Derive this from the same clock fence that hides the price row so an
    // overdue timer cannot leave the status claiming a displayed quote.
    if (_lastSnapshotUtcMs != null && snapshot == null &&
        (_snapshotResult == PreviewCTraderSnapshotResult.accepted ||
            _snapshotResult == PreviewCTraderSnapshotResult.stale)) {
      return PreviewCTraderSnapshotResult.expired;
    }
    return _snapshotResult;
  }
  int get catalogCount => _catalogCount;
  int get sampleCandles => _sampleCandles;
  TradeSymbol? get syncedSymbol => _syncedSymbol;
  PreviewBidAsk? get snapshot {
    final value = _snapshot;
    final until = _snapshotUntilMs;
    return canRead && value != null && until != null &&
        _clock().millisecondsSinceEpoch < until ? value : null;
  }
  bool get sessionExpired => _expired;
  bool get revoking => _revoking;
  bool get revokeFailed => _revokeFailed;
  bool get canSelectAccount => !_closed && !_revoking && !_revokeFailed &&
      (_phase == Preview34CTraderPhase.selecting || _phase == Preview34CTraderPhase.ready) &&
      _token != null && (_leaseUntil?.isAfter(_clock()) ?? false);
  bool get canRevoke => !_closed && _ownerData && !_revoking &&
      _token != null && (_leaseUntil?.isAfter(_clock()) ?? false);
  List<Preview34CTraderAccount> get accountOptions => List.unmodifiable([
        for (final account in _accounts)
          (
            broker: String.fromCharCodes(account.broker.runes.take(70)),
            live: account.isLive,
            accountSuffix: account.id.substring(max(0, account.id.length - 4)),
          ),
      ]);
  bool get ownerSelfService => _ownerSelfService;
  String? get ownerChallenge =>
      _ownerSelfService || _ownerFlowOpened ? null : _ownerChallenge;
  // The owner redeem receipt authenticates one account, not a broker catalog.
  bool get hasPinnedDemoAccount => _ownerData && _accounts.length == 1 &&
      !_accounts.single.isLive && (_leaseUntil?.isAfter(_clock()) ?? false);
  int? get selectedIndex => _selected;
  int get generation => _generation;
  bool get hasAuthoritativeBrokerCatalog => _ownerData;
  bool get canRead =>
      !_closed &&
      !_revoking &&
      !_revokeFailed &&
      phase == Preview34CTraderPhase.ready &&
      _selected != null &&
      _token != null &&
      (_leaseUntil?.isAfter(_clock()) ?? false);

  // The Preview needs exact close timestamps. Keep calendar bars off this
  // list until authoritative broker session boundaries are available.
  static const fixedFrames = {
    '1m': 1,
    '2m': 2,
    '3m': 3,
    '4m': 4,
    '5m': 5,
    '10m': 10,
    '15m': 15,
    '30m': 30,
    '1h': 60,
    '4h': 240,
    '12h': 720,
  };

  static const _ownerPeriods = {
    '1m': 'M1',
    '2m': 'M2',
    '3m': 'M3',
    '4m': 'M4',
    '5m': 'M5',
    '10m': 'M10',
    '15m': 'M15',
    '30m': 'M30',
    '1h': 'H1',
    '4h': 'H4',
    '12h': 'H12',
  };

  bool supports(TradeSymbol symbol, String interval) =>
      symbol.source == TradeSource.ctrader &&
      fixedFrames.containsKey(interval);

  bool _current(int stamp) => !_closed && stamp == _generation;

  Future<T> _serializePending<T>(Future<T> Function() call) =>
      SecureRecordQueue.run(SecurePreviewCTraderPendingReturnStore.recordKey, call);

  Future<void> _clearOwnedProof() async {
    final store = _pendingStore!;
    final prior = await store.read();
    if (prior != _pendingProof) throw StateError('Pending return changed');
    if (prior != null) await store.clear();
    _pendingProof = null;
  }

  Future<void> _restorePendingReturn() async {
    final store = _pendingStore!;
    var obsolete = false;
    final stamp = _generation;
    try {
      await _serializePending(() async {
        final text = await store.read();
        if (!_current(stamp) || phase != Preview34CTraderPhase.disconnected || text == null) return;
        _pendingProof = text;
        final value = text.length <= 512 ? jsonDecode(text) : null;
        final now = _clock().millisecondsSinceEpoch;
        if (value is! Map ||
            !(value.length == 4 && !value.containsKey('mode') ||
              value.length == 5 && value['mode'] == _ownerConnectProtocol) ||
            value['origin'] != _ownerQuoteOrigin ||
            value['verifier'] is! String || !_ownerOpaque.hasMatch(value['verifier'] as String) ||
            value['issuedUtcMs'] is! int || value['expiresUtcMs'] is! int) {
          throw const FormatException('Pending cTrader return is not eligible.');
        }
        final issued = value['issuedUtcMs'] as int, expires = value['expiresUtcMs'] as int;
        if (issued > now || expires <= issued || expires-issued > 600000) {
          throw const FormatException('Invalid proof lifetime');
        }
        if (expires <= now || _ownerSelfService != value.containsKey('mode')) {
          obsolete = true;
          throw const FormatException('Pending cTrader return is not eligible.');
        }
        _verifier = value['verifier'] as String;
        _ownerFlowOpened = _ownerReturnArmed = true;
        _flowUntil = DateTime.fromMillisecondsSinceEpoch(expires,isUtc:true);
        _timer = Timer(Duration(milliseconds:expires-now), () => _reject(stamp));
        _status(Preview34CTraderPhase.authorizing);
      });
    } on Object {
      if (!_current(stamp)) return;
      if (obsolete) {
        await _retirePendingConnection(Preview34CTraderPhase.disconnected);
      } else {
        // Never erase unreadable bytes as a side effect of startup.
        _clear(retirePending: false);
        _pendingCancellation = PreviewCTraderPendingCancellation.failed;
        _status(Preview34CTraderPhase.disconnected);
      }
    }
  }

  Future<bool> _persistPendingReturn(int stamp) async {
    final store = _pendingStore;
    if (!_ownerData || store == null) return _current(stamp);
    final verifier = _verifier, expires = _flowUntil?.millisecondsSinceEpoch;
    return _serializePending(() async {
      final issued = _clock().millisecondsSinceEpoch;
      if (!_current(stamp) || verifier == null || expires == null || expires <= issued ||
          expires - issued > 600000 || !_ownerFlowOpened) return false;
      if (await store.read() != null || !_current(stamp)) return false;
      final proof = jsonEncode({
        'origin': _ownerQuoteOrigin, 'verifier': verifier,
        'issuedUtcMs': issued, 'expiresUtcMs': expires,
        if (_ownerSelfService) 'mode': _ownerConnectProtocol,
      });
      await store.write(proof);
      _pendingProof = proof;
      return _current(stamp) && (_flowUntil?.isAfter(_clock()) ?? false);
    });
  }

  PreviewCTraderPendingCancellation _pendingCancellation =
      PreviewCTraderPendingCancellation.idle;
  PreviewCTraderPendingCancellation get pendingCancellation => _pendingCancellation;
  bool get canCancelPendingConnection =>
      !_closed &&
      _pendingCancellation != PreviewCTraderPendingCancellation.clearing &&
      (_pendingCancellation == PreviewCTraderPendingCancellation.failed ||
          phase == Preview34CTraderPhase.checking ||
          phase == Preview34CTraderPhase.authorizing);

  /// Stop accepting the old return at once, then retire the persisted proof
  /// in the same queue as its write. Failure is not a durable cancellation
  /// receipt and must not start a fresh flow on top of the old proof.
  Future<bool> cancelPendingConnection() async {
    if (!canCancelPendingConnection) return false;
    return _retirePendingConnection(Preview34CTraderPhase.disconnected);
  }

  Future<bool> _retirePendingConnection(Preview34CTraderPhase phase) async {
    _clear(retirePending: false);
    final stamp = _generation;
    _pendingCancellation = PreviewCTraderPendingCancellation.clearing;
    final store = _pendingStore;
    // Queue retirement before notifying: closing this view in a listener
    // must not cancel the device-local deletion already requested by the user.
    final retirement = _ownerData && store != null ? _serializePending(_clearOwnedProof) : null;
    _status(phase);
    try {
      await retirement;
      if (!_current(stamp)) return false;
      _pendingCancellation = PreviewCTraderPendingCancellation.idle;
      notifyListeners();
      return true;
    } on Object {
      if (!_current(stamp)) return false;
      _pendingCancellation = PreviewCTraderPendingCancellation.failed;
      notifyListeners();
      return false;
    }
  }

  void _clear({bool retirePending = true}) {
    _connectionBlock = null;
    _pendingCancellation = PreviewCTraderPendingCancellation.idle;
    _generation++;
    final store = _pendingStore;
    if (retirePending && _ownerData && store != null) {
      unawaited(_serializePending(_clearOwnedProof).catchError((Object _) {}));
    }
    _timer?.cancel();
    _timer = null;
    _verifier = _token = _ownerChallenge = null;
    _ownerFlowOpened = _ownerReturnArmed = false;
    _flowUntil = _leaseUntil = null;
    _serverUntilMs = null;
    _expired = _revoking = _revokeFailed = false;
    _sync = PreviewCTraderSync.idle;
    _catalogCount = _sampleCandles = 0;
    _syncedSymbol = null;
    _snapshotSymbolId = _lastSnapshotUtcMs = null;
    _snapshotResult = PreviewCTraderSnapshotResult.idle;
    _dropSnapshot();
    _accounts = const [];
    _selected = null;
    if (_origin != null) _market.forgetCTraderSymbols();
  }

  void disconnect() {
    if (_closed || _origin == null || _revoking ||
        _pendingCancellation == PreviewCTraderPendingCancellation.clearing) return;
    if (canCancelPendingConnection) {
      unawaited(cancelPendingConnection());
      return;
    }
    _clear();
    _phase = Preview34CTraderPhase.disconnected;
    notifyListeners();
  }

  void _expireSession() {
    if (_closed || _origin == null) return;
    _clear();
    _expired = true;
    _status(Preview34CTraderPhase.disconnected);
  }

  /// Retires only the installed app's binding, including before selecting its
  /// account for reads. A local disconnect is not a retirement receipt.
  Future<bool> revokeSelectedSession() async {
    if (!canRevoke) return false;
    final token = _token!;
    final stamp = ++_generation;
    _revoking = true;
    _revokeFailed = false;
    _sync = PreviewCTraderSync.idle;
    _catalogCount = _sampleCandles = 0;
    _syncedSymbol = null;
    _snapshotSymbolId = _lastSnapshotUtcMs = null;
    _snapshotResult = PreviewCTraderSnapshotResult.idle;
    _dropSnapshot();
    notifyListeners();
    if (!_current(stamp)) return false;
    var retired = false;
    try {
      final res = await _client.post(_route(_ownerRevokeRoute), headers: {
        'Authorization': 'Bearer $token', 'Content-Type': 'application/json',
      }, body: '{}').timeout(const Duration(seconds: 10));
      retired = res.statusCode == 204 && res.bodyBytes.isEmpty;
    } on Object {
      // Transport failure is not a receipt of remote revocation.
    }
    if (!_current(stamp)) return false;
    if (retired) {
      _clear();
      _status(Preview34CTraderPhase.disconnected);
    } else {
      _revoking = false;
      // Retain the credential only for an explicit retry, never for reads.
      _revokeFailed = true;
      notifyListeners();
    }
    return retired;
  }

  void _reject(int stamp, {PreviewCTraderConnectionBlock? block}) {
    if (!_current(stamp)) return;
    if (_ownerData && _ownerFlowOpened && _pendingStore != null) {
      // A failed or expired launch can have left a verifier on the device.
      // Retire it visibly and block a new attempt until deletion is confirmed.
      unawaited(_retirePendingConnection(Preview34CTraderPhase.rejected));
      return;
    }
    _clear();
    _connectionBlock = block;
    _phase = Preview34CTraderPhase.rejected;
    notifyListeners();
  }

  void _status(Preview34CTraderPhase phase) {
    _phase = phase;
    notifyListeners();
  }

  Uri _route(String path) => _origin!.replace(path: path);

  static String _generateVerifier() {
    final random = Random.secure();
    return base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  Future<void> connect() async {
    final restore = _pendingRestore;
    if (restore != null) await restore;
    final origin = _origin;
    if (_closed ||
        origin == null ||
        _pendingCancellation != PreviewCTraderPendingCancellation.idle ||
        !{
          Preview34CTraderPhase.disconnected,
          Preview34CTraderPhase.rejected,
        }.contains(phase)) {
      return;
    }
    _clear();
    final stamp = _generation;
    _status(Preview34CTraderPhase.checking);
    if (!_current(stamp)) return; // A listener may disconnect synchronously.
    try {
      // A user-selected (unverified) Android association does not qualify.
      if (!await _verifiedLink(origin.host) || !_current(stamp)) {
        _reject(stamp, block: PreviewCTraderConnectionBlock.appLinkUnverified);
        return;
      }
      if (_ownerData) {
        // Self-service is a distinct build mode, never a silent fallback to a
        // manual invite. Only the exact origin may advertise the owner gate.
        if (_ownerSelfService) {
          if (_pendingStore == null) {
            _reject(stamp);
            return;
          }
          Object? ready;
          final abort = Completer<void>();
          try {
            final request = http.AbortableRequest(
              'GET', _route(_ownerConnectReadiness), abortTrigger: abort.future,
            )..headers.addAll({
                'Accept': 'application/json',
                'Cache-Control': 'no-cache',
              });
            final response = await _client.send(request)
                .then(http.Response.fromStream)
                .timeout(const Duration(seconds: 8));
            if (!_current(stamp)) return;
            // Treat a route-level miss distinctly from an unavailable or
            // invalid readiness document. This is not deployment attestation.
            if (response.statusCode == 404 || response.statusCode == 410) {
              _reject(stamp, block: PreviewCTraderConnectionBlock.ownerGateNotFound);
              return;
            }
            if (response.statusCode == 200) {
              ready = jsonDecode(utf8.decode(response.bodyBytes));
            }
          } on TimeoutException {
            // The protected endpoint is not ready within the existing budget.
          } on FormatException {
            // No malformed, redirected or over-budget document may qualify.
          } on http.ClientException {
            // This failure is specific to discovery, before any auth flow.
          } finally {
            abort.complete();
          }
          if (!_current(stamp)) return;
          if (ready is! Map<String, Object?> ||
              ready.length != 5 ||
              ready['enabled'] != true ||
              ready['protocol'] != _ownerConnectProtocol ||
              ready['scope'] != 'accounts' ||
              ready['ownerVerification'] != 'passkey_uv_required' ||
              ready['demoOnly'] != true) {
            _reject(stamp, block: PreviewCTraderConnectionBlock.ownerGateUnavailable);
            return;
          }
        }
        final verifier = _generateVerifier();
        const lifetime = Duration(minutes: 10);
        _verifier = verifier;
        _ownerChallenge = _challenge(verifier);
        _flowUntil = _clock().add(lifetime);
        _timer = Timer(lifetime, () => _reject(stamp));
        _ownerFlowOpened = _ownerSelfService;
        _status(Preview34CTraderPhase.authorizing);
        if (!_ownerSelfService || !_current(stamp)) return;
        // This fragment carries a public PKCE hash only. It is not an
        // invitation, a bearer credential, or authority to start OAuth.
        final url = _route(_ownerConnectRoute)
            .replace(fragment: 'challenge=${_challenge(verifier)}');
        if (!await _launchPreparedOwnerFlow(url, stamp)) _reject(stamp);
        return;
      }
      final response = await _client.get(
        _route('$_prefix/readiness'),
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 8));
      if (!_current(stamp)) return;
      final ready = jsonDecode(response.body);
      if (response.statusCode != 200 ||
          ready is! Map<String, Object?> ||
          ready['enabled'] != true ||
          ready['protocol'] != _protocol ||
          ready['scope'] != 'accounts' ||
          ready['readOnly'] != true) {
        _reject(stamp);
        return;
      }
      final verifier = _generateVerifier();
      final challenge = _challenge(verifier);
      const lifetime = Duration(minutes: 10);
      _timer = Timer(lifetime, () => _reject(stamp));
      _flowUntil = _clock().add(lifetime);
      _verifier = verifier;
      _status(Preview34CTraderPhase.authorizing);
      if (!_current(stamp)) return;
      if (!await _launch(
        _route('$_prefix/start')
            .replace(queryParameters: {'challenge': challenge}),
      )) {
        _reject(stamp);
      }
    } on Object {
      _reject(stamp);
    }
  }

  static String _challenge(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  Future<bool> _launchPreparedOwnerFlow(Uri url, int stamp) async {
    if (!await _persistPendingReturn(stamp) ||
        !_current(stamp) ||
        !(_flowUntil?.isAfter(_clock()) ?? false)) {
      return false;
    }
    // The UI can show pending authorization before persistence finishes,
    // but this process accepts a return only once it dispatches the browser.
    _ownerReturnArmed = true;
    bool returnOwnsFlow() =>
        _current(stamp) &&
        !_ownerReturnArmed &&
        _verifier == null &&
        (phase == Preview34CTraderPhase.checking ||
            phase == Preview34CTraderPhase.selecting ||
            phase == Preview34CTraderPhase.ready);
    try {
      final launched = await _launch(url);
      // A late platform response must not undo an already-consumed return.
      // That generation's verification and redemption own its outcome now.
      return (launched && _current(stamp)) || returnOwnsFlow();
    } on Object {
      if (returnOwnsFlow()) return true;
      rethrow;
    }
  }

  Future<bool> openOwnerInvitation(String value) async {
    final challenge = ownerChallenge;
    final origin = _origin;
    if (_closed ||
        !_ownerData ||
        challenge == null ||
        origin == null ||
        phase != Preview34CTraderPhase.authorizing ||
        !(_flowUntil?.isAfter(_clock()) ?? false) ||
        value.length > 256 ||
        value.trim() != value) {
      return false;
    }
    final url = Uri.tryParse(value);
    if (url == null ||
        url.scheme != 'https' ||
        url.origin != origin.origin ||
        url.hasPort ||
        url.userInfo.isNotEmpty ||
        url.path != _ownerStartRoute ||
        url.hasQuery ||
        _ownerInvitation.firstMatch(url.fragment)?.group(2) != challenge) {
      return false;
    }
    final stamp = _generation;
    _ownerFlowOpened = true;
    notifyListeners();
    if (!_current(stamp)) return false;
    try {
      if (await _verifiedLink(origin.host) &&
          _current(stamp) &&
          await _launchPreparedOwnerFlow(url, stamp)) {
        return _current(stamp);
      }
    } on Object {
      // Never log an invitation or its URL.
    }
    _reject(stamp);
    return false;
  }

  Future<void> acceptReturn(Uri link) async {
    final restore = _pendingRestore;
    if (restore != null) await restore;
    final verifier = _verifier;
    final stamp = _generation;
    if (_closed ||
        phase != Preview34CTraderPhase.authorizing ||
        verifier == null ||
        !(_flowUntil?.isAfter(_clock()) ?? false)) {
      return;
    }
    if (link.toString().length > 7000 ||
        link.scheme != 'https' ||
        link.host != _origin!.host ||
        link.hasPort ||
        link.userInfo.isNotEmpty ||
        link.path != _returnPath ||
        link.hasQuery ||
        !link.hasFragment) {
      return;
    }
    String? ticket;
    try {
      // Split/query decode only this one strict field; no fragment aliases.
      final raw = link.fragment;
      final field = _ownerData ? 'data_ticket=' : 'ticket=';
      if (!raw.startsWith(field)) return;
      ticket = raw.substring(field.length);
      if (_ownerData
          ? !_ownerReturnArmed || !_ownerOpaque.hasMatch(ticket)
          : !_sealed(ticket)) {
        return;
      }
    } on FormatException {
      return;
    }
    // Synchronous single-use gate before verification, storage, or network.
    _ownerReturnArmed = false;
    _verifier = null;
    _status(Preview34CTraderPhase.checking);
    if (!_current(stamp)) return; // A listener may disconnect synchronously.
    try {
      if (!await _verifiedLink(_origin.host) || !_current(stamp)) {
        _reject(stamp);
        return;
      }
      final store = _pendingStore;
      if (_ownerData && store != null) {
        // Consume the device's proof before asking the server to redeem.
        // No HTTP is allowed after a failed secure-storage retirement.
        if (!await _serializePending(() async {
          if (!_current(stamp)) return false;
          if (_pendingProof == null) return false;
          await _clearOwnedProof();
          return _current(stamp);
        })) return;
      }
      if (!(_flowUntil?.isAfter(_clock()) ?? false)) {
        _reject(stamp);
        return;
      }
      final response = await _client
          .post(
            _route(_ownerData ? _ownerRedeemRoute : '$_prefix/redeem'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'ticket': ticket, 'verifier': verifier}),
          )
          .timeout(const Duration(seconds: 12));
      if (!_current(stamp)) return;
      if (_ownerData && response.bodyBytes.length > 1024) {
        _reject(stamp);
        return;
      }
      final lease = jsonDecode(response.body);
      if (response.statusCode != 200 ||
          lease is! Map<String, Object?> ||
          lease.keys.length != (_ownerData ? 4 : 2) ||
          lease['permission'] != 'read_only' ||
          !_sealed(lease['sessionToken'])) {
        _reject(stamp);
        return;
      }
      final token = lease['sessionToken']! as String;
      final now = _clock();
      var duration = _sessionMaximum;
      final List<CTraderAccount> accounts;
      if (_ownerData) {
        final id = lease['accountId'], expires = lease['expiresUtcMs'];
        final millis = now.millisecondsSinceEpoch;
        if (token.length > 180 ||
            id is! String ||
            !RegExp(r'^[1-9][0-9]{0,15}$').hasMatch(id) ||
            int.parse(id) > 9007199254740991 ||
            expires is! int ||
            expires <= millis ||
            expires > millis + 30 * 86400000) {
          _reject(stamp);
          return;
        }
        final remaining = Duration(milliseconds: expires - millis);
        if (remaining < duration) duration = remaining;
        _serverUntilMs = expires;
        accounts = [CTraderAccount(id, '', false)];
      } else {
        accounts = await _market.accounts(token);
      }
      if (!_current(stamp)) return;
      if (accounts.isEmpty ||
          accounts.length > 32 ||
          accounts.map((a) => a.id).toSet().length != accounts.length) {
        _reject(stamp);
        return;
      }
      _timer?.cancel();
      _leaseUntil = _clock().add(duration);
      _timer = Timer(duration, _expireSession);
      _token = token;
      _accounts = List.unmodifiable(accounts);
      _flowUntil = null;
      _ownerChallenge = null;
      _status(Preview34CTraderPhase.selecting);
    } on Object {
      _reject(stamp);
    }
  }

  void selectAccount(int index) {
    if (!canSelectAccount ||
        index < 0 ||
        index >= _accounts.length ||
        _selected == index) {
      return;
    }
    _generation++;
    _selected = index;
    _sync = PreviewCTraderSync.idle;
    _catalogCount = _sampleCandles = 0;
    _syncedSymbol = null;
    _snapshotSymbolId = _lastSnapshotUtcMs = null;
    _snapshotResult = PreviewCTraderSnapshotResult.idle;
    _dropSnapshot();
    _status(Preview34CTraderPhase.ready);
    if (_autoSync && _ownerData) unawaited(syncSelectedAccount());
  }

  /// Fetch one bounded history page, never a full-market fan-out on sign-in.
  /// Live quotes remain a foreground chart subscription, not this status.
  Future<void> syncSelectedAccount() async {
    if (!_ownerData || !canRead || _sync == PreviewCTraderSync.checking) return;
    final stamp = _generation, revision = ++_syncRevision;
    final account = _accounts[_selected!].id;
    final token = _token!;
    bool current() => _current(stamp) && revision == _syncRevision && canRead;
    _sync = PreviewCTraderSync.checking;
    _catalogCount = _sampleCandles = 0;
    _syncedSymbol = null;
    _snapshotSymbolId = _lastSnapshotUtcMs = null;
    _snapshotResult = PreviewCTraderSnapshotResult.idle;
    _dropSnapshot();
    notifyListeners();
    if (!current()) return;
    var sessionVerified = false;
    try {
      final ack = await _client.get(_route(_ownerSessionRoute), headers: {
        'Authorization': 'Bearer $token', 'Accept': 'application/json',
      }).timeout(const Duration(seconds: 6));
      if (!current()) return;
      if (ack.statusCode != 200 || ack.bodyBytes.length > 1024) {
        throw const FormatException('Broker session is not verified');
      }
      final session = jsonDecode(ack.body);
      if (session is! Map || session.length != 4 || session['accountId'] != account ||
          session['permission'] != 'read_only' || session['demo'] != true ||
          session['expiresUtcMs'] != _serverUntilMs) {
        throw const FormatException('Broker session changed');
      }
      sessionVerified = true;
      final catalog = await _ownerCatalog(stamp, taxonomy: true);
      if (!current()) return;
      if (catalog.isEmpty) throw const FormatException('No broker catalog');
      final markets = _marketsFromOwnerCatalog(catalog);
      _catalogCount = markets.length;
      final symbol = markets.first;
      // The signed account's single validated catalog owns this selection.
      // Both witnesses use its same provider id; never resolve the displayed
      // code again against a later catalog during this refresh.
      final symbolId = catalog[symbol.code]!.id;
      _syncedSymbol = symbol;
      _snapshotSymbolId = symbolId;
      // One optional serverless snapshot. A real stream is still a separate
      // foreground subscription and a snapshot cannot fabricate price bars.
      unawaited(_syncSnapshot(stamp, revision, symbolId));
      try {
        final fixture = await _loadChart(symbol, '5m', ownerSymbolId: symbolId);
        if (!current()) return;
        _sampleCandles = fixture.candles.length;
        _sync = PreviewCTraderSync.historyReady;
      } on Object {
        if (!current()) return;
        _sync = PreviewCTraderSync.catalogReady;
      }
    } on Object {
      if (!current()) return;
      _sync = sessionVerified
          ? PreviewCTraderSync.failed
          : PreviewCTraderSync.sessionUnverified;
    }
    notifyListeners();
  }

  void _dropSnapshot() {
    _snapshotExpiry?.cancel();
    _snapshotExpiry = null;
    _snapshotUntilMs = null;
    _snapshot = null;
  }

  bool get hasSnapshotRefresh => _ownerData && canRead &&
      _snapshotSymbolId != null &&
      (_sync == PreviewCTraderSync.catalogReady ||
          _sync == PreviewCTraderSync.historyReady);
  bool get canRefreshSnapshot =>
      hasSnapshotRefresh && _snapshotInFlightRevision != _syncRevision;

  // Widget callbacks belong to the verified account and its admitted sync.
  // A disposed or replaced view must not operate on a newer account/symbol.
  void Function() bindMarketSyncAction(void Function() action) {
    final stamp = _generation, revision = _syncRevision;
    return () {
      if (_current(stamp) && canRead && _syncRevision == revision) action();
    };
  }

  Future<void> refreshSnapshot() async {
    if (!canRefreshSnapshot) return;
    await _syncSnapshot(_generation, _syncRevision, _snapshotSymbolId!);
  }

  Future<void> _syncSnapshot(int stamp, int revision, int id) async {
    bool current() => _current(stamp) && _syncRevision == revision && canRead &&
        _snapshotSymbolId == id;
    if (!current() || _snapshotInFlightRevision == revision) return;
    _snapshotInFlightRevision = revision;
    _snapshotResult = PreviewCTraderSnapshotResult.requesting;
    notifyListeners();
    try {
      if (!current()) return;
      final res = await _client.get(_route(_ownerSnapshotRoute)
        .replace(queryParameters:{'symbol':'$id'}), headers:{
          'Authorization':'Bearer ${_token!}', 'Accept':'application/json',
        }).timeout(const Duration(seconds:9));
      if (!current()) return;
      if (res.statusCode != 200 || res.bodyBytes.length > 1024) {
        _snapshotResult = PreviewCTraderSnapshotResult.unavailable;
        return;
      }
      final now = _clock().millisecondsSinceEpoch, data = jsonDecode(res.body);
      final expires = data is Map<String,dynamic> ? data['expiresUtcMs'] : null;
      final quote = PreviewBidAsk.decode(res.body,id,now);
      if (quote == null || quote.utcMs > now || quote.utcMs <= now-2000 ||
          expires is! int || expires <= now || expires > quote.utcMs+2000) {
        _snapshotResult = PreviewCTraderSnapshotResult.unavailable;
        return;
      }
      if (_lastSnapshotUtcMs != null && quote.utcMs <= _lastSnapshotUtcMs!) {
        _snapshotResult = PreviewCTraderSnapshotResult.stale;
        return;
      }
      _snapshotResult = PreviewCTraderSnapshotResult.accepted;
      _lastSnapshotUtcMs = quote.utcMs;
      _dropSnapshot();
      _snapshot = quote;
      _snapshotUntilMs = expires;
      _snapshotExpiry = Timer(Duration(milliseconds:expires-now), () {
        if (!current() || !identical(_snapshot, quote)) return;
        _dropSnapshot();
        notifyListeners();
      });
      notifyListeners();
    } on Object {
      if (current()) {
        _snapshotResult = PreviewCTraderSnapshotResult.unavailable;
      }
      // Catalog/history success does not promise a fresh market snapshot.
    } finally {
      if (_snapshotInFlightRevision == revision) {
        _snapshotInFlightRevision = null;
        if (current()) notifyListeners();
      }
    }
  }

  static const _indexDescriptors = [
    TradeSymbol(
      'US500',
      'مؤشر أسهم أمريكا 500',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
    TradeSymbol(
      'US30',
      'مؤشر أسهم أمريكا 30',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
    TradeSymbol(
      'USTEC',
      'مؤشر التقنية الأمريكي',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
    TradeSymbol(
      'US100',
      'مؤشر أسهم أمريكا 100',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
    TradeSymbol(
      'DE40',
      'مؤشر أسهم ألمانيا 40',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
    TradeSymbol(
      'UK100',
      'مؤشر أسهم بريطانيا 100',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
    TradeSymbol(
      'JP225',
      'مؤشر أسهم اليابان 225',
      InstrumentKind.equityIndex,
      TradeSource.ctrader,
    ),
  ];

  /// Only show index codes the selected broker's catalog resolves exactly.
  Future<List<TradeSymbol>> supportedIndices() async {
    final catalog = await brokerSymbolCatalog();
    return List.unmodifiable(
      _indexDescriptors.where((symbol) => catalog.containsKey(symbol.code)),
    );
  }

  /// Only the newly paired owner-data lane has an authoritative raw catalog.
  /// Unknown codes remain unclassified rather than guessing the asset type.
  Future<List<TradeSymbol>> supportedMarkets() async {
    if (!_ownerData) return supportedIndices();
    if (!canRead) return const [];
    final stamp = _generation;
    final catalog = await _ownerCatalog(stamp, taxonomy: true);
    if (!_current(stamp) || !canRead) return const [];
    if (catalog.isEmpty) {
      throw const FormatException('Owner catalog unavailable');
    }
    return _marketsFromOwnerCatalog(catalog);
  }

  List<TradeSymbol> _marketsFromOwnerCatalog(
    Map<String, _OwnerCatalogRow> catalog,
  ) {
    final known = {
      for (final symbol in [...tradeSymbols, ..._indexDescriptors])
        if (symbol.source == TradeSource.ctrader) symbol.code: symbol,
    };
    return List.unmodifiable(
      catalog.entries.map((entry) {
        final code = entry.key, existing = known[code], row = entry.value;
        return TradeSymbol(
          code,
          existing?.title ?? code,
          existing?.kind ?? InstrumentKind.brokerMarket,
          TradeSource.ctrader,
          brokerCategory: row.category,
          brokerAssetClass: row.assetClass,
        );
      }),
    );
  }

  /// Discovers every validated provider code without assuming its asset class.
  Future<Map<String, int>> brokerSymbolCatalog() async {
    if (!canRead) return const {};
    final stamp = _generation;
    try {
      final catalog = _ownerData
          ? (await _ownerCatalog(stamp))
                .map((code, row) => MapEntry(code, row.id))
          : await _market.ctraderSymbolCatalog(
              token: _token!,
              accountId: _accounts[_selected!].id,
            );
      return _current(stamp) && canRead ? catalog : const {};
    } on MarketDataException catch (error) {
      if (error.sessionExpired && _current(stamp)) disconnect();
      return const {};
    } on Object {
      return const {};
    }
  }

  Future<Map<String, _OwnerCatalogRow>> _ownerCatalog(
    int stamp, {
    bool taxonomy = false,
  }) async {
    try {
      return await _readOwnerCatalog(stamp, taxonomy, Stopwatch()..start());
    } on Object {
      return const {};
    }
  }

  Future<Map<String, _OwnerCatalogRow>> _readOwnerCatalog(
    int stamp,
    bool taxonomy,
    Stopwatch budget,
  ) async {
    final left = const Duration(seconds: 8) - budget.elapsed;
    if (left <= Duration.zero || !_current(stamp) || !canRead) return const {};
    final response = await _client
        .get(
          _route(_ownerSymbolsRoute)
              .replace(query: taxonomy ? 'taxonomy=1' : null),
          headers: {
            'Authorization': 'Bearer ${_token!}',
            'Accept': 'application/json',
          },
        )
        .timeout(left);
    if (!_current(stamp) || !canRead) return const {};
    if (taxonomy && response.statusCode == 404) {
      return _readOwnerCatalog(stamp, false, budget);
    }
    if (response.statusCode != 200 || response.bodyBytes.length > 1024 * 1024) {
      return const {};
    }
    final body = jsonDecode(response.body);
    if (body is! Map || body.length != 1 || body['symbols'] is! List) {
      return const {};
    }
    final rows = body['symbols'] as List;
    if (rows.length > 20000) return const {};
    final ids = <int>{}, result = <String, _OwnerCatalogRow>{};
    for (final row in rows) {
      if (row is! Map ||
          (!taxonomy && row.length != 2) ||
          row.keys.any(
            (key) =>
                !const {'id', 'name', 'category', 'assetClass'}.contains(key),
          )) {
        return const {};
      }
      final id = row['id'], name = row['name'];
      final category = row['category'], assetClass = row['assetClass'];
      if (id is! int ||
          id < 1 ||
          id > 9007199254740991 ||
          name is! String ||
          name.isEmpty ||
          name.length > 140 ||
          name.trim() != name ||
          RegExp(r'[\x00-\x1F\x7F]').hasMatch(name) ||
          !ids.add(id) ||
          result.containsKey(name)) {
        return const {};
      }
      if ((row.containsKey('category') && !_validBrokerLabel(category)) ||
          (row.containsKey('assetClass') &&
              (!_validBrokerLabel(assetClass) ||
                  !_validBrokerLabel(category)))) {
        return const {};
      }
      result[name] = (
        id: id,
        category: category as String?,
        assetClass: assetClass as String?,
      );
    }
    return Map.unmodifiable(result);
  }

  Future<PreviewQuoteCapability?> issueOwnerQuote(TradeSymbol symbol) async =>
      previewCTraderOwnerQuotes ? _issueOwnerCapability(symbol) : null;

  Future<PreviewQuoteCapability?> _issueOwnerCapability(
    TradeSymbol symbol, {
    int? ownerSymbolId,
  }) async {
    final origin = _origin;
    if (origin?.origin != _ownerQuoteOrigin ||
        !canRead ||
        symbol.source != TradeSource.ctrader) {
      return null;
    }
    final stamp = _generation;
    final token = _token!;
    final selected = _accounts[_selected!];
    final account = int.tryParse(selected.id);
    if (selected.isLive ||
        account == null ||
        account < 1 ||
        account > 9007199254740991) {
      return null;
    }
    final id = ownerSymbolId ?? (await brokerSymbolCatalog())[symbol.code];
    if (!_current(stamp) || !canRead || id == null ||
        id < 1 || id > 9007199254740991) return null;
    try {
      final response = await _client
          .post(
            origin!.resolve(_ownerTicketRoute),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'account': account, 'symbol': id}),
          )
          .timeout(const Duration(seconds: 4));
      if (!_current(stamp) ||
          !canRead ||
          response.statusCode != 200 ||
          response.bodyBytes.length > 1024) {
        return null;
      }
      final value = jsonDecode(response.body);
      if (value is! Map<String, dynamic> ||
          value.length != 3 ||
          value['symbol'] != id ||
          value['expiresUtcMs'] is! int ||
          value['ticket'] is! String) {
        return null;
      }
      final expiresUtcMs = value['expiresUtcMs'] as int;
      final now = _clock().millisecondsSinceEpoch;
      if (expiresUtcMs <= now || expiresUtcMs > now + 300000) return null;
      return PreviewQuoteCapability(
        symbol: id,
        ticket: value['ticket'] as String,
        expires: DateTime.fromMillisecondsSinceEpoch(expiresUtcMs, isUtc: true),
      );
    } on Object {
      return null;
    }
  }

  /// An older page is scoped to the same verified account and excludes the
  /// first open of the displayed page. Market closures are allowed; they
  /// remain gaps rather than being filled with fabricated candles.
  Future<PreviewFixture> load(
    TradeSymbol symbol,
    String interval, {
    int? beforeUtcMs,
  }) => _loadChart(symbol, interval, beforeUtcMs: beforeUtcMs);

  Future<PreviewFixture> _loadChart(
    TradeSymbol symbol,
    String interval, {
    int? beforeUtcMs,
    int? ownerSymbolId,
  }) async {
    if (!canRead || !supports(symbol, interval)) {
      throw const FormatException('Preview cTrader chart is not ready');
    }
    final stamp = _generation;
    final account = _accounts[_selected!];
    final now = _clock().toUtc();
    final minutes = fixedFrames[interval]!;
    final width = minutes * 60000;
    final nowMs = now.millisecondsSinceEpoch;
    if (beforeUtcMs != null &&
        (beforeUtcMs < width ||
            beforeUtcMs % width != 0 ||
            beforeUtcMs > nowMs - width)) {
      throw const FormatException('Invalid cTrader history cutoff');
    }
    final upperClose = beforeUtcMs ?? nowMs;
    final List<MarketBar> data;
    try {
      data = _ownerData
          ? await _loadOwnerHistory(
              stamp, account.id, symbol, interval, width, upperClose,
              ownerSymbolId: ownerSymbolId)
          : await _market.ctraderCandles(
              token: _token!,
              accountId: account.id,
              symbol: symbol.code,
              timeframe: interval,
              before: beforeUtcMs == null
                  ? now
                  : DateTime.fromMillisecondsSinceEpoch(beforeUtcMs - 1,
                      isUtc: true),
              maxBars: beforeUtcMs == null ? 900 : preview34HistoryPageSize,
              olderPage: beforeUtcMs != null,
              retryReadIf: () => _current(stamp) && canRead,
            );
    } on MarketDataException catch (error) {
      if (error.sessionExpired && _current(stamp)) disconnect();
      rethrow;
    }
    if (!_current(stamp) || !canRead || data.isEmpty) {
      throw const FormatException('No verified closed cTrader candles');
    }
    final retained = data.length <= preview34ClosedCandleLimit
        ? data
        : data.sublist(data.length - preview34ClosedCandleLimit);
    final chart = PineChartPrefix.freeze([
      for (final row in retained)
        PineChartCandle(row.candle, row.timestamp, row.timestamp + width),
    ]);
    if (chart.last.closeUtcMs > upperClose) {
      throw const FormatException('cTrader candle has not closed');
    }
    return PreviewFixture(
      'cTrader · شموع مغلقة',
      'CTRADER:${symbol.code}',
      '$minutes',
      List.unmodifiable(chart),
      const [],
      null,
    );
  }

  Future<List<MarketBar>> _loadOwnerHistory(
    int stamp,
    String account,
    TradeSymbol symbol,
    String interval,
    int width,
    int upperClose, {
    int? ownerSymbolId,
  }) async {
    final capability = await _issueOwnerCapability(symbol, ownerSymbolId: ownerSymbolId);
    if (!_current(stamp) ||
        !canRead ||
        capability == null ||
        !capability.expires.isAfter(_clock())) {
      return const [];
    }
    final latest = (upperClose ~/ width - 1) * width;
    if (latest < width) return const [];
    final lookback = min(
        const Duration(days: 89).inMilliseconds,
        max(const Duration(days: 14).inMilliseconds, 512 * width));
    final from = max(width, latest - lookback);
    final endpoint = _route(_ownerHistoryRoute).replace(queryParameters: {
      'symbol': '${capability.symbol}',
      'period': _ownerPeriods[interval]!,
      'from': '$from',
      'to': '$latest',
    });
    final response = await _client.get(endpoint, headers: {
      'Authorization': 'Bearer ${capability.ticket}',
      'Accept': 'application/json',
    }).timeout(const Duration(seconds: 12));
    if (!_current(stamp) ||
        !canRead ||
        !capability.expires.isAfter(_clock()) ||
        response.statusCode != 200 ||
        response.bodyBytes.length > 65536) {
      return const [];
    }
    final envelope = jsonDecode(response.body);
    if (envelope is! Map ||
        envelope.length != 4 ||
        envelope['candles'] is! List ||
        envelope['uncertainGaps'] is! List ||
        !envelope.containsKey('nextTo')) {
      return const [];
    }
    final rows = envelope['candles'] as List;
    final gaps = envelope['uncertainGaps'] as List;
    if (rows.isEmpty ||
        rows.length > preview34HistoryPageSize ||
        gaps.length >= rows.length) {
      return const [];
    }
    final parsed = <MarketBar>[];
    int? previous;
    var gapIndex = 0;
    for (final row in rows) {
      if (row is! Map || row.length != 6) return const [];
      final t = row['timestamp'], o = row['open'], h = row['high'];
      final l = row['low'], c = row['close'], v = row['volume'];
      if (t is! int ||
          t < from ||
          t > latest ||
          t % width != 0 ||
          (previous != null && t <= previous) ||
          o is! num ||
          h is! num ||
          l is! num ||
          c is! num ||
          v is! num ||
          ![o, h, l, c, v].every((n) => n.isFinite) ||
          l <= 0 ||
          l > min(o, c) ||
          h < max(o, c) ||
          v < 0 ||
          v > 9007199254740991 ||
          v != v.truncateToDouble()) {
        return const [];
      }
      if (previous != null && t - previous > width) {
        if (gapIndex >= gaps.length) return const [];
        final gap = gaps[gapIndex++];
        if (gap is! Map ||
            gap.length != 2 ||
            gap['after'] != previous ||
            gap['before'] != t) {
          return const [];
        }
      }
      parsed.add(MarketBar(
          t,
          TradeCandle(
            o.toDouble(),
            h.toDouble(),
            l.toDouble(),
            c.toDouble(),
            sourceVolume: v.toDouble(),
          )));
      previous = t;
    }
    final status = envelope['status'], next = envelope['nextTo'];
    if (gapIndex != gaps.length ||
        !(status == 'continue' &&
                next is int &&
                next >= from &&
                next == parsed.first.timestamp - 1 ||
            status == 'range_lower_edge_reached' && next == null)) {
      return const [];
    }
    await _chartCache?.remember(
      account: account,
      symbol: capability.symbol,
      code: symbol.code,
      width: width,
      page: parsed,
      isCurrent: () =>
          _current(stamp) && canRead && capability.expires.isAfter(_clock()),
    );
    if (!_current(stamp) || !canRead || !capability.expires.isAfter(_clock())) {
      return const [];
    }
    return List.unmodifiable(parsed);
  }

  @override
  void dispose() {
    _closed = true;
    // Explicit disconnect retires persisted proof; losing an app process
    // while the official browser is open must not strand its one return.
    _clear(retirePending: false);
    unawaited(_links?.cancel());
    if (_origin != null) _market.close();
    super.dispose();
  }
}
