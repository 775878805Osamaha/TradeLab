# ARM64 Native CLI on a local, authorized phone (no APK)

The default route is a phone connected to your own laptop. This runs a
synthetic offline smoke test of the ARM64 CLI and CPython loader. It does
not install TradeLab, access your existing app data or prove Flutter,
full-model parity, native process crash recovery, or UI performance.
Do not upload the delivery or any private fixtures to a public service.

1. On your laptop, install or locate [official Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools), plus Bash and Python 3.11+.
   The commands below use a Bash terminal (Linux/macOS). On Windows, use
   a Bash setup that can directly invoke the host Platform Tools
   executable, or use a Linux/macOS workstation for this test.
2. Follow the [Android developer options](https://developer.android.com/studio/debug/dev-options)
   guide to enable debugging. Connect to your own laptop by USB data
   cable, unlock the phone, and accept only your laptop's ADB key on the
   phone. For Android 11+, the official [same-network wireless pairing](https://developer.android.com/tools/adb)
   route also works. Never expose ADB on the internet or send a pairing
   code or private key in chat.
3. On that laptop, set `ADB` to the absolute path of the Platform Tools
   adb executable. Use `"$ADB" devices -l` to read the local serial.
   Select the phone explicitly and ensure its state is `device`, not
   `unauthorized` or `offline`.
4. Verify the archive SHA-256 against the separately delivered value.
   Unpack it locally, enter its top-level directory and follow
   `READ_ME_FIRST.md`. The first `doctor` command is read-only and
   reports the actual ABI, kernel architecture and page size.
   Proceed only if the results are `arm64-v8a`, `aarch64`, and 4096
   or 16384 byte pages. Test these two page sizes separately only on
   an authorized target already running with the relevant page size;
   there is no need to change your phone's page mode for first smoke.
5. On a fresh results directory, the wrapper checks the package pin
   and only uploads the checksum-verified synthetic CLI into a new
   temporary scratch directory. It checks the exact Android boot
   before upload and afterward. A possible ADB rebind or reboot
   rejects the result, rather than mixing it with another phone or
   boot. The boot binding retains only a hash, not the raw boot ID.
   The first successful trace should contain five output frames per
   run, reproducible failure/recovery, and two cancellation checks.
   A changed session, partial transfer, or failed validation is not
   accepted. Keep failed outputs as diagnostics, not a success receipt.
6. Return the generated `parity-receipt.json` via a private approved
   channel if you want review. It contains the OS build fingerprint;
   do not post it publicly. Disconnect debugging; revoke your laptop
   key or turn off wireless debugging if you do not need it afterward.

## Optional hosted ARM64 path: read-only feasibility, not used

[Android Device Streaming](https://developer.android.com/studio/run/android-device-streaming)
offers developer-directed ADB-over-TLS access to physical devices. It requires
a compatible Android Studio release or official Android CLI, an authorized
Google account, an eligible Firebase project with access, and an explicit
device reservation. Select native ABI and verify it in read-only preflight;
the model name alone is not proof of ABI or of 16 KiB pages. A newly created
or selected project, remote reservation, credentials and payload transfer
are all separate from local USB debugging. None is needed or authorized
merely because the local inventory is empty.

The current [official streaming quota](https://firebase.google.com/docs/test-lab/usage-quotas-pricing#android_device_streaming)
lists 30 no-cost device minutes per Spark project per month; verify live
project quota and no-billing scope first. Do not use billed projects or
purchase time. If separately approved, only synthetic payloads with
reviewed shareability belong on a remote device. Do not transfer originals,
private market/reference data, checkpoints, credentials, or unfinished
chart captures. End an approved session with the official return/erase
flow. Remote hardware timing does not replace the user's actual phone
comparison, and no session or transfer was initiated in this task.
