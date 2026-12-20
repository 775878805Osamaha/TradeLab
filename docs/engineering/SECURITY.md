# SECURITY

Read-only Vercel metadata, no values decrypted. Prior d567467e CycloneDX 1.5 lists 179 components. No independent source binding or current CVE clearance. Freqtrade excluded. No new package approvals.

[Current declared Python inventory](evidence/declared-python.cdx.json) has 66 distinct package/version pairs across 12 requirements manifests and one Linux constraints file. 54 also appear in the previous private 179-component inventory. Twelve additional constraint pairs are not evidence of installation. Keep NumPy, pandas and idna profiles isolated. No new dependencies. See [prior source and license register](../phase06/sources.md) and [original research SBOM](../phase06/research.cdx.json). Private historical licenses.csv declarations include UNKNOWN. No live advisory scan or legal clearance. Historical report flags orjson 3.13.0, keep Freqtrade excluded. Execution traces validate amounts before UI access. No access to credentials, orders, private source or protected evaluation data.

The previous licenses.csv has 146 environment rows, eight UNKNOWN. Only 42 of 66 declared pairs have a matching non-UNKNOWN declaration by normalized name and version. Do not treat that as a license grant or a current distribution scan.
