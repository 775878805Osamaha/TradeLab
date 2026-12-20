# Protected owner-routing fixture (preview only)

Deployable source is exactly package.json, vercel.json, and api/index.mjs at
deployment root. Stage only to a generated preview URL of the named project,
behind existing Vercel SSO, with no custom alias, credentials or production
changes. This fixture has no account or browser inputs, no forms, cookies,
network or token requests, and no redirects. Its App Links response is empty
to avoid trusting any APK with the fixture domain. Readiness is explicitly
disabled and lists the official authorization origin/path as metadata only.
Bare callback and passkey routes always return 404. The entry also refuses
every request outside Preview and every host other than its generated deployment
URL. It does not substitute for production readiness or Spotware consent.

Local tests: node --test fixture.test.mjs.
