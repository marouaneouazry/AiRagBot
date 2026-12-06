from typing import Literal
from uuid import UUID

from pydantic import AliasChoices, BaseModel, Field, StringConstraints
from typing_extensions import Annotated

Provider = Literal["ollama", "gemini"]
ContentType = Literal["text", "table", "diagram", "image", "infographic"]
InputText = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=6000)]


class HistoryItem(BaseModel):
    role: Literal["user", "assistant"]
    content: InputText


class ChatRequest(BaseModel):
    message: InputText = Field(validation_alias=AliasChoices("message", "question"))
    provider: Provider = "ollama"
    model: str | None = Field(default=None, max_length=150)
    conversation_id: UUID | None = None
    turn_id: UUID | None = None
    regenerate: bool = False
    history: list[HistoryItem] = Field(default_factory=list, max_length=24)
    document_ids: list[UUID] = Field(default_factory=list, max_length=20)
    mode: Literal["chat", "rag"] = "chat"
    cloud_consent: bool = False


class ModelInfo(BaseModel):
    provider: Provider
    model: str
    name: str
    description: str
    cloud: bool
    available: bool
    status: str
    capabilities: list[str]


class Source(BaseModel):
    document_id: UUID
    filename: str
    page_number: int
    content_type: ContentType
    chunk_id: str
    source_type: str
    analysis_provider: str
    analysis_model: str
    excerpt: str


class ChatResponse(BaseModel):
    answer: str
    provider: Provider
    model: str
    conversation_id: UUID | None
    turn_id: UUID | None
    sources: list[Source]
    first_fragment_ms: int | None = None
    total_ms: int


class DocumentInfo(BaseModel):
    id: UUID
    conversation_id: UUID
    filename: str
    file_type: str
    file_size: int
    status: str
    multimodal: bool
    warnings: list[str]
    error: str | None
    page_count: int
    created_at: str


class AnalysisRequest(BaseModel):
    cloud_consent: bool
    page_number: int | None = Field(default=None, ge=1)
