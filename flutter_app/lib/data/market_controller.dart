import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../replay/replay_intrabar_window.dart';
import 'market_api.dart';
import 'ctrader_bid_renko.dart';
import 'tradelab_data.dart';

typedef MarketDailyChange = ({double amount, double percent});

/// Owns authentication and explicit source states; never fabricates a quote.
class MarketController extends ChangeNotifier {
  MarketController({MarketApi? api, FlutterSecureStorage? storage, DateTime Function()? clock})
      : _storage = storage ?? const FlutterSecureStorage(),
        _clock = clock ?? DateTime.now {
    _api = api ?? MarketApi(onSessionRefresh: _onRefreshedToken);
  }

  late final MarketApi _api;
  final FlutterSecureStorage _storage;
  static const _tokenKey = 'tradelab_flutter_ctrader_session';
  static const _selectedAccountKey = 'tradelab_flutter_ctrader_selected_account';
  static const _pendingKey = 'tradelab_flutter_oauth_pending';
  String? _token;
  String? accountId;
  // OAuth token rotation is not an account/session change.
  int _ctraderScope = 0;
  int get ctraderScope => _ctraderScope;

  bool _matchesCTraderScope(int scope, String? account) =>
      _ctraderScope == scope && accountId == account && _token != null;

  void _requireCTraderScope(int scope, String? account) {
    if (!_matchesCTraderScope(scope, account)) {
      throw const MarketDataException(
          'تغيّرت جلسة أو حساب cTrader أثناء تحميل الأسعار. أعد المحاولة.');
    }
  }

  void _changeCTraderScope() {
    _ctraderScope++;
    _api.forgetCTraderSymbols();
    forexPrices.clear();
    for (final symbol in tradeSymbols) {
      if (symbol.source == TradeSource.ctrader) {
        _recentQuotes.remove(symbol.code);
      }
    }
  }
  List<CTraderAccount> accounts = const [];
  final Map<String, double> cryptoPrices = {};
  final Map<String, double> forexPrices = {};
  final DateTime Function() _clock;
  final Map<String, ({int dayStartMs, double previousClose})> _dailyReferences = {};

  /// Shared clock for bounded market history checks.
  DateTime marketNowUtc() => _clock().toUtc();

  static DateTime _binanceDayStart(DateTime instant) {
    final utc = instant.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day);
  }

  /// Compare two prices from the same source and the same UTC session.
  /// The broker daily-session cutoff is not supplied by this quote feed,
  /// so cTrader changes remain unavailable rather than guessed.
  MarketDailyChange? dailyChangeFor(TradeSymbol symbol) {
    if (symbol.source != TradeSource.binance) return null;
    final reference = _dailyReferences[symbol.code];
    final last = cryptoPrices[symbol.code];
    if (reference == null || last == null || !last.isFinite || last <= 0 ||
        reference.dayStartMs != _binanceDayStart(_clock()).millisecondsSinceEpoch) {
      return null;
    }
    final amount = last - reference.previousClose;
    final percent = amount / reference.previousClose * 100;
    return amount.isFinite && percent.isFinite ? (amount: amount, percent: percent) : null;
  }

  Future<double?> _previousBinanceClose(TradeSymbol symbol, DateTime dayStart) async {
    try {
      final bars = await _api.binanceCandles(symbol: symbol.code, timeframe: '1D',
        limit: 1, before: dayStart).timeout(const Duration(seconds: 4));
      final expectedOpen = dayStart.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
      if (bars.length != 1 || bars.single.timestamp != expectedOpen) return null;
      final close = bars.single.candle.close;
      return close.isFinite && close > 0 ? close : null;
    } catch (_) {
      // A missing close cannot silently become an open, a rolling 24h number,
      // or an older candle; the last price remains independent.
      return null;
    }
  }

  // Read-only, short-lived source quotes for optional bid/ask scale labels.
  // Changing a chart setting must never trigger a quote/network request.
  final Map<String, MarketQuote> _recentQuotes = {};

  MarketQuote? recentQuoteFor(TradeSymbol symbol) {
    final quote = _recentQuotes[symbol.code];
    if (quote == null || quote.source != symbol.source ||
        (symbol.source == TradeSource.ctrader && !ctraderConnected)) return null;
    try {
      quote.assertFresh(nowMs: DateTime.now().toUtc().millisecondsSinceEpoch);
      return quote;
    } on MarketDataException {
      return null;
    }
  }
  bool busy = false;
  bool loadingQuotes = false;
  String? error;
  StreamSubscription<Uri>? _linksSubscription;

  bool get ctraderConnected => _token != null && accountId != null;
  bool get binanceConnected => cryptoPrices.isNotEmpty;

  Future<void> initialize({bool enableDeepLinks = true}) async {
    try {
      final initialScope = _ctraderScope;
      final saved = await _storage.read(key: _tokenKey);
      if (initialScope == _ctraderScope && saved != null && _token == null) {
        _token = saved;
        _changeCTraderScope();
        await _loadAccounts();
      }
    } catch (_) {
      error = 'تعذر استعادة جلسة cTrader. أعد ربط الحساب إذا لزم.';
      notifyListeners();
    }
    if (enableDeepLinks) {
      try {
        final links = AppLinks();
        _linksSubscription = links.uriLinkStream.listen((uri) => completeOAuth(uri));
        final initial = await links.getInitialLink();
        if (initial != null) await completeOAuth(initial);
      } catch (_) {
        // Some widget test environments have no Android platform channels.
      }
    }
  }

  Future<void> connectCTrader() async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      if (!await _api.supportsFlutterOAuth()) {
        throw const MarketDataException(
          'بوابة cTrader لم تُحدّث بعد لدعم عودة تسجيل الدخول إلى Flutter. '
          'يجب نشر تحديث البوابة أولًا.');
      }
      final random = Random.secure();
      final bytes = List<int>.generate(32, (_) => random.nextInt(256));
      final verifier = base64UrlEncode(bytes).replaceAll('=', '');
      final challenge = base64UrlEncode(sha256.convert(utf8.encode(verifier)).bytes)
          .replaceAll('=', '');
      await _storage.write(key: _pendingKey,
          value: jsonEncode({'verifier': verifier,
            'created': DateTime.now().toUtc().millisecondsSinceEpoch}));
      final start = Uri.parse(_api.gateway).replace(path: '/auth/ctrader/start',
          queryParameters: {'challenge': challenge, 'client': 'flutter'});
      if (!await launchUrl(start, mode: LaunchMode.externalApplication)) {
        throw const MarketDataException('تعذر فتح متصفح تسجيل الدخول.');
      }
    } catch (e) {
      error = e is MarketDataException ? e.message : 'تعذر بدء تسجيل الدخول الآمن إلى cTrader.';
    } finally {busy = false; notifyListeners();}
  }

  bool _processingReturn = false;

  Future<void> completeOAuth(Uri uri) async {
    if (uri.scheme != 'tradelabflutter' || uri.host != 'oauth' ||
        uri.path != '/ctrader' || !uri.hasQuery) return;
    if (_processingReturn) return;
    final startingScope = _ctraderScope;
    final ticket = uri.queryParameters['ticket'];
    if (ticket == null || ticket.isEmpty) return;
    _processingReturn = true;
    String? pendingRecord;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final raw = await _storage.read(key: _pendingKey);
      if (startingScope != _ctraderScope) return;
      pendingRecord = raw;
      if (raw == null) throw const MarketDataException('انتهت محاولة التفويض. ابدأ تسجيل الدخول من جديد.');
      final pending = jsonDecode(raw) as Map<String, dynamic>;
      final age = DateTime.now().toUtc().millisecondsSinceEpoch - (pending['created'] as int);
      if (age < 0 || age > const Duration(minutes: 12).inMilliseconds ||
          pending['verifier'] is! String) {
        throw const MarketDataException('انتهت صلاحية التفويض. أعد ربط الحساب.');
      }
      final issued = await _api.redeem(ticket: ticket, verifier: pending['verifier'] as String);
      // Verify account access before activating a token or claiming connection.
      final authorized = await _api.accounts(issued);
      if (authorized.isEmpty) throw const MarketDataException('لا توجد حسابات cTrader مصرح بها.');
      if (startingScope != _ctraderScope) return;
      final previous = accountId;
      await _storage.write(key: _tokenKey, value: issued);
      if (startingScope != _ctraderScope) return;
      _changeCTraderScope();
      _token = issued;
      accounts = authorized;
      accountId = authorized.any((a) => a.id == previous)
          ? previous : authorized.first.id;
    } catch (e) {
      error = e is MarketDataException ? e.message : 'فشل تأكيد تسجيل الدخول. حاول مرة أخرى.';
    } finally {
      // Never clean up a record that could not be read or belongs to a newer attempt.
      try {
        if (pendingRecord != null &&
            await _storage.read(key: _pendingKey) == pendingRecord) {
          await _storage.delete(key: _pendingKey);
        }
      } on Object {
        error ??= 'تعذر إنهاء محاولة التفويض محليًا. تحقق من التخزين الآمن.';
      }
      _processingReturn = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _loadAccounts() async {
    final token = _token;
    if (token == null) return;
    final scope = _ctraderScope;
    try {
      final available = await _api.accounts(token);
      // cTrader can authorize several live/demo broker accounts. Never
      // silently switch back to the first (possibly demo) account on
      // app restart, token refresh, or an OAuth reconnection.
      String? preferred;
      try {
        preferred = await _storage.read(key: _selectedAccountKey);
      } catch (_) {
        // Secure preference failure cannot alter broker authenticity.
      }
      if (scope != _ctraderScope || _token == null) return;
      final current = accountId;
      final selected = available.any((a) => a.id == current)
          ? current
          : available.any((a) => a.id == preferred) ? preferred : null;
      accounts = available;
      accountId = accounts.isEmpty ? null : selected ?? accounts.first.id;
      if (accountId != current) _changeCTraderScope();
      if (accounts.isEmpty) {
        error = 'لا توجد حسابات cTrader متاحة لهذا التفويض.';
      }
    } on MarketDataException catch (e) {
      if (scope != _ctraderScope) return;
      if (e.sessionExpired) {
        await disconnect();
      } else {error = e.message;}
    } finally {notifyListeners();}
  }

  void chooseAccount(String id) {
    if (accountId != id && accounts.any((a) => a.id == id)) {
      accountId = id;
      unawaited(_storage.write(
        key: _selectedAccountKey, value: id,
      ).then<void>((_) {}, onError: (Object _, StackTrace __) {}));
      _changeCTraderScope();
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    _token = null;
    accountId = null;
    accounts = const [];
    _changeCTraderScope();
    await _storage.delete(key: _tokenKey);
    await _storage.delete(key: _pendingKey);
    await _storage.delete(key: _selectedAccountKey);
    notifyListeners();
  }

  void _onRefreshedToken(String requestToken, String newToken) {
    if (_token != requestToken || newToken == requestToken) return;
    _token = newToken;
    unawaited(_storage.write(key: _tokenKey, value: newToken)
        .then<void>((_) {}, onError: (Object _, StackTrace __) {}));
  }

  Future<List<MarketBar>> history(TradeSymbol symbol, String timeframe,
      {DateTime? before}) async {
    if (symbol.source == TradeSource.binance) {
      return _api.binanceCandles(symbol: symbol.code, timeframe: timeframe, before: before);
    }
    if (!ctraderConnected) throw const MarketDataException('اربط حساب cTrader لعرض أسعار الذهب والفوركس.');
    final account = accountId!;
    final scope = _ctraderScope;
    final bars = await _api.ctraderCandles(token: _token!, accountId: account,
        symbol: symbol.code, timeframe: timeframe,
        before: before ?? DateTime.now().toUtc());
    _requireCTraderScope(scope, account);
    return bars;
  }

  /// The next older page must contain the candle that closes one
  /// millisecond before the earliest loaded open. Binance already applies
  /// an exclusive close-time boundary; cTrader bounds opens inclusively.
  Future<List<MarketBar>> historyBeforeOpen(
      TradeSymbol symbol, String timeframe, int earliestOpenMs) =>
    history(symbol, timeframe, before: DateTime.fromMillisecondsSinceEpoch(
        symbol.source == TradeSource.binance ? earliestOpenMs : earliestOpenMs - 1,
        isUtc: true));

  Future<ReplayIntrabarWindow> replayIntrabarWindow(TradeSymbol symbol,
      String timeframe, MarketBar parent, {required String interval,
      required int? previousChartTimestamp}) => ReplayIntrabarWindow.loadBinance(
    api: _api, symbol: symbol, timeframe: timeframe, parent: parent,
    interval: interval, previousChartTimestamp: previousChartTimestamp);

  /// Poll only closed broker Trendbars since the last displayed candle.
  /// Includes the last candle so conflicting historical OHLC is detected.
  Future<List<MarketBar>> closedCandlesSince(
      TradeSymbol symbol, String timeframe, int lastBarTimestampMs) async {
    final account = accountId;
    final scope = _ctraderScope;
    final token = _token;
    if (symbol.source != TradeSource.ctrader ||
        account == null || token == null) {
      throw const MarketDataException(
          'تحديث الشموع يتطلب حساب cTrader مرتبطًا.');
    }
    final now=DateTime.now().toUtc();
    // A long suspension may put the old candle outside the provider's
    // bounded query window. Start with its latest page; the chart recovers
    // the missing pages before accepting any newly returned candle.
    final withinWindow=now.millisecondsSinceEpoch-lastBarTimestampMs <=
        MarketApi.ctraderCandleLookback(timeframe).inMilliseconds;
    final bars = await _api.ctraderCandles(
      token: token,
      accountId: account,
      symbol: symbol.code,
      timeframe: timeframe,
      before: now,
      fromTimestampMs: withinWindow?lastBarTimestampMs:null,
    );
    _requireCTraderScope(scope, account);
    return bars;
  }

  Future<List<MarketTick>> rangeTicks(TradeSymbol symbol, {DateTime? before}) async {
    if (symbol.source != TradeSource.ctrader || !ctraderConnected) {
      throw const MarketDataException('شموع المدى تتطلب تيكات BID حقيقية من cTrader.');
    }
    final account = accountId!;
    final scope = _ctraderScope;
    final ticks = await _api.ctraderBidTicks(token: _token!, accountId: account,
        symbol: symbol.code, before: before ?? DateTime.now().toUtc());
    _requireCTraderScope(scope, account);
    return ticks;
  }

  /// Refresh just the uncovered interval after a cached six-day window.
  /// The connected account is captured and rechecked to avoid displaying
  /// another account's BID ticks after a broker account switch.
  Future<List<MarketTick>> rangeTicksBetween(
    TradeSymbol symbol, {
    required int fromMs,
    required int toMs,
  }) async {
    final account = accountId;
    final scope = _ctraderScope;
    final token = _token;
    if (symbol.source != TradeSource.ctrader ||
        account == null || token == null) {
      throw const MarketDataException(
          'تحديث شموع المدى يتطلب اتصال cTrader صالحًا.');
    }
    final ticks = await _api.ctraderBidTicksRange(
      token: token,
      accountId: account,
      symbol: symbol.code,
      fromMs: fromMs,
      toMs: toMs,
    );
    _requireCTraderScope(scope, account);
    return ticks;
  }

  /// Standalone synthetic projection; no order, Pine, or UI caller uses it
  /// as a market stream. Reject pre-return if the account generation changed.
  Future<CTraderBidRenkoSnapshot> historicalBidRenko(
    TradeSymbol symbol, {
    required int fromMs, required int toMs, required int boxTicks,
    required int maxBricks,
  }) {
    final account = accountId;
    final scope = _ctraderScope;
    final token = _token;
    if (symbol.source != TradeSource.ctrader || account == null || token == null ||
        !accounts.any((a) => a.id == account && !a.isLive)) {
      throw const MarketDataException('يتطلب Renko تاريخ BID موثّقًا من حساب cTrader تجريبي.');
    }
    return CTraderBidRenko.load(
      _api, token: token, accountId: account, symbol: symbol.code,
      fromMs: fromMs, toMs: toMs, boxTicks: boxTicks, maxBricks: maxBricks,
      assertCurrent: () => _requireCTraderScope(scope, account),
    );
  }

  Future<double> pointSize(TradeSymbol symbol) async {
    if (!ctraderConnected || symbol.source != TradeSource.ctrader) {
      throw const MarketDataException('يلزم ربط cTrader لدقة تسعير شموع المدى.');
    }
    final account = accountId!;
    final scope = _ctraderScope;
    final point = await _api.ctraderPointSize(
      token: _token!, accountId: account, symbol: symbol.code);
    _requireCTraderScope(scope, account);
    return point;
  }

  /// Returns a fresh source quote on demand; never submits broker orders.
  Future<MarketQuote> paperQuote(TradeSymbol symbol) async {
    if (symbol.source == TradeSource.binance) {
      final quote = await _api.binanceQuote(symbol.code);
      _recentQuotes[symbol.code] = quote;
      notifyListeners();
      return quote;
    }
    final account = accountId;
    final scope = _ctraderScope;
    final token = _token;
    if (!ctraderConnected || token == null || account == null) {
      throw const MarketDataException('اربط حساب cTrader للحصول على سعر فعلي للصفقة التجريبية.');
    }
    final quote = await _api.ctraderQuote(token: token,
      accountId: account, symbol: symbol.code);
    _requireCTraderScope(scope, account);
    _recentQuotes[symbol.code] = quote;
    notifyListeners();
    return quote;
  }

  Future<void> refreshQuotes() async {
    if (loadingQuotes) return;
    loadingQuotes = true;
    notifyListeners();
    final requestedAccount = accountId;
    final requestedScope = _ctraderScope;
    await Future.wait(tradeSymbols.map((symbol) async {
      try {
        if (symbol.source == TradeSource.binance) {
          final day = _binanceDayStart(_clock());
          final reference = _previousBinanceClose(symbol, day);
          final price = await _api.binancePrice(symbol.code);
          final previousClose = await reference;
          cryptoPrices[symbol.code] = price;
          if (previousClose != null && _binanceDayStart(_clock()) == day) {
            _dailyReferences[symbol.code] = (
              dayStartMs: day.millisecondsSinceEpoch, previousClose: previousClose);
          } else {
            _dailyReferences.remove(symbol.code);
          }
        } else if (requestedAccount != null &&
            _matchesCTraderScope(requestedScope, requestedAccount)) {
          final quote = await _api.ctraderQuote(
              token: _token!, accountId: requestedAccount, symbol: symbol.code);
          if (_matchesCTraderScope(requestedScope, requestedAccount)) {
            forexPrices[symbol.code] = quote.bid;
            _recentQuotes[symbol.code] = quote;
          }
        }
      } catch (_) {
        if (symbol.source == TradeSource.binance) {
          cryptoPrices.remove(symbol.code);
          _dailyReferences.remove(symbol.code);
          _recentQuotes.remove(symbol.code);
        } else if (_matchesCTraderScope(requestedScope, requestedAccount)) {
          forexPrices.remove(symbol.code);
          _recentQuotes.remove(symbol.code);
        }
      }
    }));
    loadingQuotes = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _linksSubscription?.cancel();
    _api.close();
    super.dispose();
  }
}
