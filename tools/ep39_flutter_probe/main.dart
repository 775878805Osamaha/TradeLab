import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'engineering_preview/preview34_preferences.dart';

void main() => runApp(const MaterialApp(home: Probe()));

class Probe extends StatefulWidget {
  const Probe({super.key});
  @override
  State<Probe> createState() => _Probe();
}

class _Probe extends State<Probe> {
  static const store = FlutterSecureStorage();
  static const preferences = Preview34PreferenceStore();
  static const channel = MethodChannel('synthetic.storage');
  static const key = 'synthetic-envelope';
  String status = 'READY';
  void require(bool yes) { if (!yes) throw StateError('probe'); }
  Future<void> check() async {
    if (status != 'READY') return;
    setState(() => status = 'RUNNING');
    var step = 'read';
    try {
      final old = await store.read(key: key);
      final phase = await store.read(key: 'phase');
      final profile = await preferences.load();
      if (phase == null) {
        require(old == null && !profile.dark && profile.language == 'ar');
        step = 'preferences';
        await preferences.save(const Preview34Preferences(dark:true, language:'en'));
        step = 'create';
        final wire = await channel.invokeMethod<String>('create');
        require(wire != null && wire.isNotEmpty);
        await store.write(key:key,value:wire);
        await store.write(key:'phase',value:'draft');
      } else {
        require(old != null && profile.dark && profile.language == 'en');
        require(phase == 'draft' || phase == 'committed');
        require(await store.read(key:'synthetic-interruption') == null);
      }
      step = 'reopen';
      final raw = await store.read(key:key);
      require(raw != null && (old == null || raw == old));
      require(await channel.invokeMethod<String>('verify',raw) == 'verified');
      require(await store.read(key:key) == raw && (await preferences.load()).dark);
      if (phase == null) {
        step = 'interrupt';
        await store.write(key:'synthetic-interruption',value:'x' * 1048576);
        throw StateError('test write unexpectedly returned');
      }
      if (phase == 'draft') await store.write(key:'phase',value:'committed');
      status = phase == null ? 'STAGED' : phase == 'draft' ? 'RECOVERED' : 'RESTARTED';
    } catch (e) {
      status = 'FAIL $step ${e.runtimeType}';
    }
    if (mounted) setState(() {});
    debugPrint('TLFlutter $status');
  }
  @override
  Widget build(BuildContext context) => Scaffold(body: Center(child:
    SizedBox(width:260,height:160,child:FilledButton(onPressed:check,child:Text(status)))));
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => debugPrint('TLFlutter READY'));
  }
}
