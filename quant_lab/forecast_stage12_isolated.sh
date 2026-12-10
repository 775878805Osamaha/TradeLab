#!/bin/sh
# Local offline runner: caller supplies audited, prepared directories.
# The source archive argument is the exact pinned three-file tar, not a release bundle.
# Usage: sh quant_lab/forecast_stage12_isolated.sh PYTHON_ROOT SITE SOURCE_ARCHIVE MODEL_PACKAGE MODEL_CHECKPOINT TOKEN_CHECKPOINT
set -eu
if [ "$#" -ne 6 ]; then
    printf '%s\n' 'Expected PYTHON_ROOT SITE SOURCE_ARCHIVE MODEL_PACKAGE MODEL_CHECKPOINT TOKEN_CHECKPOINT' >&2
    exit 2
fi
q="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
p="$(realpath -- "$1")"
site="$(realpath -- "$2")"
archive="$(realpath -- "$3")"
model="$(realpath -- "$4")"
checkpoint="$(realpath -- "$5")"
token="$(realpath -- "$6")"
exec unshare -Urn bwrap --unshare-user --unshare-pid --unshare-ipc --unshare-uts \
  --cap-drop ALL --die-with-parent --new-session --clearenv --tmpfs /tmp \
  --setenv USER kronos --setenv TORCHINDUCTOR_CACHE_DIR /tmp/torchinductor \
  --ro-bind /usr/lib /usr/lib --ro-bind /usr/lib64 /usr/lib64 \
  --symlink usr/lib /lib --symlink usr/lib64 /lib64 --dev /dev \
  --ro-bind "$p" /run/python --ro-bind "$site" /run/site \
  --ro-bind "$model" /run/official/model --ro-bind "$archive" /run/source.tar.gz \
  --ro-bind "$checkpoint" /run/mini --ro-bind "$token" /run/token \
  --ro-bind "$q/forecast_stage12_native.py" /run/experiment.py \
  --ro-bind "$q/forecast_kronos_cpu_experiment.py" /run/gateway/quant_lab/forecast_kronos_cpu_experiment.py \
  --ro-bind "$q/forecast_ohlc_geometry.py" /run/gateway/quant_lab/forecast_ohlc_geometry.py \
  --ro-bind "$q/forecast_stage11.py" /run/gateway/quant_lab/forecast_stage11.py \
  --ro-bind "$q/forecast_stage12.py" /run/gateway/quant_lab/forecast_stage12.py \
  --ro-bind "$q/forecast_regimes.py" /run/gateway/quant_lab/forecast_regimes.py \
  --ro-bind "$q/forecast_experiment.py" /run/gateway/quant_lab/forecast_experiment.py \
  --ro-bind "$q/kronos_grid_adapter.py" /run/gateway/quant_lab/kronos_grid_adapter.py \
  --ro-bind "$q/forecast_grid.py" /run/gateway/forecast_grid.py \
  --ro-bind "$q/forecast_grid_diagnostic.py" /run/gateway/forecast_grid_diagnostic.py \
  --ro-bind "$q/forecast_ablation.py" /run/gateway/forecast_ablation.py \
  --ro-bind "$q/forecast_distribution.py" /run/gateway/quant_lab/forecast_distribution.py \
  --setenv PYTHONPATH /run/gateway:/run/official:/run/site \
  --setenv PYTHONDONTWRITEBYTECODE 1 --setenv OMP_NUM_THREADS 1 --setenv OPENBLAS_NUM_THREADS 1 \
  --setenv TZ UTC --setenv HF_HUB_OFFLINE 1 --setenv PYTHONHASHSEED 0 \
  --chdir /run -- "/run/python/bin/python" -B /run/experiment.py
