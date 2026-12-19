"""Validate the offline Quant Desk source inventory; never load upstream code."""
from __future__ import annotations

import json
from pathlib import Path, PurePosixPath
import re
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = ROOT / "quant_source_registry.json"
SOURCES = {
    "openai-agents": ("A", "openai/openai-agents-python"),
    "rd-agent": ("A", "microsoft/RD-Agent"),
    "qlib": ("A", "microsoft/qlib"),
    "kronos": ("A", "shiyu-coder/Kronos"),
    "timesfm": ("A", "google-research/timesfm"),
    "riskfolio": ("A", "dcajasn/Riskfolio-Lib"),
    "quantstats": ("A", "ranaroussi/quantstats"),
    "aggr": ("B", "Tucsky/aggr"),
    "openbb": ("B", "openbq-org/OpenBB"),
    "liquidation-map": ("B", "aoki-h-jp/py-liquidation-map"),
    "nautilus": ("C", "nautechsystems/nautilus_trader"),
    "lean": ("C", "QuantConnect/Lean"),
    "finrl": ("D", "AI4Finance-Foundation/FinRL"),
    "finrl-x": ("D", "AI4Finance-Foundation/FinRL-Trading"),
    "pumpgrok": ("E", "swcstudiospace/PumpGrok"),
}
STATUSES = frozenset({
    "Already Integrated", "Integrated", "Partially Integrated",
    "Research Reference", "Blocked", "License Restricted",
})
ACTIVE = frozenset({"Already Integrated", "Integrated", "Partially Integrated"})
TEXT_FIELDS = frozenset({
    "name", "version", "license", "security_findings", "supported_platforms",
    "model_weight_license", "dataset_license", "integration_method",
    "external_service_requirements", "resource_requirements", "test_evidence",
})
FIELDS = TEXT_FIELDS | {
    "id", "priority", "repository", "commit_sha", "dependencies",
    "integration_status", "upstream_evidence_paths", "additional_evidence_urls",
    "tradelab_evidence",
}
_PATH = re.compile(r"[A-Za-z0-9_./-]+")
_SHA = re.compile(r"[a-f0-9]{40}")


def _path(value):
    return (type(value) is str and bool(_PATH.fullmatch(value))
            and value == str(PurePosixPath(value))
            and not value.startswith("/")
            and not {"..", "."}.intersection(value.split("/")))


def _https(value):
    if type(value) is not str or not value or any(ord(c) <= 32 for c in value):
        return False
    try:
        u = urlsplit(value)
        return (u.scheme == "https" and u.hostname not in (None, "")
                and u.username is None and u.password is None and u.port is None
                and not u.fragment and not u.query)
    except ValueError:
        return False


def _text(value):
    return type(value) is str and 0 < len(value) <= 1600 and value == value.strip()


def _sequence(items, check, minimum=0, maximum=32):
    return (type(items) is list and minimum <= len(items) <= maximum
            and all(check(x) for x in items) and len(set(items)) == len(items))


def validate(registry, *, root=ROOT):
    """Reject unknown sources, unverifiable paths and unsupported delivery claims.

    This is metadata lint, not a malware scan, signature, approval, dependency
    lock, or transitive licensing decision. Source links are not dereferenced.
    """
    if (type(registry) is not dict or set(registry) != {"schema", "sources"}
            or registry["schema"] != "tradelab.quant.source-registry.v1"
            or type(registry["sources"]) is not list
            or len(registry["sources"]) != len(SOURCES)):
        raise ValueError("incorrect Quant Desk inventory schema or source count")
    seen = set()
    for item in registry["sources"]:
        if type(item) is not dict or set(item) != FIELDS:
            raise ValueError("invalid source record fields")
        ident = item["id"]
        if type(ident) is not str or ident not in SOURCES or ident in seen:
            raise ValueError("unknown or duplicate source")
        seen.add(ident)
        priority, repo = SOURCES[ident]
        if item["priority"] != priority or item["repository"] != f"https://github.com/{repo}":
            raise ValueError(f"{ident}: official repository or priority does not match")
        if type(item["commit_sha"]) is not str or not _SHA.fullmatch(item["commit_sha"]):
            raise ValueError(f"{ident}: invalid source commit pin")
        if not all(_text(item[key]) for key in TEXT_FIELDS):
            raise ValueError(f"{ident}: incomplete audit metadata")
        if not _sequence(item["dependencies"], _text, 1):
            raise ValueError(f"{ident}: invalid dependency inventory")
        if not _sequence(item["upstream_evidence_paths"], _path, 2):
            raise ValueError(f"{ident}: use repository-relative primary evidence paths")
        if not _sequence(item["additional_evidence_urls"], _https):
            raise ValueError(f"{ident}: unsafe additional evidence URL")
        status = item["integration_status"]
        if type(status) is not str or status not in STATUSES:
            raise ValueError(f"{ident}: unknown integration status")
        if ident == "pumpgrok" and status != "License Restricted":
            raise ValueError("pumpgrok: source adoption stays restricted; clean-room work is separate")
        evidence = item["tradelab_evidence"]
        if status not in ACTIVE:
            if evidence is not None:
                raise ValueError(f"{ident}: inactive sources cannot claim runtime evidence")
            continue
        if type(evidence) is not dict:
            raise ValueError(f"{ident}: integration needs TradeLab implementation and tests")
        extra = set(evidence) - {"adapter", "tests", "scope"}
        if (extra not in ({"workflow"}, {"recorded_run"})
                or not {"adapter", "tests", "scope"}.issubset(evidence)):
            raise ValueError(f"{ident}: integration evidence needs a workflow or recorded local run")
        witness = next(iter(extra))
        paths = ("adapter", "tests", witness)
        if not all(_path(evidence[key]) for key in paths):
            raise ValueError(f"{ident}: invalid local evidence path")
        reference = evidence[witness]
        valid_reference = (
            reference.startswith(".github/workflows/") and reference.endswith((".yml", ".yaml"))
            if witness == "workflow" else
            reference.startswith(("quant_lab/", "docs/")) and reference.endswith(".md")
        )
        if (not evidence["adapter"].startswith(("quant_lab/", "flutter_app/lib/"))
                or not evidence["tests"].startswith(("quant_lab/test_", "flutter_app/test/"))
                or not valid_reference or len({evidence[key] for key in paths}) != 3
                or not _text(evidence["scope"])):
            raise ValueError(f"{ident}: evidence cannot be source-only or self-cited")
        for key in paths:
            local = (root / evidence[key]).resolve()
            if not local.is_relative_to(root.resolve()) or not local.is_file():
                raise ValueError(f"{ident}: missing tracked integration evidence")
    return registry


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate registry JSON key")
        result[key] = value
    return result


def load(path=REGISTRY, *, root=ROOT):
    with Path(path).open("rb") as source:
        raw = source.read(128 * 1024 + 1)
    if len(raw) > 128 * 1024:
        raise ValueError("source registry exceeds bounded metadata size")
    return validate(json.loads(raw, object_pairs_hook=_unique_pairs), root=root)


def upstream_permalink(item, path):
    if path not in item["upstream_evidence_paths"] or not _path(path):
        raise ValueError("evidence path was not audited for this source")
    return f'{item["repository"]}/blob/{item["commit_sha"]}/{path}'


def summary(registry):
    return {status: sum(item["integration_status"] == status for item in registry["sources"])
            for status in sorted(STATUSES)}


if __name__ == "__main__":
    print(json.dumps(summary(load()), sort_keys=True))
