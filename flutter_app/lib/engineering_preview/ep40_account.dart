import 'dart:async';
import 'package:flutter/material.dart';
import 'ep40_session.dart';
import 'ep40_market.dart';
import 'ep40_analytics.dart';

class Ep40Account extends StatelessWidget {
  const Ep40Account({super.key,required this.session});
  final Ep40Session session;
  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode=='ar';
    String l(String arabic,String english) => ar ? arabic : english;
    return Scaffold(
      appBar: AppBar(title: const Text('cTrader')),
      body: SafeArea(child: ListenableBuilder(listenable: session, builder:(context,_) {
        final phase = session.phase;
        final label = switch(phase) {
          Ep40Phase.idle => l('ربط حساب تجريبي','Connect Demo account'),
          Ep40Phase.disconnected => l('تم فصل هذا الجهاز. يلزم تحقق المالك قبل ربطه من جديد.',
              'Device disconnected. Owner verification is required before pairing again.'),
          Ep40Phase.incomplete => l('لم يكتمل ربط الجهاز. يلزم التحقق من المحاولة السابقة مع المالك.',
              'Pairing incomplete. The owner must verify the previous attempt.'),
          Ep40Phase.busy => l('جارٍ التحقق من الجهاز…','Checking your device…'),
          Ep40Phase.browser => l('أكمل التحقق بمفتاح المرور ثم ارجع هنا.','Finish passkey verification and return here.'),
          Ep40Phase.online => l('حساب تجريبي','Demo account'),
          Ep40Phase.offline => l('تعذر الاتصال بالخادم.','Server unavailable.'),
          Ep40Phase.recovery => l('تعذر تأكيد الجلسة. يلزم التحقق من المالك قبل المتابعة.',
              'Session unconfirmed. Owner verification is required.'),
          Ep40Phase.revocationPending => l('لم يُؤكّد الفصل بعد. أعد المحاولة.',
              'Disconnect unconfirmed. Retry to finish.'),
        };
        return SingleChildScrollView(padding:const EdgeInsets.all(16),
          child:Column(crossAxisAlignment: CrossAxisAlignment.stretch,children:[
            Text(label,style:Theme.of(context).textTheme.titleLarge),
            const SizedBox(height:6),
            Text(l('قراءة فقط · لا أوامر تداول','Read only · No order entry')),
            const SizedBox(height:16),
            if (phase == Ep40Phase.busy) const LinearProgressIndicator(),
            if (phase == Ep40Phase.idle)
              FilledButton.icon(onPressed:session.pair,icon:const Icon(Icons.phonelink_lock),
                label:Text(l('التحقق وربط الحساب','Verify and connect'))),
            if (phase == Ep40Phase.browser)
              FilledButton(onPressed:session.complete,child:Text(l('إكمال التحقق','Complete verification'))),
            if (phase == Ep40Phase.offline || phase == Ep40Phase.recovery ||
                phase == Ep40Phase.incomplete || phase == Ep40Phase.disconnected)
              OutlinedButton(onPressed:session.resume,child:Text(l('فحص الجلسة المحفوظة','Check saved session'))),
            if (session.readable) ...[
              Text('#${session.account}',textDirection:TextDirection.ltr),
              _Market(key:ValueKey((session, session.generation)),session:session,ar:ar),
            ],
            if (session.canDisconnect)
              OutlinedButton.icon(onPressed:session.disconnect,icon:const Icon(Icons.link_off),
                label:Text(l('فصل جلسة هذا الجهاز','Disconnect this device'))),
          ]));
      })),
    );
  }
}

class _Market extends StatefulWidget {
  const _Market({super.key,required this.session,required this.ar});
  final Ep40Session session;
  final bool ar;
  @override
  State<_Market> createState()=>_MarketState();
}

class _MarketState extends State<_Market> {
  Map<int,String> catalog = const {};
  int? symbol;
  String period = 'M3';
  Ep40History? page;
  List<Ep40Candle> get history => page?.rows ?? const [];
  bool paging = false, pageFailed = false;
  int epoch=0;
  bool failed=false, loading=false;
  String l(String a,String e)=>widget.ar?a:e;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load({bool keep=false}) async {
    final rev=++epoch;
    final session = widget.session;
    final grant = session.generation;
    final prior = keep ? page : null;
    bool current() => mounted && rev == epoch && session.readable &&
        session.generation == grant && identical(widget.session, session);
    setState((){
      loading=true;
      failed=false;
      paging = pageFailed = false;
      if(!keep) page=null;
    });
    try {
      if(catalog.isEmpty) {
        final names=await session.symbols();
        if (!current()) return;
        setState((){
          catalog=names;
          symbol=names.keys.first;
        });
      }
      final bars=await session.historyPage(symbol!, period, refreshOf: prior);
      if (current()) setState(() => page=bars);
    } on Object {
      if (current()) setState(() => failed=true);
    } finally {
      if (current()) setState(() => loading=false);
    }
  }

  Future<void> loadEarlier() async {
    final cursor = page;
    if (loading || paging || cursor == null || !cursor.canLoadEarlier) return;
    final rev = ++epoch;
    final session = widget.session;
    final grant = session.generation;
    bool current() => mounted && rev == epoch && session.readable &&
        session.generation == grant && identical(widget.session, session);
    setState(() {
      paging = true;
      pageFailed = false;
    });
    try {
      final extended = await session.historyPage(symbol!, period,
          earlierThan: cursor);
      if (current()) setState(() => page = extended);
    } on Object {
      if (current()) setState(() => pageFailed = true);
    } finally {
      if (current()) setState(() => paging = false);
    }
  }

  Future<void> selectSymbol() async {
    final session = widget.session;
    final generation = session.generation;
    bool current() => mounted && session.readable &&
        session.generation == generation && identical(widget.session, session);
    if (!current()) return;
    final search = l('بحث في رموز الوسيط', 'Search broker symbols');
    final expired = l('تغيّرت الجلسة. أغلق البحث.', 'Session changed. Close search.');
    var matches = catalog.keys.toList();
    final next = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // This modal has its own route. The account underneath can retire
      // without disposing the sheet, including on a short background visit.
      builder: (sheet) => ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          if (!current()) {
            return SafeArea(
              child: TextButton(
                key: const Key('ep40-symbol-picker-retired'),
                onPressed: () => Navigator.pop(sheet),
                child: Text(expired),
              ),
            );
          }
          return StatefulBuilder(
            builder: (context, update) => Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: Column(children: [
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: search,
                  ),
                  onChanged: (q) {
                    if (!current()) return;
                    final filter = q.toLowerCase().trim();
                    update(() {
                      matches = catalog.keys.where((id) =>
                          catalog[id]!.toLowerCase().contains(filter)).toList();
                    });
                  },
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (_, i) {
                      final id = matches[i];
                      return ListTile(
                        title: Text(catalog[id]!, textDirection: TextDirection.ltr),
                        selected: symbol == id,
                        onTap: () {
                          if (current()) Navigator.pop(sheet, id);
                        },
                      );
                    },
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
    if (!current() || next == null || next == symbol) return;
    symbol = next;
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final id=symbol;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if (loading) const LinearProgressIndicator(),
      if (failed) TextButton.icon(onPressed:() => load(keep: page != null),icon:const Icon(Icons.refresh),
        label:Text(l('تعذر جلب البيانات. إعادة المحاولة','Unable to load data. Retry'))),
      if (id!=null) ...[
        Row(children:[
          Expanded(child:TextButton.icon(onPressed:selectSymbol,icon:const Icon(Icons.search),
            label:Text(catalog[id]!,textDirection:TextDirection.ltr,overflow:TextOverflow.ellipsis))),
          DropdownButton<String>(value:period,items:[
            for(final p in ep40PeriodMinutes.keys) DropdownMenuItem(value:p,child:Text(p)),
          ],onChanged:(p){
            if(p==null || p==period)return;
            period=p;
            unawaited(load());
          }),
        ]),
        Ep40MarketPanel(symbol:id,symbolName:catalog[id]!,period:period,
          issueTicket:widget.session.ticket,loadBalance:widget.session.balance,
          active:widget.session.readable,arabic:widget.ar,history:history,
          onAuthorizationLost:widget.session.onAuthorizationLost,
          onHistoryNeeded:(){if(mounted && !loading)unawaited(load(keep:true));}),
        if (page != null) ...[
          Text(l('شموع مغلقة · ${history.length}', 'Closed candles · ${history.length}')),
          if (page!.gaps > 0)
            Text(l('فجوات زمنية غير مؤكدة · ${page!.gaps}', 'Unverified time gaps · ${page!.gaps}')),
          if (paging) const LinearProgressIndicator(),
          if (page!.canLoadEarlier)
            TextButton.icon(onPressed: loading || paging ? null : loadEarlier,
              icon: const Icon(Icons.history),
              label: Text(pageFailed
                  ? l('تعذر جلب الشموع السابقة. أعد المحاولة', 'Earlier candles unavailable. Retry')
                  : l('تحميل شموع أقدم', 'Load earlier candles'))),
        ],
        if(history.isNotEmpty) Ep40Analytics(key:ValueKey('$id/$period'),
          history:history,period:period,arabic:widget.ar),
      ],
    ]);
  }
}
