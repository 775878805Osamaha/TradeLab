# Optional Linux Replay tape experiment (Stage 26)

No automatic extension loading, Android integration, store-default change, or
APK build. The experiment accepts only the data-only TLRBN002 tape **after**
existing store authentication and bounds checking. The normal checked Python
graph reconstruction and checkpoint provenance remain in place. Nothing on
disk selects native code. Build locally from trusted source, never from an
untrusted binary. The default runtime need not have a compiler or extension.

From repository root:

```sh
python quant_lab/replay_lab/build_native_tape.py /separate/private/lab-build
PYTHONPATH=quant_lab python quant_lab/replay_lab/verify_native_tape.py /separate/private/lab-build
PYTHONPATH=quant_lab python quant_lab/replay_lab/run_native_seek.py /separate/private/lab-build \
  WORKSPACE_PRIVATE_FIXTURES PRIVATE_EXTENSION PRIVATE_SOURCE PRIVATE_PACK_DIRECTORY \
  --mode binary-dense --oracle PRIVATE_ORACLE --progress PRIVATE_NEW_TRACE
```

Use only the release-approved private development oracle; change the arguments
to the relevant full acceptance cohort. Any extension vs normal comparison
must use identical index spacing, targets, and CPU affinity. Do not publish
keys, binary packs or raw private fixture data. Python is the reference.
