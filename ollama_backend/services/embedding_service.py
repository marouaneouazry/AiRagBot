import asyncio

import httpx

from ollama_backend import config
from ollama_backend.services.errors import ServiceError


async def embed(client, inputs, *, query=False):
    prefix = "task: search result | query: " if query else "text: "
    for attempt in range(2):
        try:
            response = await client.post(f"{config.OLLAMA_BASE_URL}/api/embed", json={
                "model": config.EMBEDDING_MODEL,
                "input": [prefix + text for text in inputs],
                "truncate": False, "keep_alive": "10m",
            })
            if response.status_code == 404:
                raise ServiceError(503, "The configured Ollama embedding model is not installed.")
            if response.status_code == 400:
                raise ServiceError(422, "A document fragment exceeds the embedding model's context window.")
            response.raise_for_status()
            vectors = response.json()["embeddings"]
            if len(vectors) != len(inputs) or not all(isinstance(vector, list) and vector for vector in vectors):
                raise ServiceError(502, "Ollama returned incomplete embeddings.")
            return vectors
        except (httpx.TimeoutException, httpx.NetworkError, httpx.HTTPStatusError) as exc:
            if attempt or isinstance(exc, httpx.HTTPStatusError) and exc.response.status_code not in (429, 500, 502, 503, 504):
                raise ServiceError(503, "Ollama embeddings are unavailable. Check the embedding service.") from exc
            await asyncio.sleep(1)
        except (ValueError, KeyError, TypeError) as exc:
            raise ServiceError(502, "Ollama returned invalid embeddings.") from exc
