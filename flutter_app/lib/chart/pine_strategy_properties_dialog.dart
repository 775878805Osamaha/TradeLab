import 'package:flutter/material.dart';
import 'pine_strategy_preview_settings.dart';

class PineStrategyPropertiesDialog extends StatefulWidget {
  const PineStrategyPropertiesDialog({super.key});
  @override State<PineStrategyPropertiesDialog> createState()=>_PineStrategyPropertiesDialogState();
}
class _PineStrategyPropertiesDialogState extends State<PineStrategyPropertiesDialog>{
  final form=GlobalKey<FormState>();
  final values=<String,double>{};
  bool close=false,acknowledged=false;
  String? error;
  static const labels={'capital':'رأس المال الابتدائي','qty':'كمية الصفقة الثابتة','pointValue':'قيمة وحدة السعر (Point value)',
    'minTick':'أصغر حركة سعر (Min tick)','pointSize':'حجم النقطة لحساب النتائج'};
  @override Widget build(BuildContext context)=>AlertDialog(
    title:const Text('خصائص محاكاة Pine'),
    content:SizedBox(width:420,child:Form(key:form,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('أدخل القيم من Properties ومواصفات الرمز. هذه محاكاة تاريخية فقط، لا تُرسل أوامر للسوق.'),
      for(final field in labels.entries)Padding(padding:const EdgeInsets.symmetric(vertical:5),child:TextFormField(
        key:Key('pine-property-'+field.key),decoration:InputDecoration(labelText:field.value,border:const OutlineInputBorder()),
        keyboardType:const TextInputType.numberWithOptions(decimal:true),
        validator:(text){final n=double.tryParse(text??'');return n==null||!n.isFinite||n<=0?'أدخل قيمة موجبة صحيحة':null;},
        onSaved:(text)=>values[field.key]=double.parse(text!))),
      SwitchListTile(title:const Text('تنفيذ أوامر الدخول عند الإغلاق'),value:close,onChanged:(v)=>setState(()=>close=v)),
      CheckboxListTile(key:const Key('pine-confirm-tier'),value:acknowledged,onChanged:(v)=>setState(()=>acknowledged=v??false),
        title:const Text('أؤكد توافق الخصائص: كمية ثابتة، pyramiding=0، عمولة وانزلاق صفر، دون نداء هامش أو Bar Magnifier أو إعادة حساب لحظية.')),
      const Text('المحرك يرفض الأسعار غير الموافقة للتيك والحالات غير المدعومة. النتائج ليست شهادة مطابقة TradingView.'),
      if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ])))),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('pine-properties-run'),onPressed:acknowledged?(){
        if(!form.currentState!.validate())return;
        form.currentState!.save();
        try{
          final settings=PineStrategyPreviewSettings(capital:values['capital']!,qty:values['qty']!,
            pointValue:values['pointValue']!,minTick:values['minTick']!,pointSize:values['pointSize']!,processOnClose:close);
          settings.validate();Navigator.pop(context,settings);
        }catch(e){setState(()=>error=e.toString());}
      }:null,child:const Text('تشغيل المحاكاة'))],
  );
}
