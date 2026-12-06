from dataclasses import dataclass
from uuid import UUID

import httpx
from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from ollama_backend import config
from ollama_backend.services.errors import ServiceError

bearer = HTTPBearer(auto_error=False, scheme_name="Supabase access token")


@dataclass(frozen=True)
class Store:
    client: httpx.AsyncClient
    user_id: str
    headers: dict[str, str]

    async def request(self, method, table, *, filters=None, data=None, prefer="return=representation"):
        try:
            result = await self.client.request(
                method, f"{config.SUPABASE_URL}/rest/v1/{table}",
                headers={**self.headers, "Prefer": prefer}, params=filters, json=data, timeout=12,
            )
        except httpx.RequestError as exc:
            raise ServiceError(503, "Supabase could not be reached. Try again.") from exc
        if not result.is_success:
            code = result.status_code
            if code in (401, 403):
                raise ServiceError(code, "Supabase denied this operation. Check your session.")
            if code == 409:
                raise ServiceError(409, "The record already exists or has changed. Refresh and try again.")
            raise ServiceError(502, "Supabase could not complete the operation. Check the database schema.")
        return result.json() if result.content else []

    async def conversation(self, conversation_id):
        rows = await self.request("GET", "conversations", filters={
            "id": f"eq.{conversation_id}", "user_id": f"eq.{self.user_id}", "limit": "1",
        })
        if not rows:
            raise ServiceError(404, "Conversation not found.")
        return rows[0]

    async def document(self, document_id):
        rows = await self.request("GET", "documents", filters={
            "id": f"eq.{document_id}", "user_id": f"eq.{self.user_id}", "limit": "1",
        })
        if not rows:
            raise ServiceError(404, "Document not found.")
        return rows[0]


async def authenticated(request: Request, credentials: HTTPAuthorizationCredentials | None = Depends(bearer)):
    if not credentials:
        raise ServiceError(401, "A Supabase access token is required.")
    if not config.SUPABASE_URL or not config.SUPABASE_PUBLISHABLE_KEY:
        raise ServiceError(503, "Supabase is not configured on the backend.")
    client = request.app.state.http
    headers = {
        "Authorization": f"Bearer {credentials.credentials}",
        "apikey": config.SUPABASE_PUBLISHABLE_KEY,
    }
    try:
        result = await client.get(f"{config.SUPABASE_URL}/auth/v1/user", headers=headers, timeout=8)
        if result.status_code in (401, 403):
            raise ServiceError(401, "Your session has expired. Sign in again.")
        result.raise_for_status()
        return Store(client, str(UUID(result.json()["id"])), headers)
    except (httpx.HTTPError, KeyError, ValueError) as exc:
        raise ServiceError(503, "Supabase could not verify the session. Check the backend configuration.") from exc
