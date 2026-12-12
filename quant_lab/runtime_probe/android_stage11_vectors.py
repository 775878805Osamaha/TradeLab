"""Generate/check architecture-neutral smoke vectors; only synthetic prices."""
import argparse
import json
from pathlib import Path

from .benchmark import example
from .contract import encode, execute

CHECK_FIELDS = ("output_sha256", "events", "drawings", "cursor")


def fixtures(directory):
    directory.mkdir(parents=True, exist_ok=True)
    vectors = {mode: example(8, mode, "events")
               for mode in ("historical", "replay", "realtime")}
    invalid = example(2, "historical")
    invalid["script"] = '//@version=6\nindicator("invalid")\nplot(not_a_variable)'
    vectors["compile_error"] = invalid
    vectors["recovery"] = example(6, "historical", "events")
    (directory / "cancel_inflight.json").write_bytes(encode(example(6_000, "realtime")))
    expects = []
    for name, req in vectors.items():
        (directory / (name + ".json")).write_bytes(encode(req))
        expected = execute(req)
        if expected["ok"]:
            expects.append({"ok": True, **{f: expected[f] for f in CHECK_FIELDS}})
        elif name == "compile_error":
            assert expected["error"]["phase"] == "compile"
            expects.append({"ok": False, "error_phase": "compile"})
        else:
            raise RuntimeError(f"unexpected invalid vector {name}")
    (directory / "expected.txt").write_text(
        "".join(json.dumps(x, separators=(",", ":")) + "\n" for x in expects),
        encoding="utf8")


def compare(expected_file, actual):
    expected = [json.loads(x) for x in expected_file.read_text(encoding="utf8").splitlines()]
    rows = [json.loads(x) for x in actual.read_text(encoding="utf8").splitlines()]
    if len(rows) != len(expected):
        raise ValueError(f"expected {len(expected)} result frames, got {len(rows)}")
    for i, (exp, act) in enumerate(zip(expected, rows)):
        candidate = ({"ok": True, **{f: act.get(f) for f in CHECK_FIELDS}} if act["ok"]
                     else {"ok": False, "error_phase": act.get("error", {}).get("phase")})
        if candidate != exp:
            raise ValueError(f"unexpected smoke frame {i}")
    return len(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--actual", type=Path)
    a = parser.parse_args()
    if a.actual:
        print(f"{compare(a.directory / 'expected.txt', a.actual)} smoke frames match")
    else:
        fixtures(a.directory)
