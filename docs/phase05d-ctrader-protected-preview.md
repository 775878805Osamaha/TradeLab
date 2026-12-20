# Phase 05D: named Vercel project, protected preview only

Read-only metadata for `prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm`: SSO protection enabled under `all_except_custom_domains`, no project-level route rules, existing verified production domain unchanged. Use the generated deployment URL only, without assigning aliases or modifying access policy. The project reports no hidden Production variables; all nine cTrader/Redis/signer entries returned by the connector are Production-only. No cTrader or Redis Preview credentials were found; no values were decrypted. The API did not return Root Directory, Build Command or Output Directory settings.

Latest existing READY Preview `dpl_6qEDCGzcEEooNQFfNTVj8WBNakh` has no aliases (its target is null). Its complete deployment file listing (five paths) shows `src/api/index.mjs`, `src/package.json`, `src/package-lock.json`, `src/vercel.json`, and the single `out/api/index` function. Build events show output in `/vercel/output`, not that this is a qualified owner-connect build. Do not reuse it for Spotware authorization.

Next safe gate: review/pin a synthetic, no-account preview fixture; inspect its exact output and environment inventory with the operator policy; only then stage to a generated URL with verified SSO. Never promote the preview or use production Redis, cTrader credentials or registered production App Links there. A clean metadata preflight is not a runtime attestation. The existing production constructor is deliberately pinned to the production environment and registered callback; do not loosen it to reuse it in Preview. Existing release functionality remains unchanged. No protected deployment, production changes, secret transfer, OAuth grant or APK was performed here.

05D created protected synthetic deployment
`dpl_DhZRAcR8z3hSbNTYxr7Shxt58J34` using only the standalone fixture files
under the existing project. Vercel reports READY, target null, aliases empty;
a fresh browser at its generated readiness URL was redirected to Vercel login.
Behind-SSO runtime verification is separate from this protection observation.
Production was not changed; the fixture does not initiate Spotware OAuth.
