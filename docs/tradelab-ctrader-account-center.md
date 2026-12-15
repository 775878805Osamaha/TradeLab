# cTrader account center: linked-device controls and rollout boundary

The Settings and Account routes now expose the same real cTrader controls. In a configured Android build, Connect first verifies the package's Android App Links and initiates the existing protected device pairing. The button is not offered on an unconfigured build. The approved owner invitation still establishes ownership before broker OAuth; the app does not replace that prerequisite with App Links or claim that a public user can self-enroll.

Once a paired DEMO account is selected, the app checks its bound mobile session, fetches the broker's catalog, fetches one bounded sample of closed 5m history for a real catalog symbol, and separately requests one fresh read-only BID/ASK snapshot. The snapshot is not a continuous stream or a bar and expires against the oldest side's source timestamp. It is never an execution input. The UI shows catalog versus history outcomes and never calls a session synced merely because the user tapped Connect. Account identifiers are masked; broker metadata is displayed only when supplied. Refresh and chart navigation use the selected account's verified context.

Local disconnect clears this process only. Server retirement uses that app credential alone, without sending a caller-selected owner/account. It only reports success on an empty HTTP 204 after durable retirement. A transport failure stops local reads and allows explicitly retrying retirement. It does not assert that permission was withdrawn in the cTrader account UI. The broker access-token refresh remains server-side under the vault in the existing authorized context; the app does not extend its own local lease or keep provider secrets or mobile session tokens on disk.

Android can return from the browser after process death. Only an explicitly opened owner flow has its short-lived PKCE proof written to platform secure storage; the exact origin, lifetime and App Links are checked, and the record is consumed before any redemption request. It contains no account number, URL, ticket, OAuth token or mobile bearer. Cancellation and late asynchronous callbacks remain fenced.

## Remaining self-service and hosted acceptance

- True self-serve opening of official OAuth without manually pasting an owner invitation needs a pre-enrolled owner identity, e.g. a verified owner passkey. Android App Links proves the app association, not the owner. Do not add an anonymous mint endpoint, accept unverified device credentials, or replace admission by broker OAuth itself.
- Preserve the fixed registered origin and signer, 46509, scopes, Redis owner/vault fences and fail-closed state. A protected candidate on a staging host is not proof of exact-host callback. Production, hosted Redis, signed Android native return, the broker-approved DEMO session and live-stream transport remain separate; no request to connect the owner's actual broker account is needed while preparing them.
- The local bilingual Flutter account panel tests use mock broker data and verify actionable controls, cold recovery, stale data, and exact revocation. Gateway tests run without credential injection. A picture of this fixture is UI evidence only.

### Local deployment boundary for owner self-service

The applicant can use the in-app connection only after the protected host
qualifies private owner admission. The current audited Vercel build intentionally
excludes the owner-connect, options and verify mounts as well as the private
passkey registrar, Redis custody and test fixture. The production-shaped
local test verifies those routes return empty no-store 404s, even with the
existing owner-data flag present, without initializing a runtime, issuing
cookies or redirecting to the provider. Flutter treats this as unavailable and
does not fall back to an invitation.

Before any authorized deployment, separately verify approved private key
injection for callback, mobile, handoff and vault; pin the existing origin,
registered callback and application; qualify hosted Redis and a registered
owner passkey; and verify exact signed Android App Links. Packaging, local
regressions and a certificate-only route are not production admission,
consent or proof of broker data.


### Owner retirement during an in-flight callback

A successful private passkey callback returns a grant branded only inside
the callback module. It rechecks current passkey authority before exchange,
before publishing the mobile binding and immediately before returning a
credential. It never exposes the owner epoch. If verification fails, the
synthetic test confirms the just-created lease is retired, and only the
exact original Redis bytes are eligible for cleanup. A replacement binding
is not removed. The branded legacy invitation path remains unchanged.

These local race tests do not enable any hosted route or constitute a
distributed atomic guarantee after the final check. Existing sessions and
their explicit retirement behavior are unchanged.
