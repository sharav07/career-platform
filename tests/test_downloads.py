"""Resume and demo download helpers."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient

from app import routes
from app.main import create_app


def test_read_description_drops_headings_and_bold(tmp_path: Path) -> None:
    md = tmp_path / "x.md"
    md.write_text("# Title\n\nFirst **bold** line.\n\n**Label.** Second.\n", encoding="utf-8")
    assert routes.read_description(md) == ["First bold line.", "Label. Second."]


def test_read_description_missing_file(tmp_path: Path) -> None:
    assert routes.read_description(tmp_path / "none.md") == []


def test_demo_downloads_as_attachment_and_blocks_other_files(tmp_path: Path, monkeypatch) -> None:
    demos = tmp_path / "demos"
    demos.mkdir()
    (demos / "sample.html").write_text("<html>hi</html>", encoding="utf-8")
    (tmp_path / "secret.txt").write_text("no", encoding="utf-8")
    monkeypatch.setattr(routes, "DEMOS_DIR", demos)
    client = TestClient(create_app(tmp_path / "x.db", Path("data/resume.json")))

    ok = client.get("/demos/sample.html")
    assert ok.status_code == 200
    assert ok.headers["content-disposition"].startswith("attachment")

    assert client.get("/demos/secret.txt").status_code == 404
    assert client.get("/demos/..%2Fsecret.txt").status_code == 404
    assert client.get("/demos/missing.html").status_code == 404
