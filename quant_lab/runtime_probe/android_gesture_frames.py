"""Read-only Android HWUI gesture evidence; nothing is installed or interacted with."""
from __future__ import annotations

import argparse
from collections.abc import Mapping, Sequence
import csv
from dataclasses import dataclass
import hashlib
import json
import math
from pathlib import Path
import re
import statistics
import subprocess


METHOD = "android-hwui-gfxinfo-v1"
PACKAGE = re.compile(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+")
SERIAL = re.compile(r"[A-Za-z0-9.:-]+")
SHA256 = re.compile(r"[0-9a-f]{64}")
TRACE_LIMIT = 8_000_000
SETTINGS = frozenset({
    "protocol", "gesture", "gesture_plan_sha256", "market_fixture_sha256",
    "workload_sha256", "device_build_fingerprint", "viewport_px", "refresh_millihz",
    "animation_profile", "thermal_profile", "input_method", "orientation", "theme",
    "surface_role",
})
GESTURES = frozenset({"pan_horizontal", "pan_vertical", "pinch_zoom", "double_tap",
                      "long_press", "crosshair_drag", "price_axis_drag", "time_axis_drag",
                      "drawing_drag", "replay_step", "replay_seek", "symbol_switch", "timeframe_switch"})


@dataclass(frozen=True)
class Frame:
    flags: int
    intended: int
    complete: int


@dataclass(frozen=True)
class Profile:
    header: tuple[str, ...]
    frames: tuple[Frame, ...]
    window_name: str | None


def _token(row: list[str]) -> list[str]:
    return [field.strip() for field in (row[:-1] if row and row[-1] == "" else row)]


def parse_profiles(text: str) -> tuple[Profile, ...]:
    """Parse per-window Android profiles by header names, not OS-specific offsets."""
    sections = []
    block: list[str] | None = None
    name = None
    for line in text.splitlines():
        content = line.strip()
        if content == "---PROFILEDATA---":
            if block is None:
                block = []
            else:
                rows = [_token(row) for row in csv.reader(block) if row]
                if not rows:
                    raise ValueError("empty framestats block")
                header, *data = rows
                if len(set(header)) != len(header) or not {"Flags", "IntendedVsync", "FrameCompleted"} <= set(header):
                    raise ValueError("missing or ambiguous framestats header")
                idx = [header.index(key) for key in ("Flags", "IntendedVsync", "FrameCompleted")]
                frames = []
                for row in data:
                    if len(row) != len(header) or not all(re.fullmatch(r"[0-9]{1,19}", row[j]) for j in idx):
                        raise ValueError("malformed framestats row")
                    frame = Frame(*(int(row[j]) for j in idx))
                    if (not 0 < frame.intended < frame.complete < (1 << 63) - 1
                            or frame.flags >= (1 << 32)):
                        raise ValueError("invalid or unreported frame timestamps/flags")
                    frames.append(frame)
                sections.append(Profile(tuple(header), tuple(frames), name))
                name, block = None, None
        elif block is not None:
            if content:
                block.append(content)
        elif content.startswith("Window: "):
            name = content.removeprefix("Window: ")
    if block is not None or not sections:
        raise ValueError("no complete Android framestats profile")
    return tuple(sections)


def checked_settings(raw: Mapping) -> dict:
    """Validate the deliberately explicit operator evidence required for a comparison."""
    if not isinstance(raw, Mapping) or set(raw) != SETTINGS or raw.get("protocol") != METHOD:
        raise ValueError("capture settings must have the exact supported schema")
    for key in ("gesture_plan_sha256", "market_fixture_sha256", "workload_sha256"):
        if not isinstance(raw[key], str) or not SHA256.fullmatch(raw[key]):
            raise ValueError(f"invalid or absent pin: {key}")
    if raw["gesture"] not in GESTURES or raw["orientation"] not in {"portrait", "landscape"}:
        raise ValueError("unknown gesture or orientation")
    if raw["theme"] not in {"light", "dark"}:
        raise ValueError("theme mismatch; select light or dark")
    dims = raw["viewport_px"]
    if not isinstance(dims, list) or len(dims) != 2 or any(type(i) is not int or not 1 <= i <= 16_384 for i in dims):
        raise ValueError("invalid chart viewport dimensions")
    rate = raw["refresh_millihz"]
    if type(rate) is not int or not 10_000 <= rate <= 500_000:
        raise ValueError("select the stable measured device refresh rate in millihertz")
    for key in ("device_build_fingerprint", "animation_profile", "thermal_profile",
                "input_method", "surface_role"):
        if not isinstance(raw[key], str) or not 1 <= len(raw[key].strip()) <= 256:
            raise ValueError(f"missing comparison setting: {key}")
    return dict(raw)


def _selected(raw: bytes, selector: str | None) -> Profile:
    if not 0 < len(raw) <= TRACE_LIMIT:
        raise ValueError("empty or oversized framestats capture")
    profiles = parse_profiles(raw.decode("utf8"))
    selected = profiles if selector is None else tuple(p for p in profiles if p.window_name == selector)
    if len(selected) != 1:
        raise ValueError("select exactly one identical before/after Android window")
    return selected[0]


def gesture_receipt(before: bytes, after: bytes, settings: Mapping, *,
                    package: str, window: str | None = None,
                    minimum_frames: int = 20) -> dict:
    if (not PACKAGE.fullmatch(package) or type(minimum_frames) is not int
            or not 1 <= minimum_frames <= 120):
        raise ValueError("invalid package or sample floor")
    settings = checked_settings(settings)
    previous, current = _selected(before, window), _selected(after, window)
    if previous.header != current.header or previous.window_name != current.window_name:
        raise ValueError("window or framestats columns changed during capture")

    def ordered(frames: Sequence[Frame]) -> dict[int, Frame]:
        if not frames or any(x.intended >= y.intended for x, y in zip(frames, frames[1:])):
            raise ValueError("blank, repeated or unordered frame history")
        return {frame.intended: frame for frame in frames}

    old, observed = ordered(previous.frames), ordered(current.frames)
    anchor = next(reversed(old))
    overlap = tuple(key for key in observed if key <= anchor)
    if (not overlap or overlap[-1] != anchor or overlap != tuple(old)[-len(overlap):]
            or any(observed[key] != old[key] for key in overlap)):
        raise ValueError("frame history reset, changed, or ring wrapped past latest before frame")
    new = [frame for stamp, frame in observed.items() if stamp > anchor]
    good = [frame.complete - frame.intended for frame in new if frame.flags == 0]
    if len(good) < minimum_frames:
        raise ValueError(f"need {minimum_frames} normal new frames; found {len(good)}")
    good.sort()
    rate = settings["refresh_millihz"]
    over = sum(value * rate > 10**12 for value in good)
    return {
        "method": METHOD,
        "scope": "HWUI intended-vsync to FrameCompleted; over-budget proxy, NOT presented FPS or compositor jank",
        "settings": settings, "package": package, "window": current.window_name,
        "profile_header": list(current.header),
        "before_sha256": hashlib.sha256(before).hexdigest(),
        "after_sha256": hashlib.sha256(after).hexdigest(),
        "frame_count": len(good), "flagged_frames_excluded": len(new) - len(good),
        "common_before_after_frames": len(overlap),
        "minimum_frames": minimum_frames,
        "median_pipeline_ms": statistics.median(good) / 10**6,
        "p95_pipeline_ms": good[math.ceil(.95 * len(good)) - 1] / 10**6 if len(good) >= 20 else None,
        "p99_pipeline_ms": good[math.ceil(.99 * len(good)) - 1] / 10**6 if len(good) >= 100 else None,
        "over_one_refresh_budget_frames": over,
        "over_one_refresh_budget_fraction": over / len(good),
    }


def compare_receipts(reference: Mapping, candidate: Mapping) -> dict:
    for key in ("method", "settings", "profile_header", "minimum_frames"):
        if key not in reference or key not in candidate or reference[key] != candidate[key]:
            raise ValueError(f"unlike captures: {key}")
    if reference["method"] != METHOD:
        raise ValueError("unsupported HWUI metric method")
    # A duplicated capture must never masquerade as an independent experiment.
    capture_pins = []
    for row in (reference, candidate):
        for key in ("before_sha256", "after_sha256"):
            pin = row.get(key)
            if not isinstance(pin, str) or not SHA256.fullmatch(pin):
                raise ValueError("missing raw capture fingerprint")
            capture_pins.append(pin)
        count = row.get("frame_count")
        minimum = row.get("minimum_frames")
        if type(count) is not int or type(minimum) is not int or not 1 <= minimum <= count:
            raise ValueError("invalid matched sample floor")
    if len(set(capture_pins)) != len(capture_pins):
        raise ValueError("reuse of a before or after capture")
    def delta(key: str) -> float | None:
        a, b = reference[key], candidate[key]
        if a is None or b is None:
            return None
        if any(type(v) not in (int, float) or not math.isfinite(v) or v < 0 for v in (a, b)):
            raise ValueError(f"invalid measurement {key}")
        return b - a
    return {
        "scope": "candidate minus reference; HWUI only, not a TradingView release pass",
        "settings": checked_settings(reference["settings"]),
        "reference_n": reference["frame_count"], "candidate_n": candidate["frame_count"],
        "median_pipeline_delta_ms": delta("median_pipeline_ms"),
        "p95_pipeline_delta_ms": delta("p95_pipeline_ms"),
        "p99_pipeline_delta_ms": delta("p99_pipeline_ms"),
        "over_one_budget_delta": delta("over_one_refresh_budget_fraction"),
    }


def snapshot(adb: Path, serial: str, package: str, fingerprint: str) -> bytes:
    """Read the explicitly authorized active package only; no install, launch or input."""
    if not SERIAL.fullmatch(serial) or not PACKAGE.fullmatch(package):
        raise ValueError("explicit authorized ADB serial and exact package required")
    def command(*args: str) -> bytes:
        return subprocess.run([str(adb), "-s", serial, *args], capture_output=True,
                              timeout=25, check=True).stdout
    if command("get-state").strip() != b"device":
        raise ValueError("specified Android device is not online or authorized")
    if command("shell", "getprop", "ro.build.fingerprint").strip().decode("utf8") != fingerprint:
        raise ValueError("physical device build differs from gesture protocol")
    raw = command("shell", "dumpsys", "-t", "12", "gfxinfo", package, "framestats")
    if not 0 < len(raw) <= TRACE_LIMIT:
        raise ValueError("empty or oversized framestats dump")
    parse_profiles(raw.decode("utf8"))
    return raw


def _read_local(path: Path, limit: int) -> bytes:
    with path.open("rb") as reader:
        value = reader.read(limit + 1)
    if not value or len(value) > limit:
        raise ValueError("empty or oversized release evidence input")
    return value


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    shot = commands.add_parser("snapshot")
    shot.add_argument("--adb", required=True, type=Path)
    shot.add_argument("--serial", required=True)
    shot.add_argument("--package", required=True)
    shot.add_argument("--settings", type=Path, required=True)
    shot.add_argument("--out", type=Path, required=True)
    report = commands.add_parser("analyze")
    for name in ("before", "after", "settings"):
        report.add_argument(f"--{name}", type=Path, required=True)
    report.add_argument("--package", required=True)
    report.add_argument("--window")
    report.add_argument("--minimum-frames", type=int, default=20)
    diff = commands.add_parser("compare")
    diff.add_argument("reference", type=Path)
    diff.add_argument("candidate", type=Path)
    args = parser.parse_args()
    if args.action == "snapshot":
        if args.out.exists() or args.out.is_symlink():
            raise ValueError("capture path must be new")
        settings = checked_settings(json.loads(_read_local(args.settings, 16_384)))
        raw = snapshot(args.adb, args.serial, args.package, settings["device_build_fingerprint"])
        with args.out.open("xb") as target:
            target.write(raw)
        return
    if args.action == "analyze":
        result = gesture_receipt(_read_local(args.before, TRACE_LIMIT), _read_local(args.after, TRACE_LIMIT),
                                 json.loads(_read_local(args.settings, 16_384)), package=args.package,
                                 window=args.window, minimum_frames=args.minimum_frames)
    else:
        result = compare_receipts(json.loads(_read_local(args.reference, 32_768)),
                                  json.loads(_read_local(args.candidate, 32_768)))
    print(json.dumps(result, sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
