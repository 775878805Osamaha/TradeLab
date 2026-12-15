# Trusted-owner passkey proof (unmounted)

This builds the verifier behind a future self-service cTrader flow. It does **not** enroll the user, expose an HTTP route, change Vercel, or authorize a broker. Without an existing, privately enrolled owner credential the service is closed. The pre-existing manual owner invitation path still works. Android App Links is a separate signed-package gate, not the human's identity.

## Actual invariants tested here

- The pinned SimpleWebAuthn server verifies real ES256 assertions, device user verification, actual RP ID, HTTPS origin, and challenge; the configured discoverable passkey ID and any userHandle in the assertion must match the private current owner record. Options do not disclose the pinned credential ID.
- Redis consumes one short-lived browser challenge atomically before verification. A second CAS bound to the exact enrolled owner epoch, record revision, account and credential fences revocation and competing zero-counter authenticators. Redis TIME prevents write receipts for an expired challenge, and KEEPTTL cannot extend enrollment.
- Only the in-process original proof object is usable once by the server-only authorization-state adapter. Clones/raw browser data cannot mint a redirect. The resulting cTrader URL restricts scope to accounts, pins the registered callback and stores a short signed state carrying the owner epoch. Exact-host callback rechecks same enrolled owner/account/epoch before allowing the existing provider exchange path.
- Real isolated loopback Redis plus two separate proof instances and actual signed WebAuthn fixtures pass. None of these tests phones home, installs an owner credential, calls an OAuth provider, or establishes Android or hosted Redis acceptance.

## How this reaches the app

An operator-approved passkey enrollment and protected device/browser admission must be added before exposing any browser options path. Do not expose a public enrollment, challenge mint, raw invite, or operator endpoint. Before deployment, the prebuilt function's reviewed runtime manifest must explicitly include any new WebAuthn dependencies, and isolated artifact tests must prove imports and disabled-by-default behavior without repository node_modules. Real Android Chrome/passkey, registered-host OAuth callback, App Links and companion device proof require their own acceptance checks. Selecting from more than one eligible DEMO account after provider approval still needs a protected scoped chooser; this proof intentionally admits only an already pinned DEMO identity.

References: [SimpleWebAuthn Server](https://simplewebauthn.dev/docs/packages/server/) and [public-key request options](https://developer.mozilla.org/en-US/docs/Web/API/PublicKeyCredential/parseRequestOptionsFromJSON).
