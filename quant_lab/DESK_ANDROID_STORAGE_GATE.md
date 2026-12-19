# Android Desk storage gate (04D)

The Android host selects a fixed research directory, `no_backup/quant-desk-research-v1`.
The AOSP `no_backup` parent can have mode 0771. Research itself requires an
app-owned, non-symlink mode 0700 child; its database and archive metadata
are owner-only. The dedicated same-UID process takes an OS lease before
initializing the app schema. It takes no path, trust key, raw row, or order
permission from the application protocol.

The service reuses the existing `engineering33/trusted-history-v1` mount.
The Android owner-history admission path independently verifies the signed
envelope before publishing the archive; the private metadata must still match
the packaged trust anchor, and every research read passes the existing
sealed-history verifier. Public market chart cache files are **not** fallback
research authorities. On a blank installation without a signed archive and
packaged trust anchor, new archive-dependent research remains unavailable.
Previously saved reports can still reopen from their admitted snapshots
without downloading the earlier archive or restarting the engines.

The shared research data schema uses the existing atomic SQLite transaction
path, with mobile WAL, synchronous FULL, automatic WAL checkpointing and a
version marker for the mobile profile. Version 0 can enter the profile
without truncating old research; unknown versions are rejected. The DB page
limit is 12 MiB, with 48 MiB / 2,048 immutable content artifacts and existing
bounded research scope and job count. WAL can temporarily grow during writes;
these are component limits, not a measured Android aggregate RSS/disk claim.
Only uncommitted staging matching known private names can be cleaned. A failed
quota check or corrupt artifact does not erase prior reports.

Host regression: `PYTHONPATH=quant_lab python -m unittest -v test_desk_agent_android test_desk_agent_bridge`.
Tests include genuine Linux WAL recovery after process kill, uncommitted
transaction rollback, schema enrollment, malformed DB/receipt rejection,
sealed research reopening, no wire paths, and quota refusal. This does not
substitute for Android Binder runtime recovery and Samsung device acceptance.
