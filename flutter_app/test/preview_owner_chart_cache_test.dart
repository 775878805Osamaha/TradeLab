import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tradelab_flutter/data/market_api.dart';
import 'package:tradelab_flutter/data/tradelab_data.dart';
import 'package:tradelab_flutter/engineering_preview/preview_owner_chart_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const step = 300000;
  MarketBar bar(int index, {double price = 10}) => MarketBar(index * step,
      TradeCandle(price, price + 1, price - 1, price, sourceVolume: 20));
  late Directory dir;
  late String path;
  late PreviewOwnerChartCache cache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('owner-chart-');
    path = p.join(dir.path, 'owner.sqlite');
    cache = PreviewOwnerChartCache(factory: databaseFactoryFfi, path: path);
  });

  tearDown(() async {
    await databaseFactoryFfi.deleteDatabase(path);
    await dir.delete(recursive: true);
  });

  Future<void> write(List<MarketBar> page,
          {String account = '42',
          bool Function()? isCurrent,
          int symbol = 73,
          String code = 'GOLD.demo',
          int width = step}) =>
      cache.remember(
        account: account,
        symbol: symbol,
        code: code,
        width: width,
        page: page,
        isCurrent: isCurrent ?? () => true,
      );

  Future<List<Map<String, Object?>>> rows() async {
    final db = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(singleInstance: false, readOnly: true));
    try {
      return await db.query('owner_chart_closed_bar',
          columns: ['account', 'symbol', 'width', 'opened', 'c'],
          orderBy: 'account, symbol, width, opened');
    } finally {
      await db.close();
    }
  }

  test('durable exact overlap, gaps and account/symbol/timeframe isolation',
      () async {
    await write([bar(1), bar(3)]);
    await write([bar(3), bar(4)]);
    await write([bar(3, price: 61)], account: '99');
    await write([bar(3, price: 50)], symbol: 81);
    await write([bar(3, price: 30)], width: step ~/ 5);
    expect(await rows(), [
      {
        'account': '42',
        'symbol': 73,
        'width': step ~/ 5,
        'opened': 3 * step,
        'c': 30.0
      },
      for (final i in [1, 3, 4])
        {
          'account': '42',
          'symbol': 73,
          'width': step,
          'opened': i * step,
          'c': 10.0
        },
      {
        'account': '42',
        'symbol': 81,
        'width': step,
        'opened': 3 * step,
        'c': 50.0
      },
      {
        'account': '99',
        'symbol': 73,
        'width': step,
        'opened': 3 * step,
        'c': 61.0
      },
    ]);
  });

  test('retention is global across account namespaces', () async {
    for (var page = 0; page < 65; page++) {
      await write(
        List.generate(128, (index) => bar(1 + page * 128 + index)),
        account: page == 0 ? '42' : '99',
      );
    }
    final stored = await rows();
    expect(stored, hasLength(8192));
    expect(stored.first['opened'], 129 * step);
    expect(stored.every((row) => row['account'] == '99'), isTrue);
  });

  test('contradictory OHLC rejects the entire page', () async {
    await write([bar(2)]);
    await expectLater(
        write([bar(1), bar(2, price: 25), bar(3)]), throwsFormatException);
    expect((await rows()).map((row) => row['opened']), [2 * step]);
  });

  test('retired generation rolls back a page even after executing the SQL',
      () async {
    await write([bar(1)]);
    var checks = 0;
    await expectLater(
        write([bar(2)], isCurrent: () => ++checks < 5), throwsFormatException);
    expect(checks, 5);
    expect((await rows()).map((row) => row['opened']), [step]);
  });
}
