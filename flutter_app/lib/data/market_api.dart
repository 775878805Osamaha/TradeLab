import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, SocketException;

import 'package:http/http.dart' as http;

import 'tradelab_data.dart';
import 'ctrader_closed_bar_cutoff.dart';

/// The only permitted providers: cTrader for forex/gold, Binance for crypto.
/// No demo, fallback feed, or OHLC-derived ticks are permitted here.
class MarketApi {
  MarketApi({http.Client? client, this.gateway = 'https://tradelab-vercel-gateway.vercel.app',
    this.onSessionRefresh}) : _client = client ?? http.Client();

  final http.Client _client;
  final String gateway;
  final void Function(String requestToken, String refreshedToken)? onSessionRefresh;
  // Coalesce simultaneous symbol requests only within the current OAuth
  // session. cTrader symbol IDs are not portable across brokers/servers.
  final Map<String, Future<Map<String, int>>> _symbolLists = {};
  String? _symbolListToken;

  void forgetCTraderSymbols() {
    _symbolLists.clear();
    _symbolListToken = null;
  }

  void close() => _client.close();

  Future<Map<String, dynamic>> _json(Uri url, {String? token, Object? body, bool Function()? retryReadIf}) async {
    final headers = <String, String>{'Accept': 'application/json'};
    if (token != null) headers['Authorization'] = 'Bearer $token';
    if (body != null) headers['Content-Type'] = 'application/json';
    Future<http.Response> get() =>
        _client.get(url, headers: headers).timeout(const Duration(seconds: 22));
    Future<http.Response> read() async {
      final elapsed = Stopwatch()..start();
      try {
        return await get();
      } on http.ClientException {
        // A single retry only for an early transport failure on an opted-in
        // read. Never retry a timeout, HTTP response, or OAuth mutation.
        if (retryReadIf == null ||
            elapsed.elapsed >= const Duration(seconds: 2) ||
            !retryReadIf()) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 180));
        if (!retryReadIf()) rethrow;
        return get();
      }
    }
    final http.Response response;
    try {
      response = body == null
          ? await read()
          : await _client.post(url, headers: headers, body: jsonEncode(body))
              .timeout(const Duration(seconds: 22));
    } catch (_) {
      throw const MarketDataException('تعذر الوصول إلى مصدر السوق. تحقق من الإنترنت وأعد المحاولة.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (response.statusCode == 401) {
        throw const MarketDataException('انتهت جلسة cTrader. أعد ربط الحساب.', sessionExpired: true);
      }
      // The backend returns bounded public reason codes only. Never
      // expose raw cTrader responses, private account identifiers or tokens.
      String? reason;
      try {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['error'] is String) {
          reason = data['error'] as String;
        }
      } catch (_) {}
      if (url.path == '/v1/ticks') {
        if (reason == 'ctrader_tick_history_unusable') {
          throw const MarketDataException(
            'أعاد cTrader تيكات BID غير مكتملة أو غير متسقة. '
            'لم نعرض شموع مدى غير موثقة.');
        }
        if (reason == 'ctrader_broker_rejected_request') {
          throw const MarketDataException(
            'رفض وسيط cTrader طلب تاريخ تيكات BID. '
            'تحقق من دعم الوسيط للرمز XAUUSD وتاريخ التيكات.');
        }
        if (reason == 'ctrader_response_timeout') {
          throw const MarketDataException(
            'انتهت مهلة رد cTrader على طلب تيكات المدى. '
            'أعد المحاولة أو اختر حجم مدى أصغر.');
        }
        if (reason == 'ctrader_connection_failed' ||
            reason == 'ctrader_broker_unavailable') {
          throw const MarketDataException(
            'تعذر اتصال البوابة بخادم cTrader لجلب تيكات المدى. '
            'تحقق من الاتصال وأعد المحاولة.');
        }
      }
      if (url.path == '/v1/candles') {
        if (reason == 'ctrader_candle_history_unusable') {
          throw const MarketDataException(
              'وصلت شموع غير متسقة من cTrader. '
              'لم يتم عرض أسعار غير موثوقة؛ أعد تحميل الشارت.');
        }
        if (reason == 'ctrader_broker_rejected_request') {
          throw const MarketDataException(
              'رفض وسيط cTrader طلب تاريخ الشموع. '
              'تحقق من الحساب والرمز والإطار الزمني.');
        }
        if (reason == 'invalid_request') {
          throw const MarketDataException(
              'رفضت بوابة cTrader نطاق طلب الشموع. '
              'يلزم تحديث التطبيق أو إعادة اختيار الإطار.');
        }
      }
      throw MarketDataException(
          'فشل الاتصال بالمصدر (${response.statusCode}). أعد المحاولة.');
    }
    try {
      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) throw const FormatException();
      final refreshed = response.headers['x-tradelab-session'];
      if (token != null && refreshed != null && refreshed.isNotEmpty) {
        onSessionRefresh?.call(token, refreshed);
      }
      return data;
    } catch (_) {
      throw const MarketDataException('أعاد مصدر السوق استجابة غير صالحة.');
    }
  }

  Uri _gateway(String path, Map<String, String> query) =>
      Uri.parse(gateway).replace(path: path, queryParameters: query.isEmpty ? null : query);

  Future<bool> supportsFlutterOAuth() async {
    try {
      final status = await _json(_gateway('/healthz', {}));
      return status['flutterOAuthSupported'] == true && status['authEnabled'] == true;
    } catch (_) {return false;}
  }

  Future<String> redeem({required String ticket, required String verifier}) async {
    final data = await _json(_gateway('/auth/ctrader/redeem', {}),
      body: {'ticket': ticket, 'verifier': verifier});
    if (data['permission'] != 'read_only' || data['sessionToken'] is! String ||
        (data['sessionToken'] as String).isEmpty) {
      throw const MarketDataException('لم يتم تأكيد صلاحية القراءة فقط من cTrader.');
    }
    return data['sessionToken'] as String;
  }

  Future<List<CTraderAccount>> accounts(String token) async {
    final data = await _json(_gateway('/v1/accounts', {}), token: token);
    final entries = data['accounts'];
    if (entries is! List) throw const MarketDataException('قائمة حسابات cTrader غير صالحة.');
    return entries.map((item) {
      if (item is! Map || !RegExp(r'^[1-9][0-9]*$').hasMatch('${item['accountId']}')) {
        throw const MarketDataException('بيانات حساب cTrader غير صالحة.');
      }
      return CTraderAccount('${item['accountId']}', '${item['broker'] ?? ''}', item['isLive'] == true);
    }).toList(growable: false);
  }

  /// Actual broker catalog, isolated by OAuth token and selected account.
  /// Keys are canonical provider codes; suffixes are never guessed or removed.
  Future<Map<String, int>> ctraderSymbolCatalog({
    required String token,
    required String accountId,
  }) async {
    if (_symbolListToken != token) {
      _symbolLists.clear();
      _symbolListToken = token;
    }
    final pending = _symbolLists.putIfAbsent(accountId,
        () => _fetchSymbolList(token: token, accountId: accountId));
    try {
      return await pending;
    } catch (_) {
      if (identical(_symbolLists[accountId], pending)) {
        _symbolLists.remove(accountId);
      }
      rethrow;
    }
  }

  Future<int> symbolId({required String token, required String accountId,
    required String symbol}) async {
    final catalog = await ctraderSymbolCatalog(token: token, accountId: accountId);
    final id = catalog[_normalizeCTraderSymbol(symbol)];
    if (id != null) return id;
    throw MarketDataException('رمز $symbol غير متاح لدى وسيط حساب cTrader المحدد.');
  }

  static String _normalizeCTraderSymbol(String symbol) =>
      symbol.trim().toUpperCase().replaceAll('/', '');

  Future<Map<String, int>> _fetchSymbolList({required String token,
    required String accountId}) async {
    final data = await _json(_gateway('/v1/symbols', {'accountId': accountId}), token: token);
    if (data.containsKey('accountId') && '${data['accountId']}' != accountId) {
      throw const MarketDataException('قائمة رموز cTrader لا تخص الحساب المحدد.');
    }
    final entries = data['symbols'];
    if (entries is! List) throw const MarketDataException('قائمة رموز cTrader غير صالحة.');
    final ids = <String, int>{};
    final ambiguous = <String>{};
    for (final item in entries) {
      if (item is! Map || item['archived'] == true) continue;
      final rawName = item['symbolName'] ?? item['name'];
      if (rawName is! String) continue;
      final name = _normalizeCTraderSymbol(rawName);
      final id = int.tryParse('${item['symbolId']}');
      if (name.isEmpty || id == null || id <= 0 || ambiguous.contains(name)) continue;
      final previous = ids[name];
      if (previous != null && previous != id) {
        ids.remove(name);
        ambiguous.add(name);
        continue;
      }
      ids[name] = id;
    }
    return Map.unmodifiable(ids);
  }

  /// cTrader Trendbars are broker OHLC, not Range candles or synthetic
  /// approximations. Fetch a bounded interval of at most 900 bar slots, so
  /// the broker's 1000-bar response cap cannot silently hide recent M1 data.
  ///
  /// Never show the still-forming candle as if its OHLC were finalized.
  static Duration ctraderCandleLookback(String timeframe) {
    final minutes = CTraderClosedBarCutoff.intradayMinutes(timeframe) ??
        switch (timeframe) {
          '1D' => 1440, '1W' => 10080, '1M' => 43200,
          _ => throw const MarketDataException('إطار زمني غير مدعوم'),
        };
    final maxWindow = const Duration(days: 89).inMilliseconds;
    final capped = minutes * 60000 * 900;
    return Duration(milliseconds: capped < maxWindow ? capped : maxWindow);
  }

  Future<List<MarketBar>> ctraderCandles({
    required String token,
    required String accountId,
    required String symbol,
    required String timeframe,
    required DateTime before,
    int? fromTimestampMs,
    int maxBars = 900,
    bool olderPage = false,
    bool Function()? retryReadIf,
  }) async {
    if (maxBars < 1 ||
        maxBars > (olderPage ? 128 : 900) ||
        (olderPage && fromTimestampMs != null)) {
      throw const MarketDataException('عدد شموع cTrader المطلوب غير صالح.');
    }
    // cTrader Open API ProtoOATrendbarPeriod (all 14 official periods).
    // https://help.ctrader.com/open-api/model-messages/#protooatrendbarperiod
    final period = switch (timeframe) {
      '1m' => 'M1', '2m' => 'M2', '3m' => 'M3', '4m' => 'M4',
      '5m' => 'M5', '10m' => 'M10', '15m' => 'M15', '30m' => 'M30',
      '1h' => 'H1', '4h' => 'H4', '12h' => 'H12',
      '1D' => 'D1', '1W' => 'W1', '1M' => 'MN1',
      _ => throw const MarketDataException('إطار زمني غير مدعوم'),
    };
    final id = await symbolId(token: token, accountId: accountId,
        symbol: symbol);
    if (retryReadIf != null && !retryReadIf()) {
      throw const MarketDataException('تم إلغاء طلب شموع cTrader.');
    }
    final requestedEnd = before.toUtc().millisecondsSinceEpoch;
    final frame = ctraderCandleLookback(timeframe);
    // Intraday time frames have exact minute boundaries. Historical
    // Trendbars may include the active bar; exclude it from backtest/Replay.
    final frameMinutes = CTraderClosedBarCutoff.intradayMinutes(timeframe);
    // Broker nominal day/week/month opens can precede UTC boundaries.
    // Apply a conservative calendar guard before broker paging so Replay
    // never assumes that midnight UTC proves the most recent bar has closed.
    final closedEnd = CTraderClosedBarCutoff.conservativeLatestAllowedOpenMs(
        timeframe, DateTime.now().toUtc());
    final endMs = requestedEnd < closedEnd ? requestedEnd : closedEnd;
    final startMs = fromTimestampMs ??
        endMs - frame.inMilliseconds;
    if (startMs < 0 || endMs < startMs ||
        endMs - startMs > frame.inMilliseconds) {
      throw const MarketDataException('فترة الشموع المطلوبة غير صالحة.');
    }
    final data = await _json(_gateway('/v1/candles', {
      'accountId': accountId, 'symbolId': '$id', 'period': period,
      'from': '$startMs', 'to': '$endMs', 'count': '$maxBars',
      if (olderPage) 'page': 'older',
    }), token: token, retryReadIf: retryReadIf);
    if (data['source'] != 'ctrader' || data['period'] != period ||
        '${data['symbolId']}' != '$id' ||
        '${data['accountId']}' != accountId) {
      throw const MarketDataException('لم يتم التحقق من مصدر شموع cTrader.');
    }
    if (data['hasMore'] is! bool) {
      throw const MarketDataException(
          'لم يتم التحقق من حالة صفحات شموع cTrader.');
    }
    // cTrader may reject the requested time span and accept the documented
    // count-back form (count + toTimestamp without fromTimestamp). Genuine
    // weekend/holiday candles can then precede our requested lower bound.
    // The gateway explicitly marks that fallback; all broker provenance,
    // strict chronological order and the upper time limit still apply.
    if ((olderPage || data['queryMode'] != null) &&
        data['queryMode'] != 'count_back') {
      throw const MarketDataException('صيغة صفحة شموع cTrader غير معروفة.');
    }
    final bars = parseVerifiedBars(data['candles'],
        sourceType: TradeSource.ctrader,
        minTime: data['queryMode'] == 'count_back' ? 0 : startMs,
        maxTime: endMs);
    // cTrader can return an authenticated newest-first PAGE when the broker
    // rejects a wide window or reaches its count limit. The chart already
    // loads older history using an exclusive cursor (earliest bar - 1ms).
    // Keep these genuine verified candles visible without claiming the whole
    // requested interval is complete. Never accept an empty truncated page:
    // it has no cursor with which the chart could recover older history.
    if (bars.length > maxBars || (data['hasMore'] == true && bars.isEmpty)) {
      throw const MarketDataException(
          'صفحة cTrader غير مكتملة ولا تحتوي شموعًا للتحقق منها.');
    }
    if (frameMinutes != null) {
      final stepMs = frameMinutes * 60000;
      for (final bar in bars) {
        if (bar.timestamp % stepMs != 0) {
          throw const MarketDataException(
              'توقيت شموع cTrader لا يتوافق مع الإطار المختار.');
        }
      }
    }
    return bars;
  }

  /// Returns a complete, chronologically ordered six-day BID tick window.
  /// cTrader may truncate a page (hasMore=true) at its per-request limit.
  /// Split its time interval into disjoint inclusive halves instead of
  /// paging from oldestTimestamp - 1 (which loses same-ms broker ticks).
  /// Existing six-day chart window, or a specific validated subrange when
  /// refreshing only the time elapsed after the last verified SQLite window.
  Future<List<MarketTick>> ctraderBidTicks({
    required String token,
    required String accountId,
    required String symbol,
    required DateTime before,
  }) {
    final endMs = before.toUtc().millisecondsSinceEpoch;
    return ctraderBidTicksRange(
      token: token,
      accountId: accountId,
      symbol: symbol,
      fromMs: endMs - const Duration(days: 6).inMilliseconds,
      toMs: endMs,
    );
  }

  /// Fetch only the missing inclusive milliseconds from cTrader.
  /// Never infer ticks from candles or accept truncated responses.
  Future<List<MarketTick>> ctraderBidTicksRange({
    required String token,
    required String accountId,
    required String symbol,
    required int fromMs,
    required int toMs,
    bool requireAccountEcho = false,
    int tickLimit = 1000000,
    void Function()? assertCurrent,
  }) async {
    if (tickLimit < 1 || tickLimit > 1000000) {
      throw ArgumentError.value(tickLimit, 'tickLimit');
    }
    assertCurrent?.call();
    if (fromMs < 0 || toMs < fromMs ||
        toMs - fromMs > const Duration(days: 6).inMilliseconds) {
      throw const MarketDataException(
          'النطاق الزمني المطلوب لتيكات cTrader غير صالح.');
    }
    final id = await symbolId(
      token: token, accountId: accountId, symbol: symbol);
    const maxRequests = 4096;
    const maxPageTicks = 100000;
    var requests = 0;
    final results = <MarketTick>[];

    Future<void> loadInterval(int fromMs, int toMs) async {
      assertCurrent?.call();
      requests++;
      if (requests > maxRequests) {
        throw const MarketDataException(
            'تجاوز تاريخ cTrader عدد الطلبات الآمن؛ جرّب فترة أقصر.');
      }
      final data = await _json(_gateway('/v1/ticks', {
        'accountId': accountId, 'symbolId': '$id',
        'from': '$fromMs', 'to': '$toMs',
      }), token: token);
      assertCurrent?.call();
      if (data['source'] != 'ctrader' ||
          data['quoteType'] != 'bid' ||
          ((requireAccountEcho || data.containsKey('accountId')) &&
              '${data['accountId']}' != accountId) ||
          '${data['symbolId']}' != '$id' ||
          data['hasMore'] is! bool) {
        throw const MarketDataException(
            'تعذر التحقق من مصدر تيكات BID أو حالة اكتمالها.');
      }

      if (data['hasMore'] == true) {
        if (fromMs == toMs) {
          // The provider cannot disambiguate more ticks within a single
          // millisecond. No fabricated ordering or partial Range candles.
          throw const MarketDataException(
              'cTrader أعاد تيكات غير مكتملة داخل مللي ثانية واحدة.');
        }
        final middle = fromMs + (toMs - fromMs) ~/ 2;
        await loadInterval(fromMs, middle);
        await loadInterval(middle + 1, toMs);
        return;
      }

      final rows = data['ticks'];
      if (rows is! List || rows.length > maxPageTicks ||
          results.length + rows.length > tickLimit) {
        throw const MarketDataException(
            'تجاوزت تيكات cTrader الحد الآمن للذاكرة أو حجم الصفحة.');
      }
      var previous = fromMs;
      for (final entry in rows) {
        if (entry is! Map) {
          throw const MarketDataException('تيكات cTrader غير صالحة.');
        }
        final time = entry['timestamp'];
        final price = entry['price'];
        if (time is! int || time < fromMs || time > toMs ||
            time < previous || price is! num ||
            !price.isFinite || price <= 0) {
          throw const MarketDataException(
              'ترتيب تيكات cTrader أو أسعارها غير صالح.');
        }
        results.add(MarketTick(time, price.toDouble()));
        previous = time;
      }
    }

    // Left-to-right recursive loading preserves event order and all
    // same-millisecond ticks; never deduplicate genuine broker events.
    await loadInterval(fromMs, toMs);
    return results;
  }

  Future<double> ctraderPointSize({required String token, required String accountId,
    required String symbol}) async {
    final digits = await ctraderPriceDigits(token: token, accountId: accountId,
        symbol: symbol);
    var point = 1.0;
    for (var i = 0; i < digits; i++) {point /= 10;}
    return point;
  }

  Future<int> ctraderPriceDigits({required String token, required String accountId,
    required String symbol, void Function()? assertCurrent}) async {
    assertCurrent?.call();
    final id = await symbolId(token: token, accountId: accountId, symbol: symbol);
    assertCurrent?.call();
    final data = await _json(_gateway('/v1/symbol-detail', {
      'accountId': accountId, 'symbolId': '$id',
    }), token: token);
    assertCurrent?.call();
    if (data['source'] != 'ctrader' ||
        '${data['accountId']}' != accountId || '${data['symbolId']}' != '$id') {
      throw const MarketDataException('تعذر التحقق من دقة تسعير cTrader.');
    }
    final digits = data['digits'];
    if (digits is! int || digits < 0 || digits > 10) {
      throw const MarketDataException('دقة تسعير الرمز غير متاحة من cTrader.');
    }
    return digits;
  }

  Future<MarketQuote> ctraderQuote({required String token, required String accountId,
    required String symbol}) async {
    final id = await symbolId(token: token, accountId: accountId, symbol: symbol);
    final data = await _json(_gateway('/v1/spot', {
      'accountId': accountId, 'symbolId': '$id',
    }), token: token);
    final bid = data['bid'];
    final ask = data['ask'];
    final timestamp = data['timestamp'];
    if (data['source'] != 'ctrader' || '${data['symbolId']}' != '$id' ||
        (data.containsKey('accountId') && '${data['accountId']}' != accountId) ||
        timestamp is! int || timestamp <= 0 ||
        bid is! num || ask is! num ||
        !bid.isFinite || !ask.isFinite || bid <= 0 || ask < bid) {
      throw const MarketDataException('تعذر التحقق من السعر المباشر لـcTrader.');
    }
    return MarketQuote(symbol: symbol, source: TradeSource.ctrader,
      bid: bid.toDouble(), ask: ask.toDouble(), timestampMs: timestamp);
  }

  Future<double> ctraderBid({required String token, required String accountId,
    required String symbol}) async => (await ctraderQuote(
      token: token, accountId: accountId, symbol: symbol)).bid;

  /// Binance best bid/ask, not the last trade or an estimated spread.
  Future<MarketQuote> binanceQuote(String symbol) async {
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(symbol)) {
      throw const MarketDataException('رمز الكريبتو غير معتمد.');
    }
    final data = await _json(Uri.https('api.binance.com',
      '/api/v3/ticker/bookTicker', {'symbol': symbol}));
    final bid = double.tryParse('${data['bidPrice']}');
    final ask = double.tryParse('${data['askPrice']}');
    if (data['symbol'] != symbol || bid == null || ask == null ||
        !bid.isFinite || !ask.isFinite || bid <= 0 || ask < bid) {
      throw const MarketDataException('أسعار BID/ASK المستلمة من Binance غير صالحة.');
    }
    // bookTicker has no exchange event timestamp. Record receipt time,
    // never claim this is a broker-provided timestamp.
    return MarketQuote(symbol: symbol, source: TradeSource.binance,
      bid: bid, ask: ask, timestampMs: DateTime.now().toUtc().millisecondsSinceEpoch);
  }

  /// Desk-only observed L1 data. HTTP Date is not an exchange event time,
  /// but prevents an undated/stale cached book from being stamped with now.
  Future<MarketQuote> binanceDeskQuote(String symbol, {int Function()? clock}) async {
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(symbol)) {
      throw const MarketDataException('Unsupported Desk symbol');
    }
    final now = clock ?? () => DateTime.now().millisecondsSinceEpoch;
    // Recovery is limited to two GETs on the same market-data-only origin.
    // A previous observation is never a fallback for this requested quote.
    for (var attempt = 0; ; attempt++) {
      try {
        return await _readBinanceDeskQuote(symbol, now);
      } on Object catch (error) {
        if (attempt != 0 ||
            !(error is TimeoutException ||
                error is SocketException ||
                error is _TransientDeskBookResponse)) {
          if (error is TimeoutException ||
              error is SocketException ||
              error is _TransientDeskBookResponse) {
            throw const MarketDataException('Public order book did not respond');
          }
          rethrow;
        }
        // The production client honors the attempt's abort trigger before
        // this delay; never let a slow body overlap the recovery request.
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  Future<MarketQuote> _readBinanceDeskQuote(
      String symbol, int Function() now) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest('GET', Uri.https('data-api.binance.vision',
      '/api/v3/ticker/bookTicker', {'symbol': symbol}), abortTrigger: abort.future)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json'
      ..headers['Cache-Control'] = 'no-cache';
    Future<MarketQuote> read() async {
      final response = await _client.send(request);
      if (abort.isCompleted) throw const MarketDataException('Expired public L1 request');
      if (const {502, 503, 504}.contains(response.statusCode)) {
        throw const _TransientDeskBookResponse();
      }
      if (response.statusCode != 200) {
        throw const MarketDataException('Public order book unavailable');
      }
      final rawDate = response.headers['date'];
      final age = int.tryParse(response.headers['age'] ?? '0');
      if (rawDate == null || age == null || age < 0 || age > 30) {
        throw const MarketDataException('Missing or stale public book observation');
      }
      final stamp = HttpDate.parse(rawDate).millisecondsSinceEpoch;
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        if (abort.isCompleted) throw const MarketDataException('Expired public L1 stream');
        if (bytes.length + chunk.length > 8192) {
          throw const FormatException('Oversized public book observation');
        }
        bytes.addAll(chunk);
      }
      final body = jsonDecode(utf8.decode(bytes));
      final observedAge = now() - stamp;
      if (observedAge < 0 || observedAge > 30000 ||
          body is! Map || body['symbol'] != symbol) {
        throw const MarketDataException('Unqualified public book observation');
      }
      double price(String name) {
        final value = body[name] is String ? double.tryParse(body[name] as String) : null;
        if (value == null || !value.isFinite || value <= 0) {
          throw const FormatException('Invalid public L1 field');
        }
        return value;
      }
      final bid = price('bidPrice'), ask = price('askPrice');
      if (ask < bid) throw const FormatException('Crossed public book');
      return MarketQuote(symbol: symbol, source: TradeSource.binance,
        bid: bid, ask: ask, timestampMs: stamp,
        bidUnits: price('bidQty'), askUnits: price('askQty'));
    }
    // A single deadline spans headers AND body, unlike separate phase
    // deadlines; timeout/invalid input retires the attempt even mid-stream.
    try {
      return await read().timeout(const Duration(seconds: 4));
    } finally {
      abort.complete();
    }
  }

  Future<List<MarketBar>> binanceCandles({required String symbol,
    required String timeframe, int limit = 500, DateTime? before,
    int? exactDurationMs}) async {
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(symbol)) {
      throw const MarketDataException('هذا الرمز ليس ضمن رموز Binance المعتمدة.');
    }
    final interval = switch (timeframe) {
      '1m' => '1m', '3m' => '3m', '5m' => '5m', '15m' => '15m',
      '30m' => '30m', '1h' => '1h', '4h' => '4h', '1D' => '1d',
      '1W' => '1w', '1M' => '1M', _ => throw const MarketDataException('إطار زمني غير مدعوم'),
    };
    final uri = Uri.https('api.binance.com', '/api/v3/klines', {
      'symbol': symbol, 'interval': interval, 'limit': '${limit.clamp(1, 1000)}',
      if (before != null) 'endTime': '${before.toUtc().millisecondsSinceEpoch - 1}',
    });
    final http.Response response;
    try {response = await _client.get(uri).timeout(const Duration(seconds: 20));}
    catch (_) {throw const MarketDataException('تعذر الاتصال بـBinance. تحقق من الإنترنت.');}
    if (response.statusCode != 200) throw MarketDataException('Binance لا يستجيب (${response.statusCode}).');
    try {
      final rows = jsonDecode(response.body);
      if (rows is! List) throw const FormatException();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      final requestedEnd = before?.toUtc().millisecondsSinceEpoch;
      final end = requestedEnd != null && requestedEnd < now ? requestedEnd : now;
      var lastOpen = -1;
      final bars = rows.map((row) {
        if (row is! List || row.length < 7) throw const FormatException();
        final ts = row[0];
        final closeAt = row[6];
        if (ts is! int || closeAt is! int || ts < 0 || ts <= lastOpen ||
            closeAt < ts) {
          throw const FormatException();
        }
        lastOpen = ts;
        // Binance daily klines use UTC by default. Only accept a full
        // calendar day's duration for this interval, not an intraday fragment.
        final duration = exactDurationMs ?? (timeframe == '1D'
          ? const Duration(days: 1).inMilliseconds : null);
        if (duration != null && closeAt != ts + duration - 1) {
          throw const FormatException();
        }
        // Exclude the current, unclosed candle to keep Replay look-ahead-free.
        if (closeAt >= end) return null;
        return MarketBar(ts, TradeCandle(double.parse('${row[1]}'), double.parse('${row[2]}'),
          double.parse('${row[3]}'), double.parse('${row[4]}'),
          sourceVolume: _readSourceVolume(row[5], tickCount: false)));
      }).whereType<MarketBar>().toList(growable: false);
      validateBars(bars);
      return bars;
    } catch (_) {throw const MarketDataException('أعادت Binance شموعًا غير صالحة.');}
  }

  Future<double> binancePrice(String symbol) async {
    if (!const {'BTCUSDT', 'ETHUSDT'}.contains(symbol)) throw const MarketDataException('رمز غير مدعوم');
    final data = await _json(Uri.https('api.binance.com', '/api/v3/ticker/price', {'symbol':symbol}));
    if (data['symbol'] != symbol) throw const MarketDataException('مصدر السعر أو رمزه غير متطابق.');
    final price = double.tryParse('${data['price']}');
    if (price == null || !price.isFinite || price <= 0) throw const MarketDataException('سعر Binance غير صالح.');
    return price;
  }
}

class MarketDataException implements Exception {
  const MarketDataException(this.message, {this.sessionExpired = false});
  final String message;
  final bool sessionExpired;
  @override
  String toString() => message;
}

class MarketQuote {
  const MarketQuote({required this.symbol, required this.source,
    required this.bid, required this.ask, required this.timestampMs,
    this.bidUnits, this.askUnits});

  final String symbol;
  final TradeSource source;
  final double bid;
  final double ask;
  final int timestampMs;
  final double? bidUnits, askUnits;

  /// A simulated BUY crosses the ask; a simulated SELL crosses the bid.
  double executionPrice({required bool buy}) => buy ? ask : bid;

  void assertFresh({required int nowMs, int maxAgeMs = 90000}) {
    final age = nowMs - timestampMs;
    if (timestampMs <= 0 || age < -5000 || age > maxAgeMs ||
        !bid.isFinite || !ask.isFinite || bid <= 0 || ask < bid) {
      throw const MarketDataException(
        'السعر قديم أو غير صالح. تعذر تنفيذ صفقة تجريبية حتى وصول سعر حديث.');
    }
  }
}

class CTraderAccount {
  const CTraderAccount(this.id, this.broker, this.isLive);
  final String id;
  final String broker;
  final bool isLive;
}

class MarketTick {
  const MarketTick(this.timestamp, this.bid);
  final int timestamp;
  final double bid;
}

double? _readSourceVolume(Object? raw, {required bool tickCount}) {
  final value = raw is num ? raw.toDouble() :
      raw is String ? double.tryParse(raw) : null;
  if (value == null || !value.isFinite || value < 0) return null;
  if (tickCount && (value > 9007199254740991 || value != value.truncateToDouble())) {
    return null;
  }
  return value;
}

class MarketBar {
  const MarketBar(this.timestamp, this.candle);
  final int timestamp;
  final TradeCandle candle;
}

List<MarketBar> parseVerifiedBars(dynamic source, {required TradeSource sourceType,
    required int minTime, required int maxTime}) {
  // The provenance is provided by the validated caller, never by an arbitrary
  // payload field. It remains part of the API contract for future feed types.
  if (sourceType != TradeSource.ctrader && sourceType != TradeSource.binance) {
    throw const MarketDataException('مصدر سوق غير معروف.');
  }
  if (source is! List) throw const MarketDataException('الشموع المستلمة غير صالحة.');
  final bars = source.map((item) {
    if (item is! Map) throw const MarketDataException('الشموع المستلمة غير صالحة.');
    final ts = item['timestamp'];
    final o = item['open'];
    final h = item['high'];
    final l = item['low'];
    final c = item['close'];
    if (ts is! int || ts < minTime || ts > maxTime ||
        o is! num || h is! num || l is! num || c is! num) {
      throw const MarketDataException('شمعة خارج الفترة المطلوبة أو بها حقول غير صالحة.');
    }
    return MarketBar(ts, TradeCandle(o.toDouble(), h.toDouble(), l.toDouble(), c.toDouble(),
      sourceVolume: _readSourceVolume(item['volume'], tickCount: sourceType == TradeSource.ctrader)));
  }).toList(growable: false);
  validateBars(bars);
  return bars;
}

void validateBars(List<MarketBar> bars) {
  var lastTime = -1;
  for (final bar in bars) {
    final c = bar.candle;
    final volume = c.sourceVolume;
    if (bar.timestamp <= lastTime || !c.open.isFinite || !c.high.isFinite ||
        !c.low.isFinite || !c.close.isFinite || c.low <= 0 ||
        c.low > c.high || c.open < c.low || c.close < c.low ||
        c.open > c.high || c.close > c.high) {
      throw const MarketDataException('ترتيب الشموع أو قيم OHLC غير صحيحة.');
    }
    if (volume != null && (!volume.isFinite || volume < 0)) {
      throw const MarketDataException('قيمة حجم التداول في الشمعة غير صالحة.');
    }
    lastTime = bar.timestamp;
  }
}

final class _TransientDeskBookResponse implements Exception {
  const _TransientDeskBookResponse();
}
