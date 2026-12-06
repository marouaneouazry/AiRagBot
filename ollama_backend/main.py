import json
import logging
from contextlib import aclosing, asynccontextmanager
from typing import Annotated
from uuid import UUID

import httpx
import uvicorn
from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, Response, StreamingResponse

from ollama_backend import config
from ollama_backend.schemas import AnalysisRequest, ChatRequest, ChatResponse, DocumentInfo, ModelInfo
from ollama_backend.services.auth_service import Store, authenticated
from ollama_backend.services.chat_service import Chat
from ollama_backend.services.document_service import Documents
from ollama_backend.services.errors import ServiceError
from ollama_backend.services.llm_service import Models
from ollama_backend.services.rag_service import Rag

LOG = logging.getLogger(__name__)
Session = Annotated[Store, Depends(authenticated)]


@asynccontextmanager
async def lifespan(app):
    async with httpx.AsyncClient(timeout=httpx.Timeout(90, connect=5)) as http:
        rag = Rag()
        models = Models(http)
        docs = Documents(models, rag)
        app.state.http = http
        app.state.rag = rag
        app.state.models = models
        app.state.chat = Chat(models, rag)
        app.state.docs = docs
        try:
            yield
        finally:
            await docs.close()


class UploadLimit:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope["path"] != "/documents/upload":
            return await self.app(scope, receive, send)
        limit = config.MAX_FILE_SIZE + 64 * 1024
        detail = "Files must be 20 MB or smaller."
        length = dict(scope["headers"]).get(b"content-length", b"0")
        if not length.isdigit() or int(length) > limit:
            return await JSONResponse({"detail": detail}, status_code=413)(scope, receive, send)
        total = 0

        async def bounded_receive():
            nonlocal total
            message = await receive()
            total += len(message.get("body", b""))
            if total > limit:
                raise HTTPException(413, detail)
            return message

        await self.app(scope, bounded_receive, send)


app = FastAPI(title="EMSI Assistant API", version="1.0", lifespan=lifespan)
app.add_middleware(UploadLimit)
app.add_middleware(
    CORSMiddleware, allow_origins=[origin.strip() for origin in config.WEB_ORIGINS],
    allow_methods=["GET", "POST", "DELETE"], allow_headers=["Authorization", "Content-Type"],
)


@app.exception_handler(ServiceError)
async def service_error(_request, error):
    headers = {"WWW-Authenticate": "Bearer"} if error.status == 401 else None
    return JSONResponse(status_code=error.status, content={"detail": error.message}, headers=headers)


@app.get("/", include_in_schema=False)
async def root():
    return {"service": "EMSI Assistant", "swagger": "/docs"}


@app.get("/health", tags=["Providers"])
async def health(request: Request):
    """Check dependencies without running a generation or embedding request."""
    _, components = await request.app.state.models.snapshot()
    return {"fastapi": {"available": True}, **components, "chromadb": await request.app.state.rag.health(),
            "supabase": {"configured": bool(config.SUPABASE_URL and config.SUPABASE_PUBLISHABLE_KEY)}}


@app.get("/models", response_model=list[ModelInfo], tags=["Providers"])
async def models(request: Request):
    """Return the configured model catalog and current availability."""
    models_, _ = await request.app.state.models.snapshot()
    return models_


@app.post("/chat", response_model=ChatResponse, tags=["Chat"])
async def chat(payload: ChatRequest, request: Request, store: Session):
    """Generate one JSON answer. Omit conversation_id for an authenticated Swagger demo."""
    async with aclosing(request.app.state.chat.run(store, payload)) as events:
        async for event in events:
            if event["type"] == "done":
                return event
    raise ServiceError(502, "No answer was generated.")


@app.post(
    "/chat/stream", tags=["Chat"], response_class=StreamingResponse,
    responses={200: {"content": {"application/x-ndjson": {"schema": {"type": "string"}}},
                    "description": "NDJSON events: start, model, delta, replace, sources, error, done."}},
)
async def stream(payload: ChatRequest, request: Request, store: Session):
    """Deliver model fragments as soon as they arrive. Disconnect to stop generation."""
    def line(event):
        return json.dumps(event, ensure_ascii=False, separators=(",", ":")) + "\n"

    async def events():
        try:
            async with aclosing(request.app.state.chat.run(store, payload)) as upstream:
                async for event in upstream:
                    # Avoid repeating the entire answer at the end of a streaming response.
                    event.pop("answer", None)
                    yield line(event)
        except ServiceError as exc:
            yield line({"type": "error", "status_code": exc.status, "message": exc.message})
            yield line({"type": "done", "status": "failed"})
        except Exception as exc:
            LOG.warning("Streaming failed (%s)", type(exc).__name__)
            yield line({"type": "error", "status_code": 500, "message": "Generation could not finish. Try again."})
            yield line({"type": "done", "status": "failed"})

    return StreamingResponse(events(), media_type="application/x-ndjson",
                             headers={"Cache-Control": "no-store, no-transform", "X-Accel-Buffering": "no"})


@app.post("/documents/upload", status_code=202, response_model=DocumentInfo, tags=["Documents"])
async def upload(
    request: Request, store: Session,
    conversation_id: Annotated[UUID, Form()],
    file: Annotated[UploadFile, File()],
    cloud_consent: Annotated[bool, Form()] = False,
):
    """Upload and validate a private PDF or TXT. Each PDF upload can opt into Gemini visual analysis."""
    try:
        docs = request.app.state.docs
        async with docs.mutation_lock(conversation_id):
            return await docs.upload(store, conversation_id, file, cloud_consent)
    finally:
        await file.close()


@app.get("/documents/{document_id}/status", response_model=DocumentInfo, tags=["Documents"])
async def document_status(document_id: UUID, request: Request, store: Session):
    """Read the actual indexing phase and any partial-analysis warnings."""
    return await request.app.state.docs.status(store, await store.document(document_id))


@app.get("/conversations/{conversation_id}/documents", response_model=list[DocumentInfo], tags=["Documents"])
async def conversation_documents(conversation_id: UUID, request: Request, store: Session):
    """List documents belonging to a conversation owned by the authenticated user."""
    await store.conversation(conversation_id)
    rows = await store.request("GET", "documents", filters={
        "conversation_id": f"eq.{conversation_id}", "user_id": f"eq.{store.user_id}", "order": "created_at.asc",
    })
    return [await request.app.state.docs.status(store, row) for row in rows]


@app.post("/documents/{document_id}/retry", status_code=202, response_model=DocumentInfo, tags=["Documents"])
async def retry_document(document_id: UUID, request: Request, store: Session,
                         payload: AnalysisRequest = AnalysisRequest(cloud_consent=False)):
    """Retry an interrupted import or analyze an individual PDF page with explicit consent."""
    row = await store.document(document_id)
    if payload.page_number and not payload.cloud_consent:
        raise ServiceError(403, "Confirm cloud analysis for this page.")
    if row["multimodal"] and not payload.cloud_consent:
        raise ServiceError(403, "Confirm cloud analysis to retry this multimodal document.")
    docs = request.app.state.docs
    async with docs.mutation_lock(row["conversation_id"]):
        row = await store.document(document_id)
        return await docs.resume(store, row, payload.cloud_consent, payload.page_number)


@app.get("/documents/{document_id}/pages/{page_number}", tags=["Documents"],
         responses={200: {"content": {"image/jpeg": {}, "text/plain": {}}}})
async def preview(document_id: UUID, page_number: int, request: Request, store: Session):
    """Render a PDF page or return the text of a TXT document owned by the caller."""
    row = await store.document(document_id)
    content, media_type = await request.app.state.docs.preview(row, page_number)
    return Response(content, media_type=media_type, headers={
        "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff",
    })


@app.delete("/documents/{document_id}", status_code=204, tags=["Documents"])
async def delete_document(document_id: UUID, request: Request, store: Session):
    """Remove a private document and its corresponding vectors."""
    docs = request.app.state.docs
    row = await store.document(document_id)
    async with docs.mutation_lock(row["conversation_id"]):
        await docs.remove(store, await store.document(document_id))


@app.delete("/conversations/{conversation_id}", status_code=204, tags=["Chat"])
async def delete_conversation(conversation_id: UUID, request: Request, store: Session):
    """Delete an owned conversation, including its private documents and messages."""
    docs = request.app.state.docs
    async with docs.mutation_lock(conversation_id):
        await store.conversation(conversation_id)
        rows = await store.request("GET", "documents", filters={
            "conversation_id": f"eq.{conversation_id}", "user_id": f"eq.{store.user_id}",
        })
        if any(row["id"] in docs.jobs for row in rows):
            raise ServiceError(409, "Wait for document indexing to finish before deleting the conversation.")
        for row in rows:
            await docs.remove(store, row)
        await store.request("DELETE", "conversations", filters={
            "id": f"eq.{conversation_id}", "user_id": f"eq.{store.user_id}",
        })


if __name__ == "__main__":
    uvicorn.run(app, host=config.BACKEND_HOST, port=config.BACKEND_PORT)
