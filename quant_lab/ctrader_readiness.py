"""Check TradeLab's public cTrader gateway without reading or sending secrets."""
import json
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener


ORIGIN = "https://tradelab-vercel-gateway.vercel.app"
PATHS = frozenset({"/healthz", "/v1/session"})
MAX_BODY = 8192


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def public_get(path):
    if path not in PATHS:
        raise ValueError("not a public readiness route")
    req = Request(ORIGIN + path, headers={"Accept": "application/json"}, method="GET")
    try:
        try:
            response = build_opener(NoRedirect()).open(req, timeout=12)
        except HTTPError as exc:
            response = exc
        with response:
            status = response.getcode()
            if 300 <= status < 400:
                return status, {}
            raw = response.read(MAX_BODY + 1)
            if len(raw) > MAX_BODY:
                return status, {}
            data = json.loads(raw)
            return status, data if isinstance(data, dict) else {}
    except (URLError, OSError, ValueError):
        return None, {}


def diagnose(get=public_get):
    health_code, health = get("/healthz")
    session_code, session = get("/v1/session")
    ready = (health_code == 200 and health.get("status") == "ok"
             and all(health.get(key) is True for key in
                     ("configured", "authEnabled", "flutterOAuthSupported")))
    boundary = session_code == 401 and session.get("error") == "session_expired"
    # No broker account identifiers, response bodies, or session headers.
    return {
        "gateway_ready": ready,
        "health_status": health_code,
        "anonymous_access_rejected": boundary,
        "anonymous_session_status": session_code,
        "broker_read_only_session_verified": False,
    }


def main():
    result = diagnose()
    print(json.dumps(result, sort_keys=True))
    return 0 if result["gateway_ready"] and result["anonymous_access_rejected"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
