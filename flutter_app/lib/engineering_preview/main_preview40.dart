import 'dart:async';
import 'package:flutter/material.dart';
import 'ep40_account.dart';
import 'ep40_session.dart';
import 'main_preview34.dart';
import 'preview34_settings.dart';

void main() => runApp(const EngineeringPreview40());

/// Only the opt-in EP40 host installs this route and device channel.
class EngineeringPreview40 extends StatefulWidget {
  const EngineeringPreview40({super.key});
  @override
  State<EngineeringPreview40> createState() => _EngineeringPreview40State();
}

class _EngineeringPreview40State extends State<EngineeringPreview40> {
  final session = Ep40Session();
  @override
  void initState() {
    super.initState();
    unawaited(session.start());
  }
  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => PreviewAccountRoute(
    builder: (_) => Ep40Account(session: session),
    child: const EngineeringPreview34(),
  );
}
