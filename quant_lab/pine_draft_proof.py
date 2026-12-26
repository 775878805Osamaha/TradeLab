"""Bounded local observation of TradeLab's real Pine frontend, not validation."""
import re

from pine_frontend import PineError, compile_pine, lex

_MAX_TOKENS = 4096
_MAX_MESSAGE = 240
_LOCATION = re.compile(r"^(\d{1,6}):(\d{1,6}): (.*)", re.DOTALL)


def _diagnostic(code, error):
    raw = str(error)
    match = _LOCATION.fullmatch(raw)
    line, column, message = (int(match[1]), int(match[2]), match[3]) if match else (None, None, raw)
    # Diagnostics can include caller-controlled identifiers and are owner-local.
    safe = "".join(char if char.isprintable() else " " for char in message)
    return {"code": code, "line": line, "column": column,
            "message": safe[:_MAX_MESSAGE], "truncated": len(safe) > _MAX_MESSAGE}


def compile_source(source, revision, source_sha256, pine_version):
    proof = {"schema": 1, "verifier": "tradelab.pine_frontend.compile_only.v1",
             "revision_sha256": revision, "source_sha256": source_sha256,
             "pine_version": pine_version, "script_kind": None,
             "state": "DRAFT", "executed": False,
             "diagnostics": [], "outcome": "accepted"}
    try:
        count = 0
        for _, tokens in lex(source):
            count += len(tokens)
            if count > _MAX_TOKENS:
                proof["outcome"] = "not_checked"
                proof["diagnostics"].append(_diagnostic("verifier_budget", "compile proof token budget exceeded"))
                return proof
        program = compile_pine(source)
    except PineError as error:
        proof["outcome"] = "rejected"
        proof["diagnostics"].append(_diagnostic("compiler_reject", error))
    except RecursionError:
        proof["outcome"] = "not_checked"
        proof["diagnostics"].append(_diagnostic("verifier_budget", "compiler nesting exhausted"))
    else:
        if program.version != pine_version:
            raise ValueError("Pine version does not match the pinned revision")
        declaration = program.statements[0].expr.value
        if declaration not in {"strategy", "indicator"}:
            raise ValueError("unsupported compiled declaration")
        proof["script_kind"] = declaration
    return proof
