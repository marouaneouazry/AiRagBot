import asyncio
from contextlib import asynccontextmanager

from google import genai
from google.genai import errors, types

from ollama_backend import config
from ollama_backend.services.errors import ServiceError


@asynccontextmanager
async def connection():
    if not config.GEMINI_API_KEY:
        raise ServiceError(503, "Gemini API key is missing on the backend.")
    async with genai.Client(
        api_key=config.GEMINI_API_KEY,
        vertexai=False,
        http_options=types.HttpOptions(timeout=60000, retry_options=types.HttpRetryOptions(attempts=1)),
    ).aio as client:
        yield client


def failure(error):
    code = getattr(error, "code", None)
    status = getattr(error, "status", "")
    reason = str(error).lower() if code == 400 else ""
    if code in (401, 403) or status == "INVALID_ARGUMENT" and (
        "api_key_invalid" in reason or "api key not valid" in reason
    ):
        return ServiceError(503, "Gemini rejected the backend API key or project access.")
    if code == 404:
        return ServiceError(503, "The configured Gemini model is unavailable for this API key.")
    if code == 429:
        return ServiceError(429, "Gemini quota or rate limit reached. Try again later.")
    if code in (408, 504) or isinstance(error, TimeoutError) or "timeout" in type(error).__name__.lower():
        return ServiceError(504, "Gemini timed out.")
    if code is None or code >= 500:
        return ServiceError(503, "Gemini could not be reached. Check the network and try again.")
    return ServiceError(502, "Gemini could not process the request.")


async def available_models():
    async with connection() as client:
        try:
            async with asyncio.timeout(7):
                pager = await client.models.list()
                return {
                    entry.name.removeprefix("models/"): entry.display_name
                    async for entry in pager
                    if entry.name and "generateContent" in (entry.supported_actions or [])
                }
        except Exception as exc:
            raise failure(exc) from exc


def request_content(messages):
    contents = []
    for message in messages[1:]:
        role = "model" if message["role"] == "assistant" else "user"
        part = types.Part.from_text(text=message["content"])
        if contents and contents[-1].role == role:
            contents[-1].parts.append(part)
        else:
            contents.append(types.Content(role=role, parts=[part]))
    return contents


async def stream(model, messages):
    async with connection() as client:
        output_started = False
        for attempt in range(3):
            upstream = None
            try:
                upstream = await client.models.generate_content_stream(
                    model=model, contents=request_content(messages),
                    config=types.GenerateContentConfig(
                        system_instruction=messages[0]["content"], max_output_tokens=4096,
                    ),
                )
                async for chunk in upstream:
                    if chunk.text:
                        output_started = True
                        yield chunk.text
                    for candidate in chunk.candidates or []:
                        if candidate.finish_reason and candidate.finish_reason not in (
                            types.FinishReason.STOP, types.FinishReason.FINISH_REASON_UNSPECIFIED,
                        ):
                            raise ServiceError(502, "Gemini stopped before completing the answer.")
                return
            except ServiceError:
                raise
            except Exception as exc:
                error = failure(exc)
                if output_started or attempt == 2 or error.status not in (429, 503, 504) or (
                    isinstance(exc, errors.APIError) and exc.code not in (408, 429, 500, 502, 503, 504)
                ):
                    raise error from exc
            finally:
                if upstream is not None:
                    close = getattr(upstream, "aclose", None)
                    if close is not None:
                        await close()
            await asyncio.sleep(1.5 * 2**attempt)


async def analyze(parts, prompt, schema):
    async with connection() as client:
        for attempt in range(3):
            try:
                return await client.models.generate_content(
                    model=config.GEMINI_VISION_MODEL,
                    contents=[types.Content(role="user", parts=parts)],
                    config=types.GenerateContentConfig(
                        system_instruction=prompt, response_mime_type="application/json",
                        response_schema=schema, max_output_tokens=8192,
                    ),
                )
            except Exception as exc:
                error = failure(exc)
                retryable = getattr(exc, "code", None) in (408, 429, 500, 502, 503, 504)
                if attempt == 2 or not (retryable or isinstance(exc, TimeoutError)):
                    raise error from exc
                await asyncio.sleep(1.5 * 2**attempt)
