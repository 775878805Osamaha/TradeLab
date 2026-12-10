TradeLab Witness Sans is a renamed, test-only subset of Noto Sans Regular
(source: Debian's `fonts-noto-core`, upstream
[notofonts/latin-greek-cyrillic](https://github.com/notofonts/latin-greek-cyrillic)).
Refer to the bundled SIL Open Font License 1.1. The font is not listed as a
Flutter application asset or added to any release packages.

Source SHA-256:
`89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d`.

To reproduce, use fontTools 4.61.1 and the exact source font:

```bash
python tool/subset_chart_witness_font.py /path/to/NotoSans-Regular.ttf \
  test/fixtures/fonts/TradeLabWitnessSans-Regular.ttf
```

This subset covers ASCII labels, middle dot, nonbreaking space and ellipsis,
not all Unicode text. During the isolated widget test only, the existing
time ruler's requested Roboto name is bound to the test face. This is a
readable deterministic witness, not a production or TradingView font claim.

TradeLab Witness Arabic is a separate renamed OFL subset of Debian's
Noto Sans Arabic Regular, source SHA-256
`504d7407d86875acf7d04dfaa0fd7524d0b8797723bc4aa18022f29db25b0b6e`.
Use the same script with `--arabic`. It covers the isolated price/time QA
phrases; it is not an application localization font.
