#!/usr/bin/env bash
# Render committed source in independent Git worktrees. Only the evidence
# test is transplanted onto the reference; lib/, runtime and deps stay pinned.
set -euo pipefail

scenario="${1:?capture scenario required}"
output="${2:?absolute evidence directory required}"
[[ "$output" = /* ]] || { echo "Absolute evidence directory required" >&2; exit 2; }
root="$(git rev-parse --show-toplevel)"
candidate="$(git rev-parse --verify HEAD^{commit})"
witness_revision=""
case "$scenario" in
  toolbar)
    baseline=9d745ff9e0d4727572b4a4ea8658bf14def4c771
    witness=test/preview34_chart_toolbar_test.dart
    # Pin the last shared witness before the candidate acquired section-specific selectors.
    witness_revision=1213c52ba2d1ed8bf74d8d6796c5b8da128bde7e
    comparer=preview34_toolbar_pixel_diff.py ;;
  replay)
    baseline=6454467f23d56f1d8d049cd44ccb37e101f3b752
    witness=test/preview34_full_replay_ipc_test.dart
    comparer=preview46_replay_pixel_diff.py ;;
  indicators)
    baseline=6454467f23d56f1d8d049cd44ccb37e101f3b752
    witness=test/preview34_indicator_discovery_evidence_test.dart
    comparer=preview46_indicator_pixel_diff.py ;;
  editor)
    baseline=5d2b88c9283b585f0c0b0fe32b9e657c3bcd166a
    witness=test/preview34_pine_focus_evidence_test.dart
    comparer=preview47_pine_pixel_diff.py ;;
  watchlist)
    baseline=ba17ef80e693ff302fe67e9bb1a0bd020e202aa6
    witness=test/preview34_narrow_watchlist_evidence_test.dart
    comparer=preview48_watchlist_pixel_diff.py ;;
  chart-choices)
    baseline=2705c45c92e3f5d4bcf185d6ad9e0ee42201c137
    witness=test/preview34_chart_choices_evidence_test.dart
    comparer=preview49_chart_choices_pixel_diff.py ;;
  strategy-tester)
    baseline=43130f1954ef68eb6bb2b2764491beabef2fa7d5
    witness=test/preview34_strategy_results_test.dart
    # The live acceptance suite now calls newer report and fixture APIs
    # absent from the baseline. Pin the previously shared visual witness,
    # not either worktree's library modules or dependencies.
    witness_revision=20c311865314d54342b13bd4e7988448802c9378
    comparer=preview50_tester_pixel_diff.py ;;
  responsive-shell)
    baseline=20c311865314d54342b13bd4e7988448802c9378
    witness=test/stage51_responsive_ui_test.dart
    comparer=preview51_responsive_pixel_diff.py ;;
  *) echo "Unknown capture scenario: $scenario" >&2; exit 2 ;;
esac

mkdir -p -- "$output"
scratch="$(mktemp -d)"
cleanup() {
  for side in before after; do
    if [ -e "$scratch/$side/.git" ]; then
      git -C "$root" worktree remove --force "$scratch/$side"
    fi
  done
  rm -rf -- "$scratch"
}
trap cleanup EXIT

if ! git -C "$root" cat-file -e "$baseline^{commit}" 2>/dev/null; then
  git -C "$root" fetch --no-tags --depth=1 origin "$baseline"
fi
git -C "$root" worktree add --detach "$scratch/before" "$baseline"
git -C "$root" worktree add --detach "$scratch/after" "$candidate"
if [[ -n "$witness_revision" ]]; then
  if ! git -C "$root" cat-file -e "$witness_revision^{commit}" 2>/dev/null; then
    git -C "$root" fetch --no-tags --depth=1 origin "$witness_revision"
  fi
  # Use a dedicated test path so the normal candidate acceptance suite
  # still runs unchanged against candidate-only APIs in the regular job.
  witness_source="$witness"
  witness="test/preview_${scenario//-/_}_pinned_visual_witness_test.dart"
  git -C "$root" show "$witness_revision:flutter_app/$witness_source" > "$scratch/after/flutter_app/$witness"
fi
cp -- "$scratch/after/flutter_app/$witness" "$scratch/before/flutter_app/$witness"
witness_sha="$(sha256sum "$scratch/after/flutter_app/$witness" | cut -d ' ' -f 1)"
font_sha=unbundled

if [ "$scenario" = indicators ] || [ "$scenario" = editor ] || [ "$scenario" = watchlist ] || [ "$scenario" = chart-choices ] || [ "$scenario" = strategy-tester ] || [ "$scenario" = responsive-shell ]; then
  font="$(fc-match 'DejaVu Sans' -f '%{file}')"
  test -s "$font"
  font_sha="$(sha256sum "$font" | cut -d ' ' -f 1)"
  export TRADELAB_STAGE46_INDICATOR_FONT="$font"
  if [ "$scenario" = indicators ]; then
    sdk=$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")
    export TRADELAB_STAGE46_ICONS="$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf"
  fi
  export TRADELAB_STAGE47_EDITOR_FONT="$font"
  export TRADELAB_STAGE48_WATCHLIST_FONT="$font"
  export TRADELAB_STAGE49_VISUAL_FONT="$font"
  export TRADELAB_STAGE50_TESTER_FONT="$font"
  export TRADELAB_STAGE51_VISUAL_FONT="$font"
fi

for side in before after; do
  (
    cd "$scratch/$side/flutter_app"
    expected="$candidate"
    flag=0
    if [ "$side" = before ]; then expected="$baseline"; flag=1; fi
    test "$(git rev-parse HEAD)" = "$expected"
    # Do not share generated dependencies or Replay stores across revisions.
    flutter pub get --offline || flutter pub get
    git diff --exit-code -- lib pubspec.yaml ../quant_lab
    case "$scenario" in
      toolbar)
        TRADELAB_STAGE45_EXPECT_BASELINE="$flag" \
        TRADELAB_STAGE45_CHART_RENDER="$output/$side" flutter test --no-pub "$witness" ;;
      replay)
        state="$scratch/state-$side"
        mkdir -m 700 "$state"
        TRADELAB_STAGE46_REPLAY_BASELINE="$flag" \
        TRADELAB_STAGE46_REPLAY_RENDER="$output" \
          flutter test --no-pub \
            --dart-define="TRADELAB_SYNTH_REPLAY_STATE=$state" \
            --dart-define="TRADELAB_SYNTH_REPLAY_PYTHON=$(command -v python)" \
            --dart-define="TRADELAB_SYNTH_REPLAY_QUANT_ROOT=$(realpath ../quant_lab)" \
            --plain-name "isolated chart enters real stdio Replay and reveals a bounded prefix" \
            "$witness" ;;
      indicators)
        cases=("$witness")
        if [ "$side" = after ]; then cases+=(test/preview34_indicator_library_test.dart); fi
        TRADELAB_STAGE46_EXPECT_BASELINE="$flag" \
        TRADELAB_STAGE46_INDICATOR_RENDER="$output/$side" flutter test --no-pub "${cases[@]}" ;;
      editor)
        TRADELAB_STAGE47_EXPECT_BASELINE="$flag" \
        TRADELAB_STAGE47_EDITOR_RENDER="$output/$side" flutter test --no-pub "$witness" ;;
      watchlist)
        TRADELAB_STAGE48_EXPECT_BASELINE="$flag" \
        TRADELAB_STAGE48_WATCHLIST_RENDER="$output/$side" flutter test --no-pub "$witness" ;;
      chart-choices)
        TRADELAB_STAGE49_BASELINE="$flag" \
        TRADELAB_STAGE49_CHART_RENDER="$output/$side" flutter test --no-pub "$witness" ;;
      strategy-tester)
        include="$(python -c 'import sysconfig; print(sysconfig.get_path("include"))')"
        libdir="$(python -c 'import sysconfig; print(sysconfig.get_config_var("LIBDIR"))')"
        library="$(python -c 'import sysconfig; print(sysconfig.get_config_var("LDLIBRARY"))')"
        if [ ! -f "$libdir/$library" ]; then
          libdir="$(python -c 'import sys; from pathlib import Path; print(Path(sys.base_prefix) / "lib")')"
        fi
        bridge="$scratch/strategy-tester-$side.so"
        cc -std=c11 -fPIC -shared -fvisibility=hidden -pthread -DTL_ENABLE_EMBEDDED_REPLAY=1 \
          -Wall -Wextra -Werror -Wl,-z,defs -I"$include" -Wl,-rpath,"$libdir" \
          ../quant_lab/runtime_probe/native.c "$libdir/$library" -o "$bridge"
        TRADELAB_PINE_BRIDGE="$bridge" TRADELAB_PY_HOME="$(python -c 'import sys; print(sys.base_prefix)')" \
        TRADELAB_PINE_MODULES="$(realpath ../quant_lab)" TRADELAB_STAGE50_TESTER_BASELINE="$flag" \
        TRADELAB_STAGE50_TESTER_RENDER="$output/$side" flutter test --no-pub "$witness" ;;
      responsive-shell)
        TRADELAB_STAGE51_BASELINE="$flag" \
        TRADELAB_STAGE51_RESPONSIVE_RENDER="$output/$side" \
          flutter test --no-pub "$witness" | tee "$output/$side.log" ;;
    esac
    git diff --exit-code -- lib pubspec.yaml ../quant_lab
  )
done

python "$scratch/after/flutter_app/tool/$comparer" "$output"
(
  cd "$output"
  printf 'before=%s\nafter=%s\nfixture=synthetic Flutter Linux (%s)\nwitness=%s\nwitness_sha256=%s\nfont_sha256=%s\nwitness_commit=%s\n' \
    "$baseline" "$candidate" "$scenario" "$witness" "$witness_sha" "$font_sha" "${witness_revision:-$candidate}" > SOURCE.txt
  find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs sha256sum > SHA256SUMS
)
