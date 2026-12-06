"""Reusable extraction pipeline for documents imported through the API."""
import re
from concurrent.futures import ThreadPoolExecutor

import pymupdf

from ollama_backend import config
from ollama_backend.services.errors import ServiceError

PDF_WORKER = ThreadPoolExecutor(max_workers=1, thread_name_prefix="pdf")
PIPELINE_VERSION = "3"


def chunk_text(text):
    text = re.sub(r"[^\S\n]+", " ", text).strip()
    chunks = []
    for offset in range(0, len(text), 650):
        chunk = text[offset:offset + 800].strip()
        if chunk:
            chunks.append(chunk)
        if offset + 800 >= len(text):
            break
    return chunks


def validate(path, kind):
    if kind == "txt":
        try:
            content = path.read_text(encoding="utf-8-sig")
        except UnicodeError as exc:
            raise ServiceError(422, "TXT files must use UTF-8 encoding.") from exc
        if "\x00" in content or not content.strip():
            raise ServiceError(422, "This file does not contain valid text.")
        return 1

    with path.open("rb") as file:
        if not file.read(8).startswith(b"%PDF-"):
            raise ServiceError(422, "The file does not have a PDF header.")
    try:
        with pymupdf.open(path, filetype="pdf") as pdf:
            if pdf.needs_pass:
                raise ServiceError(422, "Password-protected PDFs are not supported.")
            if not 1 <= pdf.page_count <= config.MAX_PAGES:
                raise ServiceError(422, f"PDFs must have between 1 and {config.MAX_PAGES} pages.")
            return pdf.page_count
    except (RuntimeError, ValueError) as exc:
        raise ServiceError(422, "This PDF could not be opened.") from exc


def text_pages(path, kind):
    if kind == "txt":
        return [(1, path.read_text(encoding="utf-8-sig"))]
    with pymupdf.open(path, filetype="pdf") as pdf:
        return [(page.number + 1, page.get_text(sort=True)) for page in pdf]


def structured_pages(path, text_by_page):
    tables, visual_pages, warnings = [], [], []
    with pymupdf.open(path, filetype="pdf") as pdf:
        for page in pdf:
            number = page.number + 1
            drawings = page.get_drawings()
            try:
                for table in page.find_tables(paths=drawings).tables:
                    if table.row_count >= 2 and table.col_count >= 2:
                        markdown = table.to_markdown(clean=False).strip()
                        if len(markdown) <= 10000:
                            tables.append((number, markdown))
                        else:
                            warnings.append(f"Page {number}: a table exceeded the indexing limit.")
            except (RuntimeError, ValueError, TypeError, IndexError):
                warnings.append(f"Page {number}: local table extraction failed.")
            images = page.get_image_info()
            has_image = any(pymupdf.Rect(item["bbox"]).get_area() > 0.018 * page.rect.get_area() for item in images)
            graphic_paths = sum(len(item["items"]) for item in drawings)
            blocks = [b for b in page.get_text("blocks") if b[6] == 0]
            has_scattered_labels = len(blocks) >= 5 and sum(len(b[4]) < 65 for b in blocks) >= 4
            if has_image or graphic_paths >= 5 or has_scattered_labels or len(text_by_page[number].strip()) < 90:
                visual_pages.append(number)
    return tables, visual_pages, warnings


def render_pages(path, numbers, *, preview=False):
    images = []
    with pymupdf.open(path, filetype="pdf") as pdf:
        for number in numbers:
            page = pdf[number - 1]
            longest = max(page.rect.width, page.rect.height)
            scale = min(2.8, (1450 if preview else 1900) / max(longest, 1))
            pixmap = page.get_pixmap(matrix=pymupdf.Matrix(scale, scale), alpha=False)
            images.append(pixmap.tobytes("jpeg", jpg_quality=87))
    return images
