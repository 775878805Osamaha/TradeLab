# Samsung / Termux: phone-only diagnostic and direct synthetic smoke

This adds two small download-and-run Python files for the previously verified
Termux bundle. They do not replace the bundle, install a TradeLab APK,
read application data, or use root. Successful ARM64 execution needs the
owner's actual receipt. There is no device-wide compatibility claim.

## Preferred path: no ADB

With wireless debugging switched off, open the existing private bundle in Termux.
The direct launcher checks that it is inside the package's Termux-private home,
requires an unprivileged Android ARM64 process, checks all the exact Stage 23
native payload hashes and validates the page size. It attempts stock execution
of the pinned Bionic CLI only, with a narrow environment; it does not use
an execution-policy workaround. A successful run compares the five synthetic
frames and both cancellation cases three times to the already pinned Linux
oracle, and writes only the sanitized receipt:
guest-direct/parity-receipt.json. Actual linker/CPython/loader problems or
OEM policy refusals are reported by code, not masked as successful runs.

[Android execution policy](https://developer.android.com/about/versions/10/behavior-changes-10#execute-permission)
and [Termux execution environment](https://github.com/termux/termux-packages/wiki/Termux-execution-environment)
describe why ability to execute files in the private home depends on the installed
Termux build and Android security policy.

## If the direct path is refused: diagnose existing local ADB

The existing launcher suppressed ADB stderr and collapsed network, protocol,
and authorization failures into one error. The diagnostic add-on continues
to keep stderr private, but emits only a scripted status label and explanation.
It separates dedicated local server startup (prepare), the one-shot Android
pairing endpoint (pair), and an actual authenticated connection (check).
A reported pairing failure does not automatically mean wrong code or a
Samsung bug. Port refusal can mean the dialog closed, the port changed, or
loopback is not available. Protocol failure is not the same as an explicitly
returned auth rejection. The actual root cause is unconfirmed until a
stage-specific status comes from the handset.

Follow the official [Android ADB guide](https://developer.android.com/tools/adb#wireless-adb)
for the distinct pairing and connection endpoints. This add-on accepts only
port digits and fixes the endpoint to loopback. Prepare runs before opening
the temporary dialog, so local server startup does not spend dialog lifetime.
The pairing code is interactive only, not echoed, placed on argv or
written to a file; fixed error labels never interpolate raw ADB output.
Even an ADB command returning zero is not proof of a working transport;
check requires actual device state and locally matched device context.
No public or LAN fallback, port forwarding, or retries are performed.

The two paths are synthetic proof only, not a Flutter, touch latency, or
production-replay acceptance result.
