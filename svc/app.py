"""FastAPI wrapper around answer-check-mcp claim checking with Prometheus metrics and leak toggle."""

from __future__ import annotations

import os

from answer_check_mcp.server import Source, check
from fastapi import FastAPI, HTTPException
from fastapi.responses import Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, generate_latest
from pydantic import BaseModel

app = FastAPI(title="answer-check-drill")

REQUESTS = Counter("answer_check_requests_total", "Total HTTP requests", ["endpoint", "status"])
LEAK_MB = Gauge("answer_check_leak_mb", "Explicitly allocated leak buffer in MB")
_LEAK_STORE: list[bytearray] = []

_SAMPLE_SOURCE = Source(
    title="Employment Rights Act 1996",
    citation="s124",
    text="Under section 124 of the Employment Rights Act 1996, the compensatory award limit applies.",
)
_SAMPLE_ANSWER = "Section 124 of the Employment Rights Act 1996 sets the compensatory award limit."


class CheckBody(BaseModel):
    answer: str
    sources: list[Source]
    question: str | None = None


@app.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok"}


@app.get("/check")
def check_sample():
    report = check(_SAMPLE_ANSWER, [_SAMPLE_SOURCE])
    REQUESTS.labels(endpoint="check", status="200").inc()
    return report


@app.post("/check")
def check_post(body: CheckBody):
    report = check(body.answer, body.sources, body.question)
    REQUESTS.labels(endpoint="check", status="200").inc()
    return report


@app.post("/admin/leak")
def admin_leak():
    if os.getenv("LEAK", "0") != "1":
        REQUESTS.labels(endpoint="admin_leak", status="403").inc()
        raise HTTPException(status_code=403, detail="LEAK not enabled")
    buf = bytearray(64 * 1024 * 1024)
    buf[::4096] = b"\x01" * (len(buf) // 4096)
    _LEAK_STORE.append(buf)
    mb = 64 * len(_LEAK_STORE)
    LEAK_MB.set(mb)
    REQUESTS.labels(endpoint="admin_leak", status="200").inc()
    return {"allocated_mb": mb}


@app.get("/metrics")
def metrics() -> Response:
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)
