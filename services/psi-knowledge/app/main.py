"""Central Psi knowledge store backed by Firestore.

A small, single-user API used by Psi Code, Psi Chat, Freefall and the phone
control surface. It is token-protected because the Cloud Run URL is public.
"""

from __future__ import annotations

import hmac
import os
from datetime import datetime, timezone
from typing import Any

from fastapi import FastAPI, HTTPException, Query, Request
from pydantic import BaseModel, Field
from google.cloud import firestore

app = FastAPI(title="Psi Knowledge", version="0.1.0")
db = firestore.Client(project=os.environ.get("GOOGLE_CLOUD_PROJECT") or None)
COLLECTION = os.environ.get("PSI_KNOWLEDGE_COLLECTION", "knowledge")
TOKEN = os.environ.get("PSI_KNOWLEDGE_TOKEN", "")


class KnowledgeIn(BaseModel):
    kind: str = "note"
    title: str
    body: str = ""
    tags: list[str] = Field(default_factory=list)
    source: str = "psi"
    confidence: float | None = Field(default=None, ge=0, le=1)
    metadata: dict[str, Any] = Field(default_factory=dict)


class KnowledgePatch(BaseModel):
    kind: str | None = None
    title: str | None = None
    body: str | None = None
    tags: list[str] | None = None
    source: str | None = None
    confidence: float | None = Field(default=None, ge=0, le=1)
    metadata: dict[str, Any] | None = None


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _jsonable(value: Any) -> Any:
    if hasattr(value, "isoformat"):
        return value.isoformat()
    if isinstance(value, dict):
        return {key: _jsonable(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_jsonable(item) for item in value]
    return value


def _check(request: Request) -> None:
    if not TOKEN:
        raise HTTPException(status_code=503, detail="knowledge token is not configured")
    supplied = request.headers.get("authorization", "")
    if not supplied.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="missing bearer token")
    if not hmac.compare_digest(supplied[7:], TOKEN):
        raise HTTPException(status_code=403, detail="invalid bearer token")


def _record(doc) -> dict[str, Any]:
    data = doc.to_dict() or {}
    data["id"] = doc.id
    return _jsonable(data)


def _searchable(record: dict[str, Any], query: str) -> bool:
    query = query.strip().lower()
    if not query:
        return True
    haystack = " ".join(
        str(record.get(key, "")) for key in ("title", "body", "kind", "source")
    )
    haystack += " " + " ".join(str(tag) for tag in record.get("tags", []))
    return query in haystack.lower()


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok", "service": "psi-knowledge"}


@app.post("/v1/knowledge")
def create(payload: KnowledgeIn, request: Request) -> dict[str, Any]:
    _check(request)
    now = _now()
    body = payload.model_dump()
    body["created_at"] = now
    body["updated_at"] = now
    ref = db.collection(COLLECTION).document()
    ref.set(body)
    return {"id": ref.id, **body}


@app.get("/v1/knowledge")
def list_items(
    request: Request,
    q: str = Query(default=""),
    kind: str | None = None,
    tag: str | None = None,
    limit: int = Query(default=50, ge=1, le=200),
) -> dict[str, Any]:
    _check(request)
    docs = db.collection(COLLECTION).order_by("updated_at", direction=firestore.Query.DESCENDING).limit(200).stream()
    items = [_record(doc) for doc in docs]
    if kind:
        items = [item for item in items if item.get("kind") == kind]
    if tag:
        items = [item for item in items if tag in (item.get("tags") or [])]
    if q:
        items = [item for item in items if _searchable(item, q)]
    return {"items": items[:limit], "count": len(items)}


@app.get("/v1/knowledge/{item_id}")
def read(item_id: str, request: Request) -> dict[str, Any]:
    _check(request)
    doc = db.collection(COLLECTION).document(item_id).get()
    if not doc.exists:
        raise HTTPException(status_code=404, detail="knowledge item not found")
    return _record(doc)


@app.patch("/v1/knowledge/{item_id}")
def update(item_id: str, payload: KnowledgePatch, request: Request) -> dict[str, Any]:
    _check(request)
    ref = db.collection(COLLECTION).document(item_id)
    if not ref.get().exists:
        raise HTTPException(status_code=404, detail="knowledge item not found")
    patch = payload.model_dump(exclude_unset=True)
    patch["updated_at"] = _now()
    ref.update(patch)
    return _record(ref.get())


@app.delete("/v1/knowledge/{item_id}")
def delete(item_id: str, request: Request) -> dict[str, Any]:
    _check(request)
    ref = db.collection(COLLECTION).document(item_id)
    if not ref.get().exists:
        raise HTTPException(status_code=404, detail="knowledge item not found")
    ref.delete()
    return {"deleted": True, "id": item_id}
