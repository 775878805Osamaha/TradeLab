import 'package:flutter/material.dart';
import 'chart_bookmarks.dart';

class ChartBookmarksPage extends StatefulWidget {
  const ChartBookmarksPage({required this.book,required this.scope,
    required this.timestamps,required this.revealedCount,required this.selected,
    required this.onSave,super.key});
  final ChartBookmarkBook book;
  final String scope;
  final List<int> timestamps;
  final int revealedCount;
  final int? selected;
  final Future<bool> Function(ChartBookmarkBook) onSave;
  @override
  State<ChartBookmarksPage> createState()=>_ChartBookmarksPageState();
}
class _ChartBookmarksPageState extends State<ChartBookmarksPage>{
  late ChartBookmarkBook _book=widget.book;
  bool _busy=false;
  String? _error;
  String date(int stamp)=>DateTime.fromMillisecondsSinceEpoch(stamp,isUtc:true).toIso8601String();
  Future<void> _write(ChartBookmarkBook next)async{
    setState((){_busy=true;_error=null;});
    var ok=false;
    try{ok=await widget.onSave(next);}catch(_){}
    if(!mounted)return;
    setState((){_busy=false;if(ok){_book=next;}else{_error='تعذر حفظ العلامة. لم تتغير البيانات المحفوظة.';}});
  }
  Future<void> _edit(int timestamp,String initial)async{
    final name=await showDialog<String>(context:context,builder:(_)=>
      _BookmarkNameDialog(initial:initial));
    if(!mounted||name==null)return;
    try{await _write(_book.save(widget.scope,timestamp,name));}
    on FormatException{setState(()=>_error='تعذر إضافة العلامة. الحد الأقصى 100 علامة.');}
  }
  Future<void> _delete(ChartBookmark bookmark)async{
    final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('حذف العلامة؟'),content:Text(bookmark.name),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('حذف'))]));
    if(mounted&&confirmed==true)await _write(_book.remove(widget.scope,bookmark.timestamp));
  }
  @override
  Widget build(BuildContext context){
    final entries=_book.forScope(widget.scope).reversed.toList();
    final selected=widget.selected;
    final canAdd=selected!=null&&selected<widget.timestamps.length&&selected>=0&&
      ChartBookmarkBook.locate(widget.timestamps[selected],widget.timestamps,widget.revealedCount)==selected;
    return PopScope(canPop:!_busy,child:Scaffold(appBar:AppBar(title:const Text('علامات الشارت')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        const Text('علامات محلية خاصة بالرمز والفريم والمصدر الحالي. لا تنشئ أوامر تداول.'),
        const SizedBox(height:12),
        FilledButton.icon(key:const Key('chart-bookmark-add'),
          onPressed:!canAdd||_busy?null:()=>_edit(widget.timestamps[selected],
            'شمعة ${selected+1}'),icon:const Icon(Icons.bookmark_add_outlined),
          label:const Text('حفظ الشمعة المحددة')),
        if(_busy)const LinearProgressIndicator(),
        if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(entries.isEmpty)const Padding(padding:EdgeInsets.all(24),
          child:Center(child:Text('لا توجد علامات لهذا الشارت'))),
        for(final bookmark in entries)Builder(builder:(context){
          final index=ChartBookmarkBook.locate(bookmark.timestamp,widget.timestamps,widget.revealedCount);
          return Card(child:ListTile(
            key:Key('chart-bookmark-${bookmark.timestamp}'),
            leading:const Icon(Icons.bookmark_outline),
            title:Text(bookmark.name),
            subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(date(bookmark.timestamp),textDirection:TextDirection.ltr),
              if(index==null)const Text('الشمعة غير موجودة في البيانات المحملة'),
            ]),
            onTap:_busy||index==null?null:()=>Navigator.pop(context,bookmark.timestamp),
            trailing:PopupMenuButton<String>(enabled:!_busy,onSelected:(action){
              if(action=='rename'){_edit(bookmark.timestamp,bookmark.name);}
              if(action=='delete'){_delete(bookmark);}
            },itemBuilder:(_)=>const [
              PopupMenuItem(value:'rename',child:Text('إعادة التسمية')),
              PopupMenuItem(value:'delete',child:Text('حذف')),
            ])));
        }),
      ]))));
  }
}

/// The route owns the controller until its exit animation has finished.
class _BookmarkNameDialog extends StatefulWidget{
  const _BookmarkNameDialog({required this.initial});
  final String initial;
  @override
  State<_BookmarkNameDialog> createState()=>_BookmarkNameDialogState();
}
class _BookmarkNameDialogState extends State<_BookmarkNameDialog>{
  late final TextEditingController _controller=TextEditingController(text:widget.initial);
  @override
  void dispose(){_controller.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('اسم العلامة'),
    content:TextField(controller:_controller,maxLength:64,
      key:const Key('chart-bookmark-name'),onChanged:(_)=>setState((){})),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('إلغاء')),
      FilledButton(key:const Key('chart-bookmark-save'),
        onPressed:ChartBookmarkBook.validName(_controller.text)?
          ()=>Navigator.pop(context,_controller.text):null,child:const Text('حفظ'))]);
}
