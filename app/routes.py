"""Public HTML routes."""

from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, Request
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
            "demos": list_downloads(request, "demos", ".html"),
        },
        # Failed database: profile stays visible, but say so honestly with 503.
        status_code=503 if content.degraded else 200,
    )


@router.get("/privacy")
def privacy_page(request: Request):
    return templates.TemplateResponse(request=request, name="privacy.html")
