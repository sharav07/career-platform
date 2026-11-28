"""Public HTML routes."""

from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import FileResponse
from fastapi.templating import Jinja2Templates

from app.config import GA_MEASUREMENT_ID
from app.content import load_public_content


templates = Jinja2Templates(directory="templates")
# Empty string means analytics is off. Templates only show the consent banner
# and the "Privacy choices" control when this is set.
templates.env.globals["ga_measurement_id"] = GA_MEASUREMENT_ID
router = APIRouter()

STATIC_DIR = Path("static")


def list_downloads(request: Request, folder: str, suffix: str) -> list[dict[str, str]]:
    """List files in static/<folder> so adding a file adds a download link.

    "data-analytics.pdf" is shown as "Data Analytics". A missing folder gives
    an empty list and the page simply leaves that section out.
    """
    directory = STATIC_DIR / folder
    if not directory.is_dir():
        return []
    items = []
    for path in sorted(directory.glob(f"*{suffix}")):
        label = path.stem.replace("-", " ").replace("_", " ").title()
        url = str(request.url_for("static", path=f"{folder}/{path.name}"))
        items.append({"label": label, "url": url, "filename": path.name})
    return items


DEMOS_DIR = Path("demos")


def read_description(path: Path) -> list[str]:
    """Return a demo's description as plain paragraphs from its .md file.

    Headings are dropped and ** markers removed. A missing file gives [].
    """
    if not path.is_file():
        return []
    paragraphs = []
    for block in path.read_text(encoding="utf-8").split("\n\n"):
        lines = [ln for ln in block.strip().splitlines() if not ln.lstrip().startswith("#")]
        text = " ".join(ln.strip() for ln in lines).replace("**", "").strip()
        if text:
            paragraphs.append(text)
    return paragraphs


def list_demos(request: Request) -> list[dict[str, object]]:
    """List demos/*.html. A same-named .md file supplies the description.

    Demos live outside static/ and are served only by download_demo below,
    always as a download, so their scripts never run on this site's origin.
    """
    if not DEMOS_DIR.is_dir():
        return []
    items = []
    for path in sorted(DEMOS_DIR.glob("*.html")):
        paragraphs = read_description(path.with_suffix(".md"))
        items.append(
            {
                "label": path.stem.replace("-", " ").replace("_", " ").title(),
                "url": str(request.url_for("download_demo", filename=path.name)),
                "filename": path.name,
                "intro": paragraphs[0] if paragraphs else "",
                "more": paragraphs[1:],
            }
        )
    return items


@router.get("/")
def resume_page(request: Request):
    content = load_public_content(
        request.app.state.database_path,
        request.app.state.seed_path,
    )
    return templates.TemplateResponse(
        request=request,
        name="resume.html",
        context={
            "content": content,
            "resumes": list_downloads(request, "resumes", ".pdf"),
            "demos": list_demos(request),
        },
        # Failed database: profile stays visible, but say so honestly with 503.
        status_code=503 if content.degraded else 200,
    )


@router.get("/privacy")
def privacy_page(request: Request):
    return templates.TemplateResponse(request=request, name="privacy.html")


@router.get("/demos/{filename}")
def download_demo(filename: str):
    # Only files that appear in the listing can be fetched, so no path tricks.
    allowed = {path.name for path in DEMOS_DIR.glob("*.html")} if DEMOS_DIR.is_dir() else set()
    if filename not in allowed:
        raise HTTPException(status_code=404)
    return FileResponse(
        DEMOS_DIR / filename,
        media_type="text/html",
        filename=filename,
        content_disposition_type="attachment",
    )
