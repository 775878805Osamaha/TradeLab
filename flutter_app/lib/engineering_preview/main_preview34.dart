import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'preview34_shell.dart';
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
  bool _dark = false;
  Locale _locale = const Locale('ar');

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'TradeLab Engineering Preview 34',
        debugShowCheckedModeBanner: false,
        theme: preview34Theme(Brightness.light),
        darkTheme: preview34Theme(Brightness.dark),
        themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
        locale: _locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Preview34Shell(
          dark: _dark,
          onDark: (enabled) => setState(() => _dark = enabled),
          locale: _locale,
          onLocale: (locale) => setState(() => _locale = locale),
        ),
      );
}
