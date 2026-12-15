import 'preview_ctrader_foreground.dart';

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

enum Preview34CTraderPhase {
  unavailable,
  disconnected,
  checking,
  authorizing,
  selecting,
  ready,
  rejected,
}

typedef Preview34CTraderAccount = ({String broker, bool live});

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
const _ownerRedeemRoute = '$_prefix/data-redeem';
const _ownerStartRoute = '$_prefix/data-start';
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
                    request.method == 'POST' &&
                        url.path == _ownerRedeemRoute &&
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
    const limit = 1024 * 1024;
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
    PreviewOwnerChartCache? chartCache,
  })  : _origin = ownerData && dedicatedOrigin != _ownerQuoteOrigin
            ? null
            : _dedicatedOrigin(dedicatedOrigin),
        _ownerData = ownerData && dedicatedOrigin == _ownerQuoteOrigin,
        _chartCache = chartCache,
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
  }

  factory Preview34CTrader.forBuild() {
    const origin = String.fromEnvironment('TRADELAB_PREVIEW_CTRADER_ORIGIN');
    final state = Preview34CTrader(
      dedicatedOrigin: origin,
      chartCache: PreviewOwnerChartCache.shared,
      ownerData: const bool.fromEnvironment(
        'TRADELAB_PREVIEW_CTRADER_OWNER_DATA',
      ),
      verifiedAppLink: (host) async =>
          await _verifiedLinkChannel.invokeMethod<bool>('verified', host) ==
          true,
      launch: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
    );
    if (state._origin != null) {
      state._links = AppLinks().uriLinkStream.listen(
            (link) => unawaited(state.acceptReturn(link)),
            onError: (Object _) {}, // The pending challenge can safely expire.
          );
    }
    return state;
  }

  final Uri? _origin;
  final bool _ownerData;
  final PreviewOwnerChartCache? _chartCache;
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
  bool _ownerInvitationOpened = false;
  DateTime? _flowUntil, _leaseUntil;
  List<CTraderAccount> _accounts = const [];
  int? _selected;
  var _phase = Preview34CTraderPhase.unavailable;

  Preview34CTraderPhase get phase => _phase;
  List<Preview34CTraderAccount> get accountOptions => List.unmodifiable([
        for (final account in _accounts)
          (
            broker: String.fromCharCodes(account.broker.runes.take(70)),
            live: account.isLive,
          ),
      ]);
  String? get ownerChallenge => _ownerInvitationOpened ? null : _ownerChallenge;
  int? get selectedIndex => _selected;
  int get generation => _generation;
  bool get hasAuthoritativeBrokerCatalog => _ownerData;
  bool get canRead =>
      !_closed &&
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

  void _clear() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _verifier = _token = _ownerChallenge = null;
    _ownerInvitationOpened = false;
    _flowUntil = _leaseUntil = null;
    _accounts = const [];
    _selected = null;
    if (_origin != null) _market.forgetCTraderSymbols();
  }

  void disconnect() {
    if (_closed || _origin == null) return;
    _clear();
    _phase = Preview34CTraderPhase.disconnected;
    notifyListeners();
  }

  void _reject(int stamp) {
    if (!_current(stamp)) return;
    _clear();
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
    final origin = _origin;
    if (_closed ||
        origin == null ||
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
        _reject(stamp);
        return;
      }
      if (_ownerData) {
        final verifier = _generateVerifier();
        const lifetime = Duration(minutes: 10);
        _verifier = verifier;
        _ownerChallenge = _challenge(verifier);
        _flowUntil = _clock().add(lifetime);
        _timer = Timer(lifetime, () => _reject(stamp));
        _status(Preview34CTraderPhase.authorizing);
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
    _ownerInvitationOpened = true;
    notifyListeners();
    if (!_current(stamp)) return false;
    try {
      if (await _verifiedLink(origin.host) &&
          _current(stamp) &&
          await _launch(url)) {
        return _current(stamp);
      }
    } on Object {
      // Never log an invitation or its URL.
    }
    _reject(stamp);
    return false;
  }

  Future<void> acceptReturn(Uri link) async {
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
          ? !_ownerInvitationOpened || !_ownerOpaque.hasMatch(ticket)
          : !_sealed(ticket)) {
        return;
      }
    } on FormatException {
      return;
    }
    _verifier = null; // Synchronous single-use gate before the first await.
    _status(Preview34CTraderPhase.checking);
    if (!_current(stamp)) return; // A listener may disconnect synchronously.
    try {
      if (!await _verifiedLink(_origin.host) || !_current(stamp)) {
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
      _timer = Timer(duration, disconnect);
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
    if (_closed ||
        _token == null ||
        !(_leaseUntil?.isAfter(_clock()) ?? false) ||
        index < 0 ||
        index >= _accounts.length ||
        _selected == index) {
      return;
    }
    _generation++;
    _selected = index;
    _status(Preview34CTraderPhase.ready);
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
    if (catalog.isEmpty)
      throw const FormatException('Owner catalog unavailable');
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
      TradeSymbol symbol) async {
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
    final catalog = await brokerSymbolCatalog();
    final id = catalog[symbol.code];
    if (!_current(stamp) || !canRead || id == null) return null;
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
              stamp, account.id, symbol, interval, width, upperClose)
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
    int upperClose,
  ) async {
    final capability = await _issueOwnerCapability(symbol);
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
    _clear();
    unawaited(_links?.cancel());
    if (_origin != null) _market.close();
    super.dispose();
  }
}
