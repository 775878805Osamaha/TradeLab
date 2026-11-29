import 'package:flutter/material.dart';
import '../data/tradelab_data.dart';
import 'pine_symbol_sessions.dart';

class PineSymbolSessionsDialog extends StatefulWidget {
  const PineSymbolSessionsDialog({required this.initial,super.key});
  final PineSymbolSessions initial;
  @override State<PineSymbolSessionsDialog> createState()=>_PineSymbolSessionsDialogState();
}
class _PineSymbolSessionsDialogState extends State<PineSymbolSessionsDialog>{
  late PineSymbolSessions draft=widget.initial;
  Future<void> _edit(String symbol) async {
    final old=draft.forSymbol(symbol);
    String zone=old?.zone??PineSymbolSession.zones.first;
    final text=TextEditingController(text:old?.anchor??'');
    try {
      final value=await showDialog<PineSymbolSession>(context:context,builder:(ctx)=>StatefulBuilder(
        builder:(ctx,update)=>AlertDialog(title:Text(symbol),content:Column(mainAxisSize:MainAxisSize.min,children:[
          for(final z in PineSymbolSession.zones)RadioListTile<String>(title:Text(z),value:z,groupValue:zone,onChanged:(v)=>update(()=>zone=v!)),
          TextField(controller:text,decoration:const InputDecoration(labelText:'HH:mm — افتتاح الجلسة'),textDirection:TextDirection.ltr),
        ]),actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          TextButton(onPressed:(){
            final m=RegExp(r'^([0-9]{2}):([0-9]{2})$').firstMatch(text.text.trim());
            if(m==null)return;
            final h=int.parse(m[1]!),min=int.parse(m[2]!);
            if(h>23||min>59)return;
            Navigator.pop(ctx,PineSymbolSession(zone,h*60+min));
          },child:const Text('حفظ')),
        ])));
      if(mounted&&value!=null)setState(()=>draft=draft.withSymbol(symbol,value));
    }finally{text.dispose();}
  }
  @override Widget build(BuildContext context)=>AlertDialog(
    title:const Text('جلسات الرموز — Pine'),
    content:SizedBox(width:420,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('المنطقة والمرساة اختيار يدوي. لا تُغيّر مصدر البيانات ولا تستبدل تقويم الجلسات الموثق.'),
      for(final s in tradeSymbols)ListTile(
        key:Key('pine-session-'+s.code),title:Text(s.code),
        subtitle:Text((draft.forSymbol(s.code)==null?'غير محدد': '${draft.forSymbol(s.code)!.zone} • ${draft.forSymbol(s.code)!.anchor}')+'\n'+draft.warning(s.code)),
        onTap:()=>_edit(s.code),trailing:IconButton(icon:const Icon(Icons.clear),
          onPressed:()=>setState(()=>draft=draft.withSymbol(s.code,null)))),
    ]))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      TextButton(onPressed:()=>Navigator.pop(context,draft),child:const Text('تطبيق'))],
  );
}
