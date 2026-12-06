import 'dart:convert';
import 'chart_viewport.dart';

typedef ChartBookmarkMark = ({int index,String name});

/// A timestamp bookmark is scoped to a real provider, instrument, timeframe
/// and (when applicable) account. It contains no price or trading orders.
class ChartBookmark {
  const ChartBookmark({required this.scope,required this.timestamp,required this.name});
  final String scope,name;
  final int timestamp;
  Map<String,Object> toJson()=>{'scope':scope,'timestamp':timestamp,'name':name};
}

class ChartBookmarkBook {
  ChartBookmarkBook([Iterable<ChartBookmark> items=const []]):items=List.unmodifiable(items);
  final List<ChartBookmark> items;
  static const limit=100;
  static const storageKey='tradelab-chart-bookmarks-v1';
  static bool validName(String value)=>value.trim().isNotEmpty&&value.trim().length<=64&&
    !value.contains(RegExp(r'[\x00-\x1f\x7f]'));
  static bool validScope(String value)=>value.isNotEmpty&&value.length<=256&&
    !value.contains(RegExp(r'[\x00-\x1f\x7f]'));
  static bool validTimestamp(int value)=>value>0&&value<=8640000000000000;
  List<ChartBookmark> forScope(String scope)=>List.unmodifiable(items.where((b)=>b.scope==scope));
  ChartBookmarkBook save(String scope,int timestamp,String name){
    if(!validScope(scope)||!validTimestamp(timestamp)||!validName(name)){
      throw const FormatException('Invalid bookmark');
    }
    final next=items.where((b)=>b.scope!=scope||b.timestamp!=timestamp).toList();
    if(next.length>=limit)throw const FormatException('Bookmark limit');
    next.add(ChartBookmark(scope:scope,timestamp:timestamp,name:name.trim()));
    return ChartBookmarkBook(next);
  }
  ChartBookmarkBook remove(String scope,int timestamp)=>ChartBookmarkBook(
    items.where((b)=>b.scope!=scope||b.timestamp!=timestamp));
  String encode()=>jsonEncode({'version':1,'items':items.map((b)=>b.toJson()).toList()});
  static ChartBookmarkBook decode(String? raw){
    if(raw==null)return ChartBookmarkBook();
    final value=jsonDecode(raw);
    if(value is! Map||value['version']!=1||value['items'] is! List){
      throw const FormatException('Invalid bookmark store');
    }
    final rows=value['items'] as List;
    if(rows.length>limit)throw const FormatException('Bookmark limit');
    var book=ChartBookmarkBook();
    for(final row in rows){
      if(row is! Map||row['scope'] is! String||row['timestamp'] is! int||row['name'] is! String){
        throw const FormatException('Invalid bookmark row');
      }
      final scope=row['scope'] as String,stamp=row['timestamp'] as int;
      if(book.items.any((b)=>b.scope==scope&&b.timestamp==stamp)){
        throw const FormatException('Duplicate bookmark');
      }
      book=book.save(scope,stamp,row['name'] as String);
    }
    return book;
  }

  /// Resolve only visible, unique source timestamps. Never emit marks for
  /// Replay, Range, a different account, or a different instrument.
  List<ChartBookmarkMark> visibleMarks({required String scope,
      required List<int> times,required int count,required ChartViewport viewport,
      required double plotWidth,required bool replay,required bool range}){
    if(replay||range||count<=0||!plotWidth.isFinite||plotWidth<=0)return const [];
    return filterVisible(resolveMarks(scope:scope,times:times,count:count),
      count:count,viewport:viewport,plotWidth:plotWidth);
  }

  List<ChartBookmarkMark> resolveMarks({required String scope,
      required List<int> times,required int count}){
    final scoped=forScope(scope);
    if(scoped.isEmpty||count<=0)return const [];
    final wanted={for(final b in scoped)b.timestamp:b.name};
    final matches=<int,int>{};
    final duplicates=<int>{};
    for(var i=0;i<count&&i<times.length;i++){
      final stamp=times[i];
      if(!wanted.containsKey(stamp))continue;
      if(matches.containsKey(stamp)){duplicates.add(stamp);}else{matches[stamp]=i;}
    }
    final result=<ChartBookmarkMark>[
      for(final entry in matches.entries)
        if(!duplicates.contains(entry.key))(index:entry.value,name:wanted[entry.key]!),
    ]..sort((a,b)=>a.index.compareTo(b.index));
    return List.unmodifiable(result);
  }

  static List<ChartBookmarkMark> filterVisible(List<ChartBookmarkMark> resolved,{
      required int count,required ChartViewport viewport,required double plotWidth}){
    final (start,end)=viewport.visibleIndices(plotWidth:plotWidth,candleCount:count,overdraw:0);
    if(start>=end)return const [];
    return List.unmodifiable(resolved.where((m){
      if(m.index<start||m.index>=end)return false;
      final x=viewport.chartX(index:m.index,candleCount:count,plotWidth:plotWidth);
      return x>=0&&x<=plotWidth;
    }));
  }

  /// Exact lookup within the revealed prefix. Duplicate timestamps are
  /// ambiguous and unavailable rather than selecting an unrelated bar.
  static int? locate(int timestamp,List<int> times,int count){
    if(!validTimestamp(timestamp))return null;
    final end=count.clamp(0,times.length).toInt();
    int? result;
    for(var i=0;i<end;i++){
      if(times[i]!=timestamp)continue;
      if(result!=null)return null;
      result=i;
    }
    return result;
  }
}

/// Separate timestamp resolution from per-frame pixel filtering. A pan or
/// crosshair move never scans the full market history again.
class ChartBookmarkMemo{
  ChartBookmarkBook? _book;
  List<int>? _times;
  String? _scope;
  int _count=-1,_resolutions=0;
  List<ChartBookmarkMark> _resolved=const [];
  int get resolutions=>_resolutions;
  List<ChartBookmarkMark> valuesFor(ChartBookmarkBook? book,{
      required String scope,required List<int> times,required int count,
      required ChartViewport viewport,required double plotWidth,
      required bool replay,required bool range}){
    if(book==null||replay||range||count<=0)return const [];
    if(!identical(book,_book)||!identical(times,_times)||_scope!=scope||_count!=count){
      final next=book.resolveMarks(scope:scope,times:times,count:count);
      _book=book;_times=times;_scope=scope;_count=count;_resolved=next;_resolutions++;
    }
    return ChartBookmarkBook.filterVisible(_resolved,count:count,
      viewport:viewport,plotWidth:plotWidth);
  }
}
