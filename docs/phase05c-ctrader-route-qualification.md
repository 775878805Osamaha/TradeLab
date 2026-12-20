# Phase 05C: cTrader production route qualification

## Verified read-only evidence

- Vercel project `prj_5IwFEeLP9unCEBYWaKXcFvaGfbgm` (`tradelab-ctrader-preview-ro`); the production hostname currently resolves in Vercel's deployment lookup to READY deployment `dpl_Eu5KwNEei22QCnkdsU5PR8YMVmiM`, created 2026-12-14 UTC. The deployment has no Git source record in the returned metadata. The project API did not return its configured Root Directory, Build Command or Output Directory; the emitted artifact evidence below is not a claim about those settings.
- Its complete deployment file tree (21/21) has source under `src/` and only four emitted functions under `out/api/`: `owner`, `owner-callback`, `readiness`, `readonly`. The exact deployed `src/vercel.json` rewrites legacy `/auth/ctrader/preview34/owner-check` and `/auth/ctrader/preview34/readiness` but has no rewrite for `owner-connect`, `owner-connect/readiness`, `owner-connect/options`, or `owner-connect/verify`. Thus the owner-connect 404 is reached before the current gateway handler or Spotware authorization. A valid association response does not establish that the new routes exist.
- A newer ERROR deployment `dpl_A42GE793TQZbxbN9KyBKJgKkSa3y` shows a separate `node vault-check.mjs` build command exiting 1, even though the test log prints its encrypted atomic rotation/restart witness. No evidence it was promoted to the live alias or was the current owner-connect bundle.
- Production variable metadata lists the cTrader client pair and Redis REST variable names (not values). The visible list does not include the dedicated runtime enable, origin, registered callback/application pins, or the four owner runtime keys. Hidden or runtime-only variables cannot be inferred from the visible list. The stock prebuilt entry intentionally has no owner-connect host admission; adding variables alone would not activate it.

## Owner action and acceptance gate

**Single owner action:** Grant scoped access to this exact Vercel project for inspecting its private configuration and staging the protected owner gateway, or carry out that guarded setup in the dashboard as owner. Use the existing registered TradeLab Osamah application, verify the registered callback and actual OAuth Client ID, and provision only the dedicated owner runtime settings in Vercel; do not transfer credentials in chat. Select a candidate only after the approved host admission adapter, per-installation passkey custody, and limited prebuilt route inventory are qualified. Do not promote the existing default package, an arbitrary preview, or the failed vault witness to work around the 404.

Required protected settings to verify, by name only:
`PREVIEW_CTRADER_OWNER_DATA_ENABLED`, `PREVIEW_CTRADER_ORIGIN`,
`PREVIEW_CTRADER_REGISTERED_CALLBACK`, `PREVIEW_CTRADER_REGISTERED_APPLICATION_ID`,
`PREVIEW_CTRADER_OWNER_CALLBACK_KEY_B64`, `PREVIEW_CTRADER_OWNER_MOBILE_KEY_B64`,
`PREVIEW_CTRADER_OWNER_HANDOFF_KEY_B64`, `PREVIEW_CTRADER_OWNER_VAULT_KEY_B64`.
Preserve the existing signer pin and its verification, and do not alter the registered scope.

Run `node scripts/qualify-owner-route-inventory.mjs sanitized-inventory.json` from `vercel-gateway/` before consideration for deployment. The input needs a complete `functions` array of URL paths and either a `format: "prebuilt"` with no rewrites or `format: "vercel-output"` with literal rewrite records and `complete: true`. Normalize successful output file inventory from the platform to function URL paths; never infer absence from a truncated listing. The tool proves mount evidence only, not handler behavior, authorization, or runtime. After qualification, check production using `qualify-owner-public.mjs`; anonymous owner and bare callback must still be refused, while readiness and association must match their exact contracts. Only then can an actual owner complete passkey admission and official Spotware consent (`scope=accounts`, demo only) to verify App Links, account discovery, symbols, historical candles, and live read-only prices.

No production configuration or credentials were changed; no OAuth grant or real account test was initiated.
