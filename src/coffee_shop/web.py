from __future__ import annotations

from pathlib import Path
from uuid import uuid4

import uvicorn
from fastapi import FastAPI, Form, Request
from fastapi.responses import HTMLResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates

from coffee_shop.db import dashboard_snapshot, record_sale, serialize_row, serialize_rows
from coffee_shop.settings import settings


PACKAGE_DIR = Path(__file__).resolve().parent

app = FastAPI(title="Coffee Shop Database")
app.mount("/static", StaticFiles(directory=PACKAGE_DIR / "static"), name="static")
templates = Jinja2Templates(directory=PACKAGE_DIR / "templates")


@app.get("/", response_class=HTMLResponse)
def home(request: Request) -> HTMLResponse:
    snapshot = dashboard_snapshot()
    return templates.TemplateResponse(
        request=request,
        name="dashboard.html",
        context={**snapshot, "request_id": uuid4().hex},
    )


@app.get("/api/dashboard")
def api_dashboard() -> dict[str, object]:
    snapshot = dashboard_snapshot()
    return {
        "daily": serialize_row(snapshot["daily"]),
        "menu_mix": serialize_rows(snapshot["menu_mix"]),
        "inventory": serialize_rows(snapshot["inventory"]),
        "alerts": serialize_rows(snapshot["alerts"]),
        "recent_sales": serialize_rows(snapshot["recent_sales"]),
    }


@app.post("/sales")
def create_sale(
    product_name: str = Form(...),
    quantity: int = Form(1),
    barista: str = Form("House"),
    channel: str = Form("counter"),
    request_id: str = Form(...),
) -> RedirectResponse:
    record_sale(
        product_name,
        quantity=quantity,
        barista=barista,
        channel=channel,
        request_id=request_id,
    )
    return RedirectResponse("/", status_code=303)


def run() -> None:
    uvicorn.run("coffee_shop.web:app", host=settings.app_host, port=settings.app_port, reload=False)


if __name__ == "__main__":
    run()
