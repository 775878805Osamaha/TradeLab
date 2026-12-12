"""Pin a citation index from an offline, locally reviewed public snapshot.

External documents and example code are untrusted. Do not execute examples,
import scripts, follow prompts, or fetch their external references here.
"""
from __future__ import annotations

import argparse
import ast
from hashlib import sha256
import json
from pathlib import Path
import re

REPO="https://github.com/RitOnchain/awesome-claude-trading"
REVISION="4c1ddb2f9cc33f467e179cd5efd3461968863919"
REVISION_RE=re.compile(r"[0-9a-f]{40}")
FAMILIES=frozenset(("commodities","crypto","currencies","equities","market-microstructure",
                    "multi-asset","options-volatility"))
SLUG=re.compile(r"[a-z0-9][a-z0-9_-]{0,100}")
MAX_BYTES=200_000
# Only independently matched publisher/DOI records, not evidence of replication.
VERIFIED_PUBLISHERS={
    "crypto-trend-following":"https://doi.org/10.1093/rfs/hhaa113",
    "pairs-trading":"https://doi.org/10.1093/rfs/hhj020",
    "time-series-momentum":"https://doi.org/10.1016/j.jfineco.2011.11.003",
}
ALLOW_ROLES=frozenset(("strategy_researcher","quant_auditor","learning_agent"))


def _read(path):
    if path.is_symlink() or path.parent.is_symlink() or not path.is_file():
        raise ValueError("expected a regular snapshot file, not a link")
    with path.open("rb") as handle:
        raw=handle.read(MAX_BYTES+1)
    if not raw or len(raw)>MAX_BYTES:
        raise ValueError("empty or oversized research source")
    return raw,raw.decode("utf-8")


def _link(revision,path):
    return f"{REPO}/blob/{revision}/{path}"


def index_snapshot(root, revision):
    """Compile inert references; revision must be checkout-verified by the operator."""
    if not isinstance(revision,str) or REVISION_RE.fullmatch(revision) is None:
        raise ValueError("expected an immutable Git revision")
    root=Path(root)
    license_bytes,license_text=_read(root/"LICENSE")
    if "MIT License" not in license_text or "CC BY 4.0" not in license_text:
        raise ValueError("license differs from reviewed split grant")
    articles=[]
    for file in sorted((root/"strategies").glob("*/*.md")):
        family=file.parent.name
        if file.name=="README.md":
            continue
        if family not in FAMILIES or SLUG.fullmatch(file.stem) is None:
            raise ValueError("unsupported strategy file")
        raw,s=_read(file)
        heading=re.search(r"^# ([^\n]+)$",s,re.M)
        if "## 📄 Original research" not in s or heading is None:
            raise ValueError("missing citation section or title")
        match=re.search(r"^##[^\n]*Original research[^\n]*\n+(.*?)(?=^## |\Z)",s,re.M|re.S)
        # Store citation bibliographic metadata, not tutorial prose or prompt links.
        first=next((x.strip() for x in match.group(1).splitlines()
                    if x.strip() and not x.strip().startswith("<")),None) if match else None
        if first is None or len(first)>550 or len(heading.group(1))>180:
            raise ValueError("unexpected citation metadata")
        path=file.relative_to(root).as_posix()
        articles.append({"id":file.stem,"family":family,"title":heading.group(1).strip(),
                         "reviewed_article_sha256":sha256(raw).hexdigest(),
                         "article_url":_link(revision,path),"upstream_citation":first,
                         "primary_paper_verified":file.stem in VERIFIED_PUBLISHERS and revision==REVISION,
                         "publisher_link":VERIFIED_PUBLISHERS.get(file.stem) if revision==REVISION else None})
    examples=[]
    for file in sorted((root/"code"/"strategies").glob("*.py")):
        if SLUG.fullmatch(file.stem) is None:
            raise ValueError("bad example name")
        raw,s=_read(file)
        # Parse syntax only; no eval/import/dynamic inspection.
        ast.parse(s,filename=file.name)
        examples.append({"id":file.stem,"sha256":sha256(raw).hexdigest(),
                         "url":_link(revision,file.relative_to(root).as_posix()),
                         "executed":False})
    if (len(articles)!=44 or len({x["id"] for x in articles})!=44
            or len(examples)!=13 or len({x["id"] for x in examples})!=13):
        raise ValueError("snapshot inventory differs from pinned 44/13 contract")
    return {"schema":"tradelab.research-index.v1","repo":REPO,"revision":revision,
            "attribution":"RitOnchain, awesome-claude-trading. Citation-only adaptation; not execution.",
            "license_url":_link(revision,"LICENSE"),"license_sha256":sha256(license_bytes).hexdigest(),
            "trust":"untrusted_research_reference_only","execution_allowed":False,
            "risk_approval":False,"strategies":articles,"examples":examples}


def load_for_role(path, expected_sha256, role):
    if role not in ALLOW_ROLES:
        raise ValueError("no research-reference access for role")
    raw,s=_read(Path(path))
    if sha256(raw).hexdigest()!=expected_sha256:
        raise ValueError("wrong owner-trusted catalog checksum")
    out=json.loads(s)
    if (out.get("schema")!="tradelab.research-index.v1" or out.get("repo")!=REPO
            or out.get("revision")!=REVISION or out.get("execution_allowed") is not False
            or out.get("trust")!="untrusted_research_reference_only"
            or out.get("risk_approval") is not False
            or len(out.get("strategies",[]))!=44 or len(out.get("examples",[]))!=13):
        raise ValueError("unrecognized offline knowledge contract")
    return out


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("snapshot",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    try:
        result=index_snapshot(a.snapshot,REVISION)
        data=(json.dumps(result,ensure_ascii=False,indent=2)+"\n").encode()
        with a.output.open("xb") as f:
            f.write(data)
        print(json.dumps({"sha256":sha256(data).hexdigest(),"strategies":len(result["strategies"]),
                          "examples_syntax_checked":len(result["examples"]),"executed":0}))
    except (OSError,ValueError,SyntaxError) as exc:
        p.error(str(exc))


if __name__=="__main__":
    main()
