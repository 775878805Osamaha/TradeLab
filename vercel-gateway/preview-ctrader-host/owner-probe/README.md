# Owner-only cTrader OAuth diagnostic
Never mount this directory in the production TradeLab API. The isolated Vercel project serves this with the certificate-only gateway, with public OAuth disabled.
The deployment pack places owner-check and admission at its root and the three wrappers in api/. Apply vercel.routes.json at the pack root. Adjust module import paths to the pack layout.
Use separate random invitations for the owner and the preflight and deploy only the digests and deadline, never the opaque invitation values or broker or Redis secrets. The preflight may validate the redirect and callback security, but cannot exchange any code. The owner probe accepts explicit demo view-only authority and does not retain tokens or enable market routes.
