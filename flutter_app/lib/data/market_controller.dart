import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import 'market_api.dart';
import 'tradelab_data.dart';
import 'ctrader_session_token_write_queue.dart';

/// Owns authentication and explicit source states; never fabricates a quote.
class MarketController extends ChangeNotifier {
  MarketController({MarketApi? api, FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage() {
    _api = api ?? MarketApi();
    // Keep authorization rotation wired for BOTH default and injected APIs.
    // A custom MarketApi HTTP client must not silently disable the broker
    // token refresh that the production controller is responsible for.
    _api.onSessionRefresh = _onRefreshedToken;
  }

  late final MarketApi _api;
  final FlutterSecureStorage _storage;
  static const _tokenKey = 'tradelab_flutter_ctrader_session';
  late final CTraderSessionTokenWriteQueue _sessionWrites =
      CTraderSessionTokenWriteQueue((token) => token == null
          ? _storage.delete(key: _tokenKey)
          : _storage.write(key: _tokenKey, value: token));
  bool _replacingOAuthAuthorization = false;
  static const _selectedAccountKey = 'tradelab_flutter_ctrader_selected_account';
  // Account choices can be changed A -> B -> A very quickly on Android.
  // Serialize preference writes so an earlier slow operation never wins.
  late final CTraderSerializedSecureValueWriteQueue _accountSelectionWrites =
      CTraderSerializedSecureValueWriteQueue((account) => account == null
          ? _storage.delete(key: _selectedAccountKey)
          : _storage.write(key: _selectedAccountKey, value: account));
  static const _pendingKey = 'tradelab_flutter_oauth_pending';
  String? _token;
  String? accountId;
  List<CTraderAccount> accounts = const [];
  final Map<String, double> cryptoPrices = {};
  final Map<String, double> forexPrices = {};
  // Read-only, short-lived source quotes for optional bid/ask scale labels.
  // Changing a chart setting must never trigger a quote/network request.
  final Map<String, MarketQuote> _recentQuotes = {};
  // A broker may switch A -> B -> A while the first request is still in
  // flight. Matching account IDs alone cannot validate that old response.
  int _quoteAccountEpoch = 0;

  /// Changes whenever broker authorization or the selected account changes,
  /// including A -> B -> A and OAuth re-link to the SAME account number.
  /// Token rotation for an unchanged session does not invalidate history.
  int get ctraderAuthorizationRevision => _quoteAccountEpoch;

  void _assertCurrentCTraderRead(
      String account, int revision, String errorMessage) {
    if (_replacingOAuthAuthorization ||
        !ctraderConnected || accountId != account ||
        _quoteAccountEpoch != revision) {
      throw MarketDataException(errorMessage);
    }
  }

  void _invalidateCTraderQuoteSession() {
    _quoteAccountEpoch++;
    forexPrices.clear();
    _recentQuotes.removeWhere((_, quote) => quote.source == TradeSource.ctrader);
  }

  /// Markets and the chart can request the same source price concurrently.
  /// Keep the broker's newest timestamp instead of allowing a late response
  /// from an older request to roll the displayed BID/ASK backwards.
  MarketQuote _rememberNewestQuote(MarketQuote incoming) {
    final previous = _recentQuotes[incoming.symbol];
    if (previous != null && previous.source == incoming.source &&
        previous.timestampMs >= incoming.timestampMs) {
      return previous;
    }
    _recentQuotes[incoming.symbol] = incoming;
    return incoming;
  }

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
  bool binanceRefreshAttempted = false;
  final Map<String, String> _binanceRefreshFailures = {};
  Map<String, String> get binanceRefreshFailures =>
      Map.unmodifiable(_binanceRefreshFailures);
  DateTime? binanceLastRefreshAt;

  Future<void> initialize({bool enableDeepLinks = true}) async {
    try {
      _token = await _storage.read(key: _tokenKey);
      if (_token != null) await _loadAccounts();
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

  Future<void> completeOAuth(Uri uri) async {
    if (uri.scheme != 'tradelabflutter' || uri.host != 'oauth' ||
        uri.path != '/ctrader' || !uri.hasQuery) return;
    final ticket = uri.queryParameters['ticket'];
    if (ticket == null || ticket.isEmpty) return;
    busy = true;
    _replacingOAuthAuthorization = true;
    error = null;
    notifyListeners();
    try {
      final raw = await _storage.read(key: _pendingKey);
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
      // Keep the user's currently selected LIVE broker when the new OAuth
      // grant still authorizes it. Otherwise choose the first permitted
      // account rather than reviving an unapproved stored preference.
      final chosenAccount = authorized.any((item) => item.id == accountId)
          ? accountId! : authorized.first.id;
      _api.forgetCTraderSymbols();
      // A newly authorized session must never inherit BID/ASK from the old
      // token, including when the selected account number is unchanged.
      _invalidateCTraderQuoteSession();
      // Complete earlier, possibly slow token-rotation writes BEFORE the
      // new OAuth credential is persisted. Incoming old-session headers are
      // ignored throughout re-authorization.
      await _sessionWrites.persist(issued);
      _token = issued;
      accounts = authorized;
      accountId = chosenAccount;
      try {
        // This preference write follows any still-pending A->B->A tap, so
        // a stale choice cannot override the confirmed OAuth account.
        await _accountSelectionWrites.persist(chosenAccount);
      } catch (_) {
        // Authentication succeeded, but a failure to save the preference
        // must be clearly reported without falsely disconnecting the user.
        error = 'تم ربط cTrader، لكن تعذر حفظ الحساب المختار على الجهاز.';
      }
    } catch (e) {
      error = e is MarketDataException ? e.message : 'فشل تأكيد تسجيل الدخول. حاول مرة أخرى.';
    } finally {
      // A secure-storage failure while deleting the temporary PKCE challenge
      // must not leave all market history permanently blocked behind a
      // lingering "OAuth replacement in progress" gate.
      try {
        await _storage.delete(key: _pendingKey);
      } catch (_) {
        error ??= 'تعذر تنظيف محاولة تفويض cTrader المؤقتة من التخزين الآمن.';
      } finally {
        _replacingOAuthAuthorization = false;
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadAccounts() async {
    final token = _token;
    if (token == null) return;
    try {
      accounts = await _api.accounts(token);
      // cTrader can authorize several live/demo broker accounts. Never
      // silently switch back to the first (possibly demo) account on
      // app restart, token refresh, or an OAuth reconnection.
      String? preferred;
      try {
        preferred = await _storage.read(key: _selectedAccountKey);
      } catch (_) {
        // Secure preference failure cannot alter broker authenticity.
      }
      final current = accountId;
      final selected = accounts.any((a) => a.id == current)
          ? current
          : accounts.any((a) => a.id == preferred)
              ? preferred : null;
      final nextAccount = accounts.isEmpty ? null : selected ?? accounts.first.id;
      if (nextAccount != accountId) _invalidateCTraderQuoteSession();
      accountId = nextAccount;
      _api.forgetCTraderSymbols();
      if (accounts.isEmpty) {
        error = 'لا توجد حسابات cTrader متاحة لهذا التفويض.';
      }
    } on MarketDataException catch (e) {
      if (e.sessionExpired) {
        await disconnect();
      } else {error = e.message;}
    } finally {notifyListeners();}
  }

  void chooseAccount(String id) {
    if (accounts.any((a) => a.id == id)) {
      accountId = id;
      unawaited(_accountSelectionWrites.persist(id).then<void>(
          (_) {}, onError: (Object _, StackTrace __) {}));
      _api.forgetCTraderSymbols();
      _invalidateCTraderQuoteSession();
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    _token = null;
    accountId = null;
    accounts = const [];
    _invalidateCTraderQuoteSession();
    _api.forgetCTraderSymbols();
    // A queued refresh write cannot finish AFTER logout and restore the
    // stale credential: deletion waits for all earlier secure writes.
    await _sessionWrites.persist(null);
    await _storage.delete(key: _pendingKey);
    // The last selected-account write may still be in progress; logout
    // must remove it AFTER all earlier account choices have finished.
    await _accountSelectionWrites.persist(null);
    notifyListeners();
  }

  void _onRefreshedToken(String newToken, String requestToken) {
    // A late old-session HTTP response must not restore a disconnected
    // OAuth credential or replace a newly authorized session's token.
    if (_replacingOAuthAuthorization ||
        _token == null || _token != requestToken || newToken.isEmpty) {
      return;
    }
    _token = newToken;
    // A failed best-effort rotation write must not create an unhandled
    // asynchronous error; the next logout/re-link operation still proceeds
    // through the serialization barrier.
    unawaited(_sessionWrites.persist(newToken).then<void>(
      (_) {}, onError: (Object _, StackTrace __) {}));
  }

  Future<List<MarketBar>> history(TradeSymbol symbol, String timeframe,
      {DateTime? before}) async {
    if (symbol.source == TradeSource.binance) {
      return _api.binanceCandles(symbol: symbol.code, timeframe: timeframe, before: before);
    }
    final account = accountId;
    final token = _token;
    final revision = _quoteAccountEpoch;
    if (account == null || token == null) {
      throw const MarketDataException(
          'اربط حساب cTrader لعرض أسعار الذهب والفوركس.');
    }
    final bars = await _api.ctraderCandles(
        token: token, accountId: account,
        symbol: symbol.code, timeframe: timeframe,
        before: before ?? DateTime.now().toUtc());
    _assertCurrentCTraderRead(account, revision,
        'تغيّر تفويض cTrader أثناء تحميل الشموع. أعد المحاولة.');
    return bars;
  }

  /// Poll only closed broker Trendbars since the last displayed candle.
  /// Includes the last candle so conflicting historical OHLC is detected.
  Future<List<MarketBar>> closedCandlesSince(
      TradeSymbol symbol, String timeframe, int lastBarTimestampMs) async {
    final account = accountId;
    final token = _token;
    final revision = _quoteAccountEpoch;
    if (symbol.source != TradeSource.ctrader ||
        account == null || token == null) {
      throw const MarketDataException(
          'تحديث الشموع يتطلب حساب cTrader مرتبطًا.');
    }
    final bars = await _api.ctraderCandles(
      token: token,
      accountId: account,
      symbol: symbol.code,
      timeframe: timeframe,
      before: DateTime.now().toUtc(),
      fromTimestampMs: lastBarTimestampMs,
    );
    _assertCurrentCTraderRead(account, revision,
        'تغيّر تفويض cTrader أثناء تحديث الشموع. أعد المحاولة.');
    return bars;
  }

  Future<List<MarketTick>> rangeTicks(
      TradeSymbol symbol, {DateTime? before}) async {
    final account = accountId;
    final token = _token;
    final revision = _quoteAccountEpoch;
    if (symbol.source != TradeSource.ctrader ||
        account == null || token == null) {
      throw const MarketDataException(
          'شموع المدى تتطلب تيكات BID حقيقية من cTrader.');
    }
    final ticks = await _api.ctraderBidTicks(
        token: token, accountId: account,
        symbol: symbol.code, before: before ?? DateTime.now().toUtc());
    _assertCurrentCTraderRead(account, revision,
        'تغيّر تفويض cTrader أثناء تحميل تاريخ BID. أعد المحاولة.');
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
    final token = _token;
    final revision = _quoteAccountEpoch;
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
    _assertCurrentCTraderRead(account, revision,
        'تغيّر تفويض cTrader أثناء تحديث تيكات المدى. أعد المحاولة.');
    return ticks;
  }

  Future<double> pointSize(TradeSymbol symbol) async {
    final account = accountId;
    final token = _token;
    final revision = _quoteAccountEpoch;
    if (account == null || token == null ||
        symbol.source != TradeSource.ctrader) {
      throw const MarketDataException(
          'يلزم ربط cTrader لدقة تسعير شموع المدى.');
    }
    final point = await _api.ctraderPointSize(
        token: token, accountId: account, symbol: symbol.code);
    _assertCurrentCTraderRead(account, revision,
        'تغيّر تفويض cTrader أثناء تحميل دقة الرمز. أعد المحاولة.');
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
    final token = _token;
    final quoteEpoch = _quoteAccountEpoch;
    if (!ctraderConnected || token == null || account == null) {
      throw const MarketDataException('اربط حساب cTrader للحصول على سعر فعلي للصفقة التجريبية.');
    }
    final quote = await _api.ctraderQuote(token: token,
      accountId: account, symbol: symbol.code);
    if (accountId != account || _token == null ||
        quoteEpoch != _quoteAccountEpoch) {
      throw const MarketDataException('تغير حساب cTrader أثناء طلب السعر. أعد المحاولة.');
    }
    final newest = _rememberNewestQuote(quote);
    notifyListeners();
    return newest;
  }

  Future<void> refreshQuotes() async {
    if (loadingQuotes) return;
    loadingQuotes = true;
    _binanceRefreshFailures.clear();
    notifyListeners();
    final requestedAccount = accountId;
    final requestedQuoteEpoch = _quoteAccountEpoch;
    await Future.wait(tradeSymbols.map((symbol) async {
      try {
        if (symbol.source == TradeSource.binance) {
          cryptoPrices[symbol.code] = await _api.binancePrice(symbol.code);
        } else if (ctraderConnected && requestedAccount != null) {
          final quote = await _api.ctraderQuote(
              token: _token!, accountId: requestedAccount, symbol: symbol.code);
          if (ctraderConnected && accountId == requestedAccount &&
              requestedQuoteEpoch == _quoteAccountEpoch) {
            // A concurrent chart quote may have completed more recently.
            final newest = _rememberNewestQuote(quote);
            forexPrices[symbol.code] = newest.bid;
          }
        }
      } catch (e) {
        if (symbol.source == TradeSource.binance) {
          cryptoPrices.remove(symbol.code);
          _binanceRefreshFailures[symbol.code] = e is MarketDataException
              ? e.message : 'تعذر الاتصال بمصدر Binance';
        } else if (accountId == requestedAccount &&
            requestedQuoteEpoch == _quoteAccountEpoch) {
          // A failed batch request must not erase a newer valid quote
          // returned by the chart while the batch was in flight.
          final stillFresh = recentQuoteFor(symbol);
          if (stillFresh != null) {
            forexPrices[symbol.code] = stillFresh.bid;
          } else {
            forexPrices.remove(symbol.code);
            _recentQuotes.remove(symbol.code);
          }
        }
      }
    }));
    binanceRefreshAttempted = true;
    binanceLastRefreshAt = DateTime.now();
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
