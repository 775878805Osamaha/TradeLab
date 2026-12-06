import 'chart_study_engine.dart';
import 'chart_study_visual_style.dart';

/// Render-only overrides. Calculated series remain immutable and unchanged.
/// A null color retains the engine's native directional histogram palette.
class StudyAppearance {
  const StudyAppearance({this.color, this.width = 1.25,
    this.guides = true, this.values = true});
  final int? color;
  final double width;
  final bool guides, values;
  static const standard = StudyAppearance();
  static const palette = [0xFF2962FF,0xFF7E57C2,0xFF26A69A,
    0xFFEF5350,0xFFFF9800,0xFF607D8B,0xFF00BCD4];
  static const widths = [1.25,2.0,3.0];
  bool get isDefault => color == null && width == 1.25 && guides && values;
  int colorFor(ChartStudy study, ChartStudyLine line, int index,
      {required bool primary}) {
    if (primary && color != null) return color!;
    return ChartStudyVisualStyle.lineColor(study,line,index);
  }
  Map<String,Object?> toJson()=>{'color':color,'width':width,'guides':guides,'values':values};
  static StudyAppearance? decode(Object? raw) {
    if(raw is! Map || raw.length!=4) return null;
    final color=raw['color'], width=raw['width'];
    final guides=raw['guides'],values=raw['values'];
    if((color!=null && (color is! int || !palette.contains(color))) ||
        width is! num || !widths.contains(width.toDouble()) ||
        guides is! bool || values is! bool) return null;
    return StudyAppearance(color:color as int?,width:width.toDouble(),guides:guides,values:values);
  }
  @override
  bool operator ==(Object other)=>other is StudyAppearance &&
    other.color==color && other.width==width && other.guides==guides && other.values==values;
  @override
  int get hashCode=>Object.hash(color,width,guides,values);
}
