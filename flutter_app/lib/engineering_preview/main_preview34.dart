import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'preview34_shell.dart';
import 'preview34_preferences.dart';
import 'preview34_ui.dart';

/// Deliberately separate entrypoint. The default and the delivered Build 1340
/// are not switched to it, and no package builder is triggered.
void main() => runApp(const EngineeringPreview34());

class EngineeringPreview34 extends StatefulWidget {
  const EngineeringPreview34({super.key});

  @override
  State<EngineeringPreview34> createState() => _EngineeringPreview34State();
}

class _EngineeringPreview34State extends State<EngineeringPreview34> {
  final _store = const Preview34PreferenceStore();
  Preview34Preferences _preferences = const Preview34Preferences();
  Future<void> _writes = Future.value();
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final revision = _revision;
    try {
      final loaded = await _store.load();
      if (mounted && revision == _revision)
        setState(() => _preferences = loaded);
    } on Object {
      // Device storage unavailable; this process keeps its user selection.
    }
  }

  void _change({bool? dark, String? language}) {
    final next = Preview34Preferences(
        dark: dark ?? _preferences.dark,
        language: language ?? _preferences.language);
    _revision++;
    setState(() => _preferences = next);
    _writes = _writes.then((_) => _store.save(next)).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TradeLab Engineering Preview 34',
        debugShowCheckedModeBanner: false,
        theme: preview34Theme(Brightness.light),
        darkTheme: preview34Theme(Brightness.dark),
        themeMode: _preferences.dark ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(_preferences.language),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Preview34Shell(
          marketRefreshEnabled: true,
          marketTickerEnabled: true,
          dark: _preferences.dark,
          onDark: (enabled) => _change(dark: enabled),
          locale: Locale(_preferences.language),
          onLocale: (locale) => _change(language: locale.languageCode),
        ),
      );
}
