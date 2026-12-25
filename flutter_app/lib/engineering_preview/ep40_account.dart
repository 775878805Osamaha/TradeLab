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
            if (phase == Ep40Phase.offline || phase == Ep40Phase.recovery)
              OutlinedButton(onPressed:session.resume,child:Text(l('فحص الجلسة المحفوظة','Check saved session'))),
            if (session.readable) ...[
              Text('#'+session.account.toString(),textDirection:TextDirection.ltr),
              _Market(key:ValueKey(session.generation),session:session,ar:ar),
            ],
            if (phase == Ep40Phase.online || phase == Ep40Phase.revocationPending)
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
  List<Ep40Candle> history = const [];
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
    setState((){
      loading=true;
      failed=false;
      if(!keep) history=const [];
    });
    try {
      if(catalog.isEmpty) {
        final names=await widget.session.symbols();
        if(!mounted || rev!=epoch) return;
        setState((){
          catalog=names;
          symbol=names.keys.first;
        });
      }
      final bars=await widget.session.history(symbol!,period);
      if(mounted && rev==epoch) setState(()=>history=bars);
    } on Object {
      if(mounted && rev==epoch) setState(()=>failed=true);
    } finally {
      if(mounted && rev==epoch) setState(()=>loading=false);
    }
  }

  Future<void> selectSymbol() async {
    var matches=catalog.keys.toList();
    final next=await showModalBottomSheet<int>(context:context,isScrollControlled:true,useSafeArea:true,
      builder:(sheet)=>StatefulBuilder(builder:(context,update)=>Padding(
        padding:EdgeInsets.only(bottom:MediaQuery.viewInsetsOf(context).bottom),
        child:Column(children:[
          TextField(decoration:InputDecoration(prefixIcon:const Icon(Icons.search),
            labelText:l('بحث في رموز الوسيط','Search broker symbols')),
            onChanged:(q)=>update((){
              final filter=q.toLowerCase().trim();
              matches=catalog.keys.where((id)=>catalog[id]!.toLowerCase().contains(filter)).toList();
            })),
          Expanded(child:ListView.builder(itemCount:matches.length,itemBuilder:(_,i) {
            final id=matches[i];
            return ListTile(title:Text(catalog[id]!,textDirection:TextDirection.ltr),
              selected:symbol==id,onTap:()=>Navigator.pop(sheet,id));
          })),
        ]))));
    if(!mounted || next==null || next==symbol) return;
    symbol=next;
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final id=symbol;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if (loading) const LinearProgressIndicator(),
      if (failed) TextButton.icon(onPressed:load,icon:const Icon(Icons.refresh),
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
        if(history.isNotEmpty) Ep40Analytics(key:ValueKey('$id/$period'),
          history:history,period:period,arabic:widget.ar),
      ],
    ]);
  }
}
