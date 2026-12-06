import asyncio
from contextlib import aclosing
from time import monotonic

from ollama_backend import config
from ollama_backend.schemas import ModelInfo
from ollama_backend.services import gemini_service, ollama_service
from ollama_backend.services.errors import ServiceError


class Models:
    def __init__(self, http):
        self.http = http
        self.expires = 0
        self.lock = asyncio.Lock()
        self.items = []
        self.components = {}

    async def snapshot(self):
        async with self.lock:
            if self.expires > monotonic():
                return self.items, self.components
            local, cloud = await asyncio.gather(
                ollama_service.installed(self.http), gemini_service.available_models(), return_exceptions=True,
            )
            local_ok = isinstance(local, set)
            cloud_ok = isinstance(cloud, dict)
            local_available = local_ok and config.OLLAMA_MODEL.removesuffix(":latest") in local
            cloud_status = str(cloud) if isinstance(cloud, ServiceError) else "Gemini could not be checked."
            self.items = [
                ModelInfo(
                    provider="ollama", model=config.OLLAMA_MODEL,
                    name="Llama 3.2" if config.OLLAMA_MODEL == "llama3.2" else config.OLLAMA_MODEL,
                    description="Runs on the Ollama host. Your prompt stays on that server.",
                    cloud=False, available=local_available,
                    status="Available" if local_available else ("Model not installed" if local_ok else "Ollama unreachable"),
                    capabilities=["chat", "streaming", "rag"],
                ),
            ]
            for model, name, optional in (
                (config.GEMINI_MODEL, "Gemini Flash", False),
                (config.GEMINI_LITE_MODEL, "Gemini Flash-Lite", True),
            ):
                available = cloud_ok and model in cloud
                if optional and (not available or model == config.GEMINI_MODEL):
                    continue
                self.items.append(ModelInfo(
                    provider="gemini", model=model, name=(cloud.get(model) or name) if cloud_ok else name,
                    description="Google cloud model. Sends the prompt and relevant chat context to Google.",
                    cloud=True, available=available,
                    status="Available" if available else ("Model unavailable for this key" if cloud_ok else cloud_status),
                    capabilities=["chat", "streaming", "rag"],
                ))
            vision = cloud_ok and config.GEMINI_VISION_MODEL in cloud
            self.components = {
                "ollama": {"available": local_ok},
                "embedding": {"available": local_ok and config.EMBEDDING_MODEL.removesuffix(":latest") in local,
                              "model": config.EMBEDDING_MODEL},
                "gemini": {"available": any(m.available for m in self.items if m.cloud),
                           "configured": bool(config.GEMINI_API_KEY),
                           "vision_available": vision, "vision_model": config.GEMINI_VISION_MODEL,
                           "status": "Catalog accessible" if cloud_ok else cloud_status},
            }
            self.expires = monotonic() + (60 if local_ok and (cloud_ok or not config.GEMINI_API_KEY) else 15)
            return self.items, self.components

    async def select(self, provider, model):
        selected = model or (config.OLLAMA_MODEL if provider == "ollama" else config.GEMINI_MODEL)
        allowed = {config.OLLAMA_MODEL} if provider == "ollama" else {config.GEMINI_MODEL, config.GEMINI_LITE_MODEL}
        if selected not in allowed:
            raise ServiceError(422, "That model is not allowed on this server.")
        items, _ = await self.snapshot()
        match = next((item for item in items if item.provider == provider and item.model == selected), None)
        if match is None or not match.available:
            raise ServiceError(503, match.status if match else "That Gemini model is unavailable.")
        return match

    async def stream(self, model, messages, temperature=None):
        stream = ollama_service.stream(self.http, model.model, messages, temperature) if model.provider == "ollama" else (
            gemini_service.stream(model.model, messages)
        )
        async with asyncio.timeout(170), aclosing(stream):
            async for text in stream:
                yield text
