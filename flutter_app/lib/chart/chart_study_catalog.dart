import 'package:flutter/material.dart';
import 'chart_study_engine.dart';
import 'chart_study_appearance.dart';

enum StudyCategory { momentum, trend, volatility }

extension StudyCategoryLabel on StudyCategory {
  String get label=>switch(this){
    StudyCategory.momentum=>'الزخم',StudyCategory.trend=>'الاتجاه',
    StudyCategory.volatility=>'التذبذب'};
}

abstract final class StudyCatalog {
  static StudyCategory category(ChartStudy study)=>switch(study){
    ChartStudy.atr||ChartStudy.choppiness=>StudyCategory.volatility,
    ChartStudy.dmi||ChartStudy.macd=>StudyCategory.trend,
    _=>StudyCategory.momentum};
  static String name(ChartStudy study)=>switch(study){
    ChartStudy.rsi=>'مؤشر القوة النسبية',
    ChartStudy.atr=>'متوسط المدى الحقيقي',
    ChartStudy.macd=>'تقارب وتباعد المتوسطات',
    ChartStudy.dmi=>'الحركة الاتجاهية ومتوسط الاتجاه',
    ChartStudy.stochastic=>'المذبذب العشوائي',
    ChartStudy.roc=>'معدل التغير',
    ChartStudy.cci=>'مؤشر قناة السلع',
    ChartStudy.williamsR=>'مدى ويليامز',
    ChartStudy.momentum=>'الزخم',
    ChartStudy.awesomeOscillator=>'المذبذب الرائع',
    ChartStudy.choppiness=>'مؤشر التذبذب'};
  static String aliases(ChartStudy study)=>switch(study){
    ChartStudy.rsi=>'relative strength index',
    ChartStudy.atr=>'average true range',
    ChartStudy.macd=>'moving average convergence divergence',
    ChartStudy.dmi=>'directional movement adx',
    ChartStudy.stochastic=>'stoch',
    ChartStudy.roc=>'rate of change',
    ChartStudy.cci=>'commodity channel index',
    ChartStudy.williamsR=>'williams percent range',
    ChartStudy.momentum=>'mom momentum',
    ChartStudy.awesomeOscillator=>'ao awesome oscillator',
    ChartStudy.choppiness=>'chop choppiness'};
  static List<ChartStudy> filter(String query,{StudyCategory? categoryFilter,
      Set<ChartStudy>? favorites}) {
    final terms=query.trim().toLowerCase().split(RegExp(r'\s+')).where((s)=>s.isNotEmpty);
    return ChartStudy.values.where((s){
      final searchable='${s.title} ${name(s)} ${aliases(s)}'.toLowerCase();
      return (categoryFilter==null||category(s)==categoryFilter) &&
        (favorites==null||favorites.contains(s)) &&
        terms.every(searchable.contains);
    }).toList();
  }
}

class StudyCatalogPage extends StatefulWidget {
  const StudyCatalogPage({required this.active,required this.favorites,
    required this.onAdd,required this.onFavorite,super.key});
  final Set<ChartStudy> active,favorites;
  final ValueChanged<ChartStudy> onAdd,onFavorite;
  @override
  State<StudyCatalogPage> createState()=>_StudyCatalogPageState();
}
class _StudyCatalogPageState extends State<StudyCatalogPage>{
  String _query='';
  StudyCategory? _category;
  bool _onlyFavorites=false;
  late final Set<ChartStudy> _active=Set.of(widget.active);
  late final Set<ChartStudy> _favorites=Set.of(widget.favorites);
  @override
  Widget build(BuildContext context){
    final matches=StudyCatalog.filter(_query,categoryFilter:_category,
      favorites:_onlyFavorites?_favorites:null);
    return Scaffold(appBar:AppBar(title:const Text('مكتبة المؤشرات')),
      body:SafeArea(child:Column(children:[
        Padding(padding:const EdgeInsets.fromLTRB(16,8,16,8),child:TextField(
          key:const Key('study-catalog-search'),onChanged:(v)=>setState(()=>_query=v),
          decoration:const InputDecoration(prefixIcon:Icon(Icons.search),
            hintText:'ابحث بالاسم العربي أو الإنجليزي',border:OutlineInputBorder()))),
        SingleChildScrollView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:16),
          child:Row(children:[
            FilterChip(key:const Key('study-catalog-favorites'),label:const Text('المفضلة'),
              selected:_onlyFavorites,onSelected:(v)=>setState(()=>_onlyFavorites=v)),
            const SizedBox(width:8),
            for(final c in StudyCategory.values) Padding(padding:const EdgeInsetsDirectional.only(end:6),
              child:ChoiceChip(label:Text(c.label),selected:_category==c,
                onSelected:(v)=>setState(()=>_category=v?c:null))),
          ])),
        const Divider(),
        Expanded(child:matches.isEmpty?const Center(child:Text('لا توجد مؤشرات مطابقة')):
          ListView.separated(itemCount:matches.length,separatorBuilder:(_,i)=>const Divider(height:1),
            itemBuilder:(context,i){
              final s=matches[i],added=_active.contains(s);
              return ListTile(key:Key('study-catalog-item-${s.name}'),
                leading:IconButton(key:Key('study-catalog-star-${s.name}'),
                  tooltip:_favorites.contains(s)?'إزالة من المفضلة':'إضافة إلى المفضلة',
                  icon:Icon(_favorites.contains(s)?Icons.star:Icons.star_border),
                  onPressed:(){widget.onFavorite(s);setState((){if(!_favorites.add(s))_favorites.remove(s);});}),
                title:Text(s.title),subtitle:Text(StudyCatalog.name(s)),
                trailing:IconButton(key:Key('study-catalog-add-${s.name}'),
                  tooltip:added?'مضاف بالفعل':'إضافة المؤشر',
                  icon:Icon(added?Icons.check:Icons.add_circle_outline),
                  onPressed:added?null:(){widget.onAdd(s);setState(()=>_active.add(s));}),
              );
            })),
      ])));
  }
}

class StudyAppearanceDialog extends StatefulWidget {
  const StudyAppearanceDialog({required this.study,required this.initial,super.key});
  final ChartStudy study;
  final StudyAppearance initial;
  @override
  State<StudyAppearanceDialog> createState()=>_StudyAppearanceDialogState();
}
class _StudyAppearanceDialogState extends State<StudyAppearanceDialog>{
  late StudyAppearance _draft=widget.initial;
  void _change({int? color,bool resetColor=false,double? width,bool? guides,bool? values,bool? legendValues,bool? collapsed}){
    setState(()=>_draft=_draft.copyWith(color:color,resetColor:resetColor,
      width:width,guides:guides,values:values,legendValues:legendValues,collapsed:collapsed));
  }
  void _plot(String name,StudyPlotStyle style)=>setState(()=>_draft=_draft.withPlot(name,style));
  Widget _plotEditor(String name){
    final style=_draft.plot(name);
    return ExpansionTile(key:Key('study-plot-$name'),
      title:Text(name,textDirection:TextDirection.ltr),
      leading:IconButton(key:Key('study-plot-visible-$name'),
        tooltip:style.visible?'إخفاء الخط':'إظهار الخط',
        icon:Icon(style.visible?Icons.visibility_outlined:Icons.visibility_off_outlined),
        onPressed:()=>_plot(name,StudyPlotStyle(visible:!style.visible,color:style.color,width:style.width))),
      children:[
        Wrap(spacing:6,runSpacing:4,children:[
          ChoiceChip(key:Key('study-plot-auto-$name'),label:const Text('تلقائي'),
            selected:style.color==null,onSelected:(_)=>_plot(name,
              StudyPlotStyle(visible:style.visible,width:style.width))),
          for(final c in StudyAppearance.palette) ChoiceChip(
            key:Key('study-plot-color-$name-$c'),
            label:Container(width:18,height:18,decoration:BoxDecoration(color:Color(c),shape:BoxShape.circle)),
            selected:style.color==c,onSelected:(_)=>_plot(name,
              StudyPlotStyle(visible:style.visible,color:c,width:style.width))),
        ]),
        if(name!='Histogram'&&name!='AO')
          Wrap(spacing:6,children:[
            ChoiceChip(label:const Text('السماكة العامة'),selected:style.width==null,
              onSelected:(_)=>_plot(name,StudyPlotStyle(visible:style.visible,color:style.color))),
            for(final w in StudyAppearance.widths)ChoiceChip(
              key:Key('study-plot-width-$name-$w'),label:Text(w.toString()),
              selected:style.width==w,onSelected:(_)=>_plot(name,
                StudyPlotStyle(visible:style.visible,color:style.color,width:w))),
          ]),
        TextButton(onPressed:()=>_plot(name,const StudyPlotStyle()),child:const Text('استعادة الخط')),
      ]);
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text('مظهر ${widget.study.title}'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('لون الخط الأساسي'),
        Wrap(spacing:6,runSpacing:6,children:[
          ChoiceChip(label:const Text('تلقائي'),selected:_draft.color==null,
            onSelected:(_)=>_change(resetColor:true)),
          for(final c in StudyAppearance.palette) ChoiceChip(
            key:Key('study-color-$c'),label:Container(width:18,height:18,
              decoration:BoxDecoration(color:Color(c),shape:BoxShape.circle)),
            selected:_draft.color==c,onSelected:(_)=>_change(color:c)),
        ]),
        const SizedBox(height:12),
        const Text('سماكة الخط'),
        Wrap(spacing:6,children:[for(final w in StudyAppearance.widths)
          ChoiceChip(key:Key('study-width-$w'),label:Text(w.toString()),
            selected:_draft.width==w,onSelected:(_)=>_change(width:w))]),
        SwitchListTile(contentPadding:EdgeInsets.zero,key:const Key('study-guides-toggle'),
          title:const Text('المستويات المرجعية'),value:_draft.guides,onChanged:(v)=>_change(guides:v)),
        SwitchListTile(contentPadding:EdgeInsets.zero,key:const Key('study-values-toggle'),
          title:const Text('قيم المؤشر على المحور'),value:_draft.values,onChanged:(v)=>_change(values:v)),
        SwitchListTile(contentPadding:EdgeInsets.zero,key:const Key('study-legend-values-toggle'),
          title:const Text('القيم بجانب اسم المؤشر'),value:_draft.legendValues,
          onChanged:(v)=>_change(legendValues:v)),
        SwitchListTile(contentPadding:EdgeInsets.zero,key:const Key('study-collapse-toggle'),
          title:const Text('طي لوحة المؤشر'),value:_draft.collapsed,
          onChanged:(v)=>_change(collapsed:v)),
        if(StudyAppearance.plotNames(widget.study).length>1)...[
          const Divider(),
          const Text('إعدادات كل خط'),
          for(final name in StudyAppearance.plotNames(widget.study))_plotEditor(name),
        ],
        TextButton(onPressed:()=>setState(()=>_draft=StudyAppearance.standard),child:const Text('استعادة الافتراضي')),
      ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('study-appearance-apply'),onPressed:()=>Navigator.pop(context,_draft),child:const Text('تطبيق'))]);
}
