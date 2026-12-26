import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import 'ep40_ahv10_receipt.dart';
import 'preview34_ui.dart';

/// Read-only host evidence. A packet can contain the verified market study
/// without a completed Pine run. Such a packet must never imply zero trades.
Map<String, dynamic>? ep40ReadAhv10(String text) {
  if (text.length > 8192 || sha256.convert(utf8.encode(text)).toString() != ep40Ahv10Sha) {
    return null;
  }
  final value = jsonDecode(text);
  if (value is! Map<String, dynamic> || value['version'] != 2 ||
      value['source'] != 'c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7' ||
      value['minutes'] != 525600 || value['bars'] != 175200 ||
      value['monthly_pct'] is! List || (value['monthly_pct'] as List).length != 12 ||
      value['m3'] != '74a075b608a8c175f6b40ec11dbdae2ba96cc9a1c0bc71516f54381897d97a0a') {
    return null;
  }
  for (final (key, expected) in const [
    ('fixed', 'source_defaults'),
    ('sensitivity', 'equity_sensitivity'),
  ]) {
    if (!value.containsKey(key)) return null;
    final entry = value[key];
    if (entry != null && (entry is! Map<String, dynamic> || entry['profile'] != expected)) {
      return null;
    }
  }
  return value;
}

class Ep40Ahv10Link extends StatelessWidget {
  const Ep40Ahv10Link({super.key});

  @override
  Widget build(BuildContext context) => PreviewRow(
    key: const ValueKey('ahv10-reference'),
    title: 'AHV10 · BTCUSDT · 2025',
    titleDirection: TextDirection.ltr,
    subtitle: previewLabel(context, 'دراسة مستقلة لشموع ٣ دقائق', 'Separate 3-minute study'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => showPreviewPanel<void>(
      context,
      previewLabel(context, 'دراسة AHV10', 'AHV10 study'),
      const _Ahv10Details(),
      fitContent: true,
    ),
  );
}

class _Ahv10Details extends StatefulWidget {
  const _Ahv10Details();

  @override
  State<_Ahv10Details> createState() => _Ahv10DetailsState();
}

class _Ahv10DetailsState extends State<_Ahv10Details> {
  final data = ep40ReadAhv10(ep40Ahv10Json);
  bool sensitivity = false;
  bool reveal = false;
  bool showMonths = false;

  @override
  Widget build(BuildContext context) {
    String tr(String ar, String en) => previewLabel(context, ar, en);
    final theme = Theme.of(context).textTheme;
    final p = PreviewPalette.of(context);
    final doc = data;
    if (doc == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(tr('تعذّر التحقق من سجل الدراسة.', 'Study record could not be verified.')),
      );
    }
    final run = doc[sensitivity ? 'sensitivity' : 'fixed'] as Map<String, dynamic>?;
    final months = (doc['monthly_pct'] as List).cast<String>();
    String number(dynamic value) => double.parse(value as String).toStringAsFixed(2);
    Widget field(String name, String amount, {Key? key, TextDirection? labelDirection}) => Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        runSpacing: 3,
        children: [
          Text(name, textDirection: labelDirection, style: theme.bodyMedium?.copyWith(color: p.muted)),
          Text(amount, textDirection: TextDirection.ltr, style: theme.titleSmall),
        ],
      ),
    );
    Widget option(bool relative, String label) => ChoiceChip(
      key: ValueKey(relative ? 'ahv10-equity' : 'ahv10-default'),
      selected: relative == sensitivity,
      onSelected: (_) => setState(() => sensitivity = relative),
      label: Text(label),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('BINANCE:BTCUSDT · 3m · 2025 UTC', textDirection: TextDirection.ltr),
          const SizedBox(height: 8),
          Text(tr(
            'محاكاة تاريخية على Linux مستقلة عن الشارت الحالي. لم تُقارن نتائج السنة مع TradingView.',
            'Offline Linux study independent of this chart. Annual results have no TradingView comparison.',
          ), style: theme.bodySmall),
          const SizedBox(height: 12),
          Text(tr('حجم الأمر', 'Order sizing'), style: theme.titleMedium),
          Wrap(spacing: 8, children: [
            option(false, tr('الأصل · 1 BTC', 'Default · 1 BTC')),
            option(true, tr('حساسية الحجم', 'Sizing sensitivity')),
          ]),
          const SizedBox(height: 6),
          Text(
            sensitivity
                ? tr('تجربة منفصلة بنسبة ١٠٠٪ من حقوق الحساب مع بقاء نص Pine كما هو.',
                    'Separate 100% equity sizing experiment with unchanged Pine source.')
                : tr('حجم ثابت قدره بيتكوين واحد. أدنى سعر خلال السنة تجاوز رأس المال المتاح.',
                    'Fixed at one BTC. The yearly low exceeded available capital.'),
            key: const Key('ahv10-assumption'),
          ),
          field(tr('رأس المال الابتدائي', 'Initial capital'), '10,000 USDT'),
          Text(tr('الهامش ١٠٠٪. الرسوم والانزلاق صفر. التقييم عند الإغلاق.',
              '100% margin. Zero fees and slippage. Valued at close.'), style: theme.bodySmall),
          const SizedBox(height: 8),
          if (run == null)
            Text(tr('لا تتوفر نتيجة سنوية مكتملة لهذا الإعداد.',
                'No completed annual result is included for this setting.'),
              key: const Key('ahv10-unavailable'), style: theme.titleSmall)
          else ...[
            field(tr('حقوق الحساب في النهاية', 'Final equity'),
                '${number(run['end'])} USDT', key: const Key('ahv10-result')),
            field(tr('المحقق', 'Realized P&L'), '${number(run['realized'])} USDT'),
            field(tr('غير المحقق', 'Unrealized P&L'), '${number(run['open'])} USDT'),
            field(tr('أقصى تراجع عند الإغلاق', 'Maximum close drawdown'),
                '${number(run['drawdown_pct'])}%'),
            field(tr('طلبات الدخول', 'Entry requests'), '${run['entries']}'),
            field(tr('طلبات دخول دون تنفيذ', 'Unfilled entries'), '${run['unfilled']}'),
            field(tr('التنفيذات', 'Fills'), '${run['fills']}'),
            field(tr('أجزاء المراكز المغلقة', 'Closed legs'), '${run['closed_legs']}'),
            field(tr('أحداث التصفية', 'Margin events'), '${run['liquidations']}'),
            if (run['fills'] == 0)
              Text(
                tr('لم يُنفَّذ أي طلب. لا يمكن تقييم الربحية أو حساب نسبة الفوز من هذه النتيجة.',
                    'No orders filled. This result cannot establish profitability or a win rate.'),
                key: const Key('ahv10-no-trades'),
                style: theme.bodySmall,
              ),
          ],
          const Divider(height: 28),
          Text(tr('السوق الفوري', 'Spot market'), style: theme.titleMedium),
          Text(tr(
            'طابقت بيانات الدقائق الـ 525,600 جميع شموع الثلاث دقائق المنشورة وعددها 175,200.',
            'All 175,200 published three-minute bars matched aggregation of 525,600 minutes.',
          ), style: theme.bodySmall),
          field(tr('أدنى سعر', 'Lowest price'), '${number(doc['lowest'])} USDT'),
          field(tr('تغيّر سعر الأصل', 'Asset price change'), '${number(doc['price_pct'])}%'),
          field(tr('انحراف العوائد اليومية', 'Daily return std. dev.'),
              '${number(doc['daily_sd_pct'])}%'),
          field(tr('الأيام الموجبة', 'Positive days'), '${doc['positive_days']} / 365'),
          field(tr('أقصى تراجع للسعر عند الإغلاق', 'Maximum close price drawdown'),
              '${number(doc['market_drawdown_pct'])}%'),
          TextButton(
            key: const Key('ahv10-months'),
            onPressed: () => setState(() => showMonths = !showMonths),
            child: Text(showMonths
                ? tr('إخفاء تغير السعر الشهري', 'Hide monthly price changes')
                : tr('عرض تغير السعر الشهري', 'Show monthly price changes')),
          ),
          if (showMonths) ...[
            Text(tr('تغيّر سعر بيتكوين من إغلاق الشهر السابق أو سعر افتتاح السنة.',
                'BTC price change from the previous month’s close or the year’s opening price.'),
              style: theme.bodySmall),
            for (final (i, pct) in months.indexed)
              field('2025-${(i + 1).toString().padLeft(2, '0')}', '${number(pct)}%',
                  key: ValueKey('ahv10-month-${i + 1}'), labelDirection: TextDirection.ltr),
          ],
          TextButton(
            key: const Key('ahv10-integrity'),
            onPressed: () => setState(() => reveal = !reveal),
            child: Text(reveal
                ? tr('إخفاء البصمات', 'Hide digests')
                : tr('عرض البصمات', 'Show digests')),
          ),
          if (reveal)
            for (final (title, digest) in [
              ('Pine · SHA-256', doc['source']),
              ('BTCUSDT · 1m', doc['m1']),
              ('BTCUSDT · 3m', doc['m3']),
              ('ETHUSDT · 3m', doc['peer']),
              if (run != null) (tr('سجل المحاكاة', 'Simulation timeline'), run['timeline']),
            ]) ...[
              Text(title, style: theme.labelMedium?.copyWith(color: p.muted)),
              SelectableText(digest as String,
                textDirection: TextDirection.ltr, style: theme.bodySmall),
              const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }
}
