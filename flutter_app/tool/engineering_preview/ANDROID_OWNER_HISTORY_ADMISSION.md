# Owner-authorized local history admission (isolated Android only)

Default is disabled: no owner public key is present or inferred. No registration, feed authorization,
download, APK, private strategy, owner key, or test dataset is provided here. A host-only preflight
checks that both the generated Android key and its digest in the CPython package match an explicitly
approved checked-in **public** P-256 SPKI DER anchor, `tl_history_owner_spki.der`.
Signing happens outside the application; never turn an HMAC created over untrusted data into authority.

1. Independently review the **public** venue receipts, exact source SHA, candle grid, scope and horizon.
   Build the TLHIST1 archive via the trusted history producer. Keep the offline signing key separate.
2. From an owner-controlled workstation, run `sign_preview_history.py --help`. The command verifies
   every closed bar, both independent pins and scope before signing the bounded envelope. The payload
   HMAC input is included in the envelope, therefore **is not an authorization secret**. Do not use a
   private strategy/data archive or a shared checkpoint HMAC key. Review the public key before any
   separate owner authorization to enable or build the mount feature.
3. A key-enabled isolated app exposes local SAF selection, requiring a regular descriptor (no pipe),
   without persisted URI access, caller-provided destination, unzip, network fetch, or public writes.
   Select the signed envelope. It verifies signature, size, archive SHA, manifest SHA and HMAC before
   app-private atomic publication. Exactly one authorized generation; no replacement. Close and
   relaunch the process after success to discover it. Remove Trust by omitting/replacing the public
   anchor in a separately authorized build; stale private activation is rejected by changed anchor.
4. The Dart MethodChannel `tradelab.preview.ownerHistory`: null argument for each command;
   `available` bool is public-anchor readiness, `installed` bool is local marker presence (NOT
   verified lease), `import` returns `installed_relaunch` or null on dismissal/cancel, and `cancel`
   reports request acknowledgement, not the outcome. Coverage/run/seek enforce independent history
   worker validation and unchanged runtime/resource limits. No raw failure detail, URI, key or paths
   returned to Dart.

Native Java admission is tested with a synthetic PKI/fixture on the Linux JVM; host/preflight tests
audit source binding. Installed Android SAF, filesystem semantics, and Samsung performance remain
device acceptance. This doesn't qualify TradingView/Pine native parity.
