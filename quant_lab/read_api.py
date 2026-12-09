"""Owner-only read API for the local Quant Lab job spool."""
from contextlib import contextmanager
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import stat
from typing import Annotated

from fastapi import Depends, FastAPI, HTTPException, Query, Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

TOKEN = re.compile(r"[A-Za-z0-9_-]{32,128}\Z")
HASH = re.compile(r"[a-f0-9]{64}\Z")
RESULT_MAX = 8*1024*1024
PUBLIC_JOB = "job_id, kind, provider, symbol, timeframe, state, generation, created_at, result_sha256"
STATES = ("queued", "running", "completed", "failed", "stopped")


def create_app(root=None, token=None):
    """Use create_app via uvicorn --factory; never place the token in URLs."""
    if root is None:
        root = os.environ.get("QUANT_LAB_READ_ROOT")
    if token is None:
        token = os.environ.get("QUANT_LAB_READ_TOKEN")
    if not root or not isinstance(token,str) or TOKEN.fullmatch(token) is None:
        raise RuntimeError("owner-only spool and strong read token required")
    spool=Path(root)
    st=spool.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_mode&0o077 or st.st_uid!=os.getuid():
        raise RuntimeError("an existing owner-only spool is required")
    db_path=spool/"jobs.sqlite"
    if not stat.S_ISREG(db_path.lstat().st_mode):
        raise RuntimeError("database must be a regular file")
    db_uri=db_path.absolute().as_uri()+"?mode=ro"
    check=HTTPBearer(auto_error=False)
    app=FastAPI(title="TradeLab Quant Lab (read only)",docs_url=None,redoc_url=None,
                openapi_url=None,debug=False)

    @app.middleware("http")
    async def headers(request, call_next):
        response=await call_next(request)
        response.headers["Cache-Control"]="no-store"
        response.headers["X-Content-Type-Options"]="nosniff"
        return response

    def authorize(auth: Annotated[HTTPAuthorizationCredentials | None, Depends(check)]):
        presented=auth.credentials if auth is not None else ""
        if TOKEN.fullmatch(presented) is None or not secrets.compare_digest(presented,token):
            raise HTTPException(401,"Authorization required",headers={"WWW-Authenticate":"Bearer"})

    @contextmanager
    def connection():
        try:
            db=sqlite3.connect(db_uri,uri=True,timeout=2)
            db.row_factory=sqlite3.Row
            db.execute("PRAGMA query_only=ON")
            try:
                yield db
            finally:
                db.close()
        except sqlite3.Error:
            raise HTTPException(503,"Research store unavailable") from None

    def valid_id(key):
        if HASH.fullmatch(key) is None:
            raise HTTPException(404,"Research job not found")

    @app.get("/healthz")
    def health():
        return {"service":"quant-lab","mode":"read-only"}

    @app.get("/v1/dashboard",dependencies=[Depends(authorize)])
    def dashboard():
        counts=dict.fromkeys(STATES,0)
        with connection() as db:
            for row in db.execute("SELECT state, COUNT(*) AS n FROM research_jobs GROUP BY state"):
                counts[row["state"]]=row["n"]
        return {"schema":1,"mode":"read-only-research","jobs":counts,
                "live_trading":False,"paper_broker_exposed":False}

    @app.get("/v1/research/jobs",dependencies=[Depends(authorize)])
    def list_jobs(limit: Annotated[int,Query(ge=1,le=100)]=20,
                  offset: Annotated[int,Query(ge=0,le=10000)]=0):
        with connection() as db:
            rows=db.execute(f"""SELECT {PUBLIC_JOB} FROM research_jobs
                         ORDER BY created_at DESC, job_id DESC LIMIT ? OFFSET ?""",(limit,offset)).fetchall()
        return {"items":[dict(row) for row in rows],"limit":limit,"offset":offset}

    @app.get("/v1/research/jobs/{job_id}",dependencies=[Depends(authorize)])
    def job(job_id: str):
        valid_id(job_id)
        with connection() as db:
            r=db.execute(f"SELECT {PUBLIC_JOB} FROM research_jobs WHERE job_id=?",(job_id,)).fetchone()
            if r is None:
                raise HTTPException(404,"Research job not found")
            audit=db.execute("""SELECT at,generation,event FROM research_job_audit
                   WHERE job_id=? ORDER BY event_id DESC LIMIT 100""",(job_id,)).fetchall()
        return {**dict(r),"audit":[dict(e) for e in audit]}

    @app.get("/v1/research/jobs/{job_id}/report",dependencies=[Depends(authorize)])
    def report(job_id: str):
        valid_id(job_id)
        with connection() as db:
            r=db.execute("SELECT kind,state,result_sha256 FROM research_jobs WHERE job_id=?",(job_id,)).fetchone()
        if r is None:
            raise HTTPException(404,"Research job not found")
        if r["state"]!="completed":
            raise HTTPException(409,"Research report is not available yet")
        digest=r["result_sha256"]
        if r["kind"]!="development" or not isinstance(digest,str) or HASH.fullmatch(digest) is None:
            raise HTTPException(503,"Verified development report unavailable")
        try:
            fd=os.open(spool/digest,os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd,"rb") as f:
                if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                    raise ValueError("regular artifact required")
                data=f.read(RESULT_MAX+1)
            if len(data)>RESULT_MAX or sha256(data).hexdigest()!=digest:
                raise ValueError("invalid artifact digest")
            decoded=json.loads(data)
            if (decoded.get("stage"),decoded.get("queue_job_id"),decoded.get("live_trading"),
                decoded.get("risk_approval")) != ("development",job_id,False,False):
                raise ValueError("unexpected report scope")
        except (OSError,ValueError,AttributeError):
            raise HTTPException(503,"Verified development report unavailable") from None
        return Response(data,media_type="application/json",
                        headers={"X-Report-SHA256":digest})

    return app
