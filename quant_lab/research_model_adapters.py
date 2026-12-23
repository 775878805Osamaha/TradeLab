"""Opt-in, hypothesis-only HTTP transports. No tools, orders or arbitrary endpoints."""

from collections.abc import Mapping
from contextlib import contextmanager
from dataclasses import dataclass
import http.client
import json
import os
import re
import sqlite3
from time import monotonic

from research_model_router import (
    MAX_RESPONSE_BYTES, Provider, ResearchRequest, TokenBudget, TransientProviderError,
)

_MAX_ENVELOPE = 65_536
_MODEL = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}")
_BUDGET_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}")
_LOCAL_PORT = 11434


@dataclass(frozen=True)
class Endpoint:
    host: str
    path: str
    secret_name: str
    wire: str


_ENDPOINTS = {
    "openai": Endpoint("api.openai.com", "/v1/chat/completions", "OPENAI_API_KEY", "openai"),
    "grok": Endpoint("api.x.ai", "/v1/chat/completions", "XAI_API_KEY", "openai"),
    "claude": Endpoint("api.anthropic.com", "/v1/messages", "ANTHROPIC_API_KEY", "claude"),
    "gemini": Endpoint("generativelanguage.googleapis.com", "/v1beta/openai/chat/completions",
                       "GEMINI_API_KEY", "compat"),
    "deepseek": Endpoint("api.deepseek.com", "/chat/completions", "DEEPSEEK_API_KEY", "compat"),
    "qwen": Endpoint("dashscope-intl.aliyuncs.com", "/compatible-mode/v1/chat/completions",
                     "DASHSCOPE_API_KEY", "compat"),
    "ollama": Endpoint("127.0.0.1", "/api/chat", "", "ollama"),
}


def _config(kind, model, authorized_remote, env):
    if (type(kind) is not str or kind not in _ENDPOINTS or type(model) is not str
            or not _MODEL.fullmatch(model) or type(authorized_remote) is not bool
            or (env is not None and not isinstance(env, Mapping))):
        raise ValueError("invalid research model configuration")
    return _ENDPOINTS[kind], os.environ if env is None else env


def _key(environment, endpoint):
    value = environment.get(endpoint.secret_name)
    if (type(value) is not str or not 1 <= len(value) <= 4096 or not value.isascii()
            or any(not 33 <= ord(char) <= 126 for char in value)):
        return None
    return value


def configured_provider_status(kind, model, *, authorized_remote=False, env=None):
    """Configuration only. A configured adapter is not a verified connection."""
    endpoint, environment = _config(kind, model, authorized_remote, env)
    if endpoint.wire == "ollama":
        return "local_unverified"
    if not authorized_remote:
        return "remote_disabled"
    return "configured_unverified" if _key(environment, endpoint) else "missing_credential"


def _unique_object(pairs):
    out = {}
    for key, value in pairs:
        if key in out:
            raise ValueError("duplicate vendor field")
        out[key] = value
    return out


def _read_json(response, connection, deadline):
    content_type = response.getheader("Content-Type", "").partition(";")[0].strip().lower()
    if content_type != "application/json":
        return None
    size = response.getheader("Content-Length")
    if size is not None and (not size.isdecimal() or len(size) > 10 or int(size) > _MAX_ENVELOPE):
        return None
    out = bytearray()
    while True:
        left = deadline - monotonic()
        if left <= 0:
            raise TimeoutError
        if connection.sock is not None:
            connection.sock.settimeout(left)
        piece = response.read1(min(4096, _MAX_ENVELOPE + 1 - len(out)))
        if not piece:
            break
        out.extend(piece)
        if len(out) > _MAX_ENVELOPE:
            return None
    try:
        return json.loads(out.decode("utf-8"), object_pairs_hook=_unique_object)
    except (ValueError, RecursionError):
        return None


def _send(endpoint, headers, payload, timeout):
    deadline = monotonic() + timeout
    local = endpoint.wire == "ollama"
    conn = (http.client.HTTPConnection(endpoint.host, _LOCAL_PORT, timeout=timeout)
            if local else http.client.HTTPSConnection(endpoint.host, timeout=timeout))
    try:
        conn.request("POST", endpoint.path, body=json.dumps(payload).encode("ascii"), headers=headers)
        left = deadline - monotonic()
        if left <= 0:
            raise TimeoutError
        conn.sock.settimeout(left)
        response = conn.getresponse()
        if not 200 <= response.status < 300:
            raise TransientProviderError
        return _read_json(response, conn, deadline)
    except TimeoutError:
        raise TimeoutError from None
    except (OSError, http.client.HTTPException):
        raise TransientProviderError from None
    finally:
        conn.close()


def _extract(wire, result):
    try:
        if wire == "ollama":
            message = result["message"]
            if message.get("tool_calls") or result.get("done") is not True:
                return b""
            content = message["content"]
        elif wire == "claude":
            blocks = result["content"]
            if (result.get("stop_reason") != "end_turn" or len(blocks) != 1
                    or blocks[0]["type"] != "text"):
                return b""
            content = blocks[0]["text"]
        else:
            choices = result["choices"]
            if len(choices) != 1 or choices[0].get("finish_reason") != "stop":
                return b""
            message = choices[0]["message"]
            if message.get("tool_calls") or message.get("function_call") or message.get("refusal"):
                return b""
            content = message["content"]
        if type(content) is not str or len(content) > MAX_RESPONSE_BYTES:
            return b""
        raw = content.encode("utf-8")
        return raw if len(raw) <= MAX_RESPONSE_BYTES else b""
    except (KeyError, TypeError, IndexError, AttributeError, UnicodeError):
        return b""


def build_model_provider(kind, model, *, reservation_tokens, max_output_tokens,
                         authorized_remote=False, env=None):
    """Build a local adapter, or an explicitly enabled remote research adapter.

    Remote authorization must come from app configuration, never model output.
    The caller is responsible for requiring consent to any vendor cost.
    """
    endpoint, environment = _config(kind, model, authorized_remote, env)
    if (type(reservation_tokens) is not int or type(max_output_tokens) is not int
            or not 1 <= max_output_tokens <= reservation_tokens <= 100_000):
        raise ValueError("invalid model token limits")
    if endpoint.secret_name and not authorized_remote:
        raise ValueError("remote research provider not authorized")

    def request(research, max_tokens, timeout):
        if (type(research) is not ResearchRequest or type(max_tokens) is not int
                or not 1 <= max_tokens <= max_output_tokens
                or type(timeout) not in (float, int) or not 0 < timeout <= 60):
            raise ValueError("invalid bounded provider request")
        # Never forward user strings, raw candles, prompts, credentials, or order state.
        prompt = (
            "Suggest an unvalidated research hypothesis. Return only a single JSON object "
            'with keys "family", "feature", and "window". Family must be trend, '
            "mean_reversion, breakout, or momentum. Feature must be one of: "
            + ", ".join(research.available_features)
            + f". Window must be an integer from 2 through {min(research.observation_count, 500)}."
        )
        headers = {"Content-Type": "application/json", "Accept": "application/json"}
        payload = {"model": model, "messages": [{"role": "user", "content": prompt}]}
        if endpoint.secret_name:
            credential = _key(environment, endpoint)
            if credential is None:
                raise TransientProviderError
            if endpoint.wire == "claude":
                headers["x-api-key"] = credential
                headers["anthropic-version"] = "2023-06-01"
            else:
                headers["Authorization"] = "Bearer " + credential
        if endpoint.wire == "ollama":
            payload.update(stream=False, format="json", options={"num_predict": max_tokens})
        else:
            payload["max_completion_tokens" if endpoint.wire == "openai"
                    else "max_tokens"] = max_tokens
        return _extract(endpoint.wire, _send(endpoint, headers, payload, timeout))

    return Provider(kind, reservation_tokens, max_output_tokens, request)


class PersistentTokenBudget(TokenBudget):
    """SQLite reservations survive restarts; storage errors never authorize a call."""

    def __init__(self, path, budget_id, capacity):
        if (type(budget_id) is not str or not _BUDGET_ID.fullmatch(budget_id)
                or type(capacity) is not int or not 0 <= capacity <= 1_000_000_000
                or not isinstance(path, (os.PathLike, str)) or str(path) in ("", ":memory:")):
            raise ValueError("invalid durable budget configuration")
        self._path = path
        self._budget_id = budget_id
        with self._connect() as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS research_model_budgets ("
                         "id TEXT PRIMARY KEY, capacity INTEGER NOT NULL, "
                         "remaining INTEGER NOT NULL CHECK(remaining >= 0 AND remaining <= capacity))")
            conn.execute("INSERT OR IGNORE INTO research_model_budgets VALUES (?, ?, ?)",
                         (budget_id, capacity, capacity))
            current = conn.execute("SELECT capacity FROM research_model_budgets WHERE id = ?",
                                   (budget_id,)).fetchone()
            if current != (capacity,):
                raise ValueError("budget capacity is immutable")

    @contextmanager
    def _connect(self, *, timeout=0.05):
        # Close each native SQLite handle even when a transaction raises.
        conn = sqlite3.connect(self._path, timeout=timeout)
        try:
            with conn:
                yield conn
        finally:
            conn.close()

    @property
    def remaining(self):
        with self._connect() as conn:
            found = conn.execute("SELECT remaining FROM research_model_budgets WHERE id = ?",
                                 (self._budget_id,)).fetchone()
            return found[0] if found is not None else 0

    def reserve(self, tokens):
        if type(tokens) is not int or not 1 <= tokens <= 100_000:
            raise ValueError("invalid durable token reservation")
        try:
            # Allow a competing durable writer to finish. SQLite waits on
            # locks within this statement. Never replay an uncertain commit.
            with self._connect(timeout=1.0) as conn:
                updated = conn.execute(
                    "UPDATE research_model_budgets SET remaining = remaining - ? "
                    "WHERE id = ? AND remaining >= ?", (tokens, self._budget_id, tokens))
                return updated.rowcount == 1
        except sqlite3.Error:
            return False


def main(argv=None):
    """Operator-only entry point; configuration inspection never sends requests."""
    import argparse
    from dataclasses import asdict

    from research_model_router import route_hypothesis

    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    status = actions.add_parser("status", help="show configuration without touching the network")
    status.add_argument("provider", choices=sorted(_ENDPOINTS))
    status.add_argument("model")
    status.add_argument("--enable-remote", action="store_true")
    route = actions.add_parser("route", help="run bounded research, no execution authority")
    route.add_argument("--provider", nargs=2, action="append", required=True,
                       metavar=("PROVIDER", "MODEL"))
    route.add_argument("--authorize-remote-inference", action="store_true",
                       help="permit external inference which could incur vendor charges")
    route.add_argument("--observations", type=int, required=True)
    route.add_argument("--feature", action="append", required=True)
    route.add_argument("--budget-db", required=True)
    route.add_argument("--budget-id", required=True)
    route.add_argument("--token-budget", type=int, required=True)
    route.add_argument("--reservation-tokens", type=int, required=True)
    route.add_argument("--max-output-tokens", type=int, required=True)
    route.add_argument("--timeout", type=float, default=10)
    args = parser.parse_args(argv)
    try:
        if args.action == "status":
            state = configured_provider_status(args.provider, args.model,
                                               authorized_remote=args.enable_remote)
            print(json.dumps({"provider": args.provider, "configuration": state,
                              "connection_tested": False}, sort_keys=True))
            return 0
        request = ResearchRequest(args.observations, tuple(args.feature))
        providers = tuple(build_model_provider(kind, model,
                                               reservation_tokens=args.reservation_tokens,
                                               max_output_tokens=args.max_output_tokens,
                                               authorized_remote=args.authorize_remote_inference)
                          for kind, model in args.provider)
        budget = PersistentTokenBudget(args.budget_db, args.budget_id, args.token_budget)
        result = route_hypothesis(request, providers, budget, timeout_seconds=args.timeout)
        print(json.dumps({"mode": "research_hypothesis_only", **asdict(result)}, sort_keys=True))
        return 0 if result.hypothesis is not None else 2
    except ValueError as exc:
        parser.error(str(exc))
    except sqlite3.Error:
        parser.error("durable model budget unavailable")


if __name__ == "__main__":
    raise SystemExit(main())
