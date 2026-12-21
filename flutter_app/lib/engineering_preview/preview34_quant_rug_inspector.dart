import 'package:flutter/material.dart';

import '../widgets/trade_design_system.dart';
import 'preview34_quant_rug_evidence.dart';
import 'preview34_ui.dart';

class QuantRugInspector extends StatefulWidget {
  const QuantRugInspector({super.key, this.onEvidence});
  final ValueChanged<QuantRugEvidence?>? onEvidence;
  @override
  State<QuantRugInspector> createState() => _QuantRugInspectorState();
}

class _QuantRugInspectorState extends State<QuantRugInspector> {
  final _input = TextEditingController();
  final _pin = TextEditingController();
  QuantRugEvidence? evidence;
  bool open = false;
  bool invalid = false;
  void _clear() {
    if (evidence == null && !invalid) return;
    widget.onEvidence?.call(null);
    setState(() {
      evidence = null;
      invalid = false;
    });
  }

  void _verify() {
    FocusScope.of(context).unfocus();
    try {
      final verified = QuantRugEvidence.parse(
        _input.text,
        expectedDigest: _pin.text.trim(),
      );
      _pin.clear();
      _input.clear();
      setState(() {
        evidence = verified;
        invalid = false;
      });
      widget.onEvidence?.call(verified);
    } on Object {
      widget.onEvidence?.call(null);
      setState(() {
        evidence = null;
        invalid = true;
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String l(String ar, String en) => previewLabel(context, ar, en);
    final result = evidence;
    Widget authority(String label, RugAuthorityObservation row) {
      final value = switch (row.state) {
        RugAuthorityState.observedPresent =>
          l('مرصودة: موجودة', 'Observed present'),
        RugAuthorityState.observedAbsent =>
          l('مرصودة: غير موجودة', 'Observed absent'),
        RugAuthorityState.unknown => l('غير معروفة', 'Unknown'),
      };
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$label · $value'),
        if (row.address case final String address)
          SelectableText(address, textDirection: TextDirection.ltr),
      ]);
    }

    String mintStatus(String s) => switch (s) {
          'observed_legacy_mint' =>
            l('سجل SPL تقليدي مرصود', 'Legacy SPL mint observed'),
          'stale' =>
            l('اللقطة قديمة وقت التقييم', 'Capture was stale at evaluation'),
          'account_missing' => l('حساب الإصدار غير موجود في اللقطة',
              'Mint account missing in capture'),
          'token_2022_unsupported' =>
            l('Token-2022 غير مشمول', 'Token-2022 unsupported'),
          _ => l('برنامج الإصدار غير مشمول', 'Mint program unsupported'),
        };

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      PreviewAction(
        key: const Key('quant-rug-open'),
        label:
            l('تدقيق صلاحيات توكن محفوظة', 'Audit captured token authorities'),
        icon: Icons.expand_more,
        showLabel: true,
        selected: open,
        onPressed: () {
          widget.onEvidence?.call(null);
          if (open) {
            FocusScope.of(context).unfocus();
            _input.clear();
            _pin.clear();
          }
          setState(() {
            open = !open;
            invalid = false;
            evidence = null;
          });
        },
      ),
      if (open) ...[
        Text(l('لقطة بحثية فقط، ليست فحصًا مباشرًا. البصمة لا توثّق المصدر.',
            'Research capture, not a live scan. A fingerprint does not authenticate the source.')),
        TextField(
          key: const Key('quant-rug-pin'),
          controller: _pin,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 64,
          onChanged: (_) => _clear(),
          decoration: InputDecoration(
              labelText: l('بصمة الدليل المحتفظ بها',
                  'Independently retained evidence fingerprint')),
        ),
        TextField(
          key: const Key('quant-rug-paste'),
          controller: _input,
          textDirection: TextDirection.ltr,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 2,
          maxLines: 3,
          maxLength: QuantRugEvidence.maxBytes,
          onChanged: (_) => _clear(),
          decoration: InputDecoration(
              labelText:
                  l('ألصق دليل أداة التدقيق', 'Paste CLI audit evidence')),
        ),
        OutlinedButton(
          key: const Key('quant-rug-verify'),
          onPressed: _verify,
          child: Text(l('تحقّق للعرض فقط', 'Verify for viewing only')),
        ),
        if (invalid)
          Text(
              l('الدليل غير مطابق أو غير صالح.',
                  'Evidence did not match or was invalid.'),
              key: const Key('quant-rug-invalid')),
        if (result != null)
          WorkbenchSurface(
            highlight: true,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  l('دليل بحثي موقوف؛ لا إذن تداول.',
                      'Blocked research evidence. No trading authority.'),
                  key: const Key('quant-rug-result')),
              SelectableText(result.mint, textDirection: TextDirection.ltr),
              Text(l(
                  '${result.cluster} · ${result.source} · الخانة ${result.slot}',
                  '${result.cluster} · ${result.source} · Slot ${result.slot}')),
              Text(mintStatus(result.mintStatus)),
              authority(
                  l('صلاحية الإصدار', 'Mint authority'), result.mintAuthority),
              authority(l('صلاحية التجميد', 'Freeze authority'),
                  result.freezeAuthority),
              Text(l('تركّز حيازة المطوّر غير متحقق منه.',
                  'Developer concentration is unverified.')),
            ]),
          ),
      ],
    ]);
  }
}
