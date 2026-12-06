import os
from pathlib import Path

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")


def setting(name: str, default: str = "") -> str:
    return os.getenv(name, "").strip() or default


OLLAMA_BASE_URL = setting("OLLAMA_BASE_URL", "http://localhost:11434").rstrip("/")
OLLAMA_MODEL = setting("OLLAMA_MODEL", "llama3.2")
EMBEDDING_MODEL = setting("EMBEDDING_MODEL", "embeddinggemma")
GEMINI_API_KEY = setting("GEMINI_API_KEY")
GEMINI_MODEL = setting("GEMINI_MODEL", "gemini-3.6-flash")
GEMINI_VISION_MODEL = setting("GEMINI_VISION_MODEL", "gemini-3.5-flash-lite")
GEMINI_LITE_MODEL = setting("GEMINI_LITE_MODEL", "gemini-3.5-flash-lite")
SUPABASE_URL = setting("SUPABASE_URL").rstrip("/")
SUPABASE_PUBLISHABLE_KEY = setting("SUPABASE_PUBLISHABLE_KEY", setting("SUPABASE_ANON_KEY"))
BACKEND_PORT = int(setting("BACKEND_PORT", "8080"))
BACKEND_HOST = setting("BACKEND_HOST", "127.0.0.1")
STORAGE = Path(setting("DOCUMENT_STORAGE", str(BASE_DIR / "private_documents")))
CHROMA_PATH = Path(setting("CHROMA_PATH", str(BASE_DIR / "chroma_data")))
MAX_FILE_SIZE = 20 * 1024 * 1024
MAX_PAGES = 100
WEB_ORIGINS = setting("WEB_ORIGINS", "http://localhost:5173,http://127.0.0.1:5173").split(",")
