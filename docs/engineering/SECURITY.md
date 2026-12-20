# SECURITY

Read-only Vercel metadata, no values decrypted. Prior d567467e CycloneDX 1.5 lists 179 components. No independent source binding or current CVE clearance. Freqtrade excluded. No new package approvals.

[Current declared Python inventory](evidence/declared-python.cdx.json) has 66 distinct package/version pairs across 12 requirements manifests and one Linux constraints file. 54 also appear in the previous private 179-component inventory. Twelve additional constraint pairs are not evidence of installation. Keep NumPy, pandas and idna profiles isolated. No new dependencies. See [prior source and license register](../phase06/sources.md) and [original research SBOM](../phase06/research.cdx.json). Private historical licenses.csv declarations include UNKNOWN. No live advisory scan or legal clearance. Historical report flags orjson 3.13.0, keep Freqtrade excluded. Execution traces validate amounts before UI access. No access to credentials, orders, private source or protected evaluation data.

The previous licenses.csv has 146 environment rows, eight UNKNOWN. Only 42 of 66 declared pairs have a matching non-UNKNOWN declaration by normalized name and version. Do not treat that as a license grant or a current distribution scan.


## 2026-12-21 · Phase 06

Updated ws in both npm locks and owner runtime byte inventory from 8.22.1 to 8.23.0 for [GHSA-37g9-w4hg-h9qr](https://github.com/advisories/GHSA-37g9-w4hg-h9qr). No deployment. Local clean installs with lifecycle scripts disabled, 18 runtime files checked and six owner entry tests passed. [OSV](evidence/security-audit.json) matched ws before, zero matches after across 26 npm, 87 hosted Pub (job 156432399497) and 66 declared PyPI coordinates. PyPI release metadata checked separately. [CycloneDX](evidence/phase06-sbom.cdx.json) covers alternative profiles, not an installed release. [Register](evidence/licenses.csv) includes npm declarations, PyPI metadata and provisional Pub license families from verified archives. Review distributions and obligations manually. Outstanding Gradle transitives, SDK, native payload, embedded Python, unresolved optional profiles and full static review. Excluded orjson 3.13.0 still has four PYSEC reports. Keep Freqtrade blocked.

Static inventory at aad482b7 of 16 workflows changed in PR #761 found explicit permissions declarations in all 16, no pull_request_target triggers in this subset and 115 uses references without a full commit pin. Review immutable pins and effective permission scope separately. [Workflow counts](evidence/workflow-review.json).
