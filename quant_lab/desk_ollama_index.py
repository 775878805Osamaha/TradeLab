def probe_local_ollama():
    """GET only, on the explicitly enabled desktop worker's loopback."""
    import http.client
    import json
    import socket
    import threading
    import time

    from research_model_adapters import _MODEL

    start = time.monotonic()
    expired = threading.Event()
    models = []
    status = "unavailable"
    connection = http.client.HTTPConnection("127.0.0.1", 11434, timeout=2.5)
    try:
        connection.connect()
        peer = connection.sock

        def stop():
            expired.set()
            try:
                peer.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

        remaining = 2.5 - (time.monotonic() - start)
        if remaining <= 0:
            raise TimeoutError
        watchdog = threading.Timer(remaining, stop)
        watchdog.daemon = True
        watchdog.start()
        try:
            connection.request("GET", "/api/tags", headers={
                "Accept": "application/json",
                "Accept-Encoding": "identity",
                "Connection": "close",
            })
            with connection.getresponse() as response:
                if response.status != 200:
                    status = "rejected"
                else:
                    if (
                        response.getheader("Content-Encoding", "identity").lower() != "identity"
                        or response.getheader("Content-Type", "").split(";", 1)[0].strip().lower()
                        != "application/json"
                        or (response.length is not None and response.length > 65536)
                    ):
                        raise ValueError
                    body = response.read(65537)
                    if len(body) > 65536:
                        raise ValueError
                    rows = json.loads(body.decode("utf-8"))["models"]
                    if type(rows) is not list or len(rows) > 128:
                        raise ValueError
                    names = set()
                    for row in rows:
                        name = row["name"]
                        if type(name) is not str or _MODEL.fullmatch(name) is None:
                            raise ValueError
                        names.add(name)
                    models = sorted(names)
                    status = "available" if models else "noModels"
        finally:
            watchdog.cancel()
    except TimeoutError:
        status = "timeout"
    except (ValueError, KeyError, TypeError, RecursionError):
        status = "invalid"
    except (OSError, http.client.HTTPException):
        status = "unavailable"
    finally:
        connection.close()
    elapsed = time.monotonic() - start
    if expired.is_set() or elapsed >= 2.5:
        status, models = "timeout", []
    return {"schema": "tradelab.quant.ollama-index.v1", "status": status,
            "models": models, "elapsed_ms": min(3000, int(elapsed * 1000)),
            "inference_allowed": False}
