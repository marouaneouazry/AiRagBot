import json

import httpx

from ollama_backend import config
from ollama_backend.services.errors import ServiceError


async def installed(client):
    response = await client.get(f"{config.OLLAMA_BASE_URL}/api/tags", timeout=4)
    response.raise_for_status()
    return {model["name"].removesuffix(":latest") for model in response.json()["models"]}


def check(response):
    if response.status_code == 404:
        raise ServiceError(503, "The configured Ollama model is not installed.")
    if response.status_code == 429:
        raise ServiceError(429, "Ollama is busy. Try again shortly.")
    if response.is_error:
        raise ServiceError(502, "Ollama could not process the request.")


async def stream(client, model, messages, temperature=None):
    options = {"num_ctx": 8192, "num_predict": 1600}
    if temperature is not None:
        options["temperature"] = temperature
    try:
        async with client.stream("POST", f"{config.OLLAMA_BASE_URL}/api/chat", json={
            "model": model, "messages": messages, "stream": True,
            "options": options, "keep_alive": "10m",
        }) as response:
            check(response)
            async for line in response.aiter_lines():
                if not line:
                    continue
                item = json.loads(line)
                if item.get("error"):
                    raise ServiceError(502, "Ollama generation failed.")
                if text := item.get("message", {}).get("content"):
                    yield text
                if item.get("done"):
                    if item.get("done_reason") == "length":
                        raise ServiceError(502, "Ollama reached its output limit. Try a narrower question.")
                    return
            raise ServiceError(502, "The Ollama stream ended before completion.")
    except httpx.TimeoutException as exc:
        raise ServiceError(504, "Ollama timed out.") from exc
    except (httpx.NetworkError, httpx.RemoteProtocolError) as exc:
        raise ServiceError(503, "Ollama could not be reached. Check that it is running.") from exc
    except (ValueError, TypeError) as exc:
        raise ServiceError(502, "Ollama returned an invalid response.") from exc
