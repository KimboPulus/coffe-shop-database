from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal
from pathlib import Path
import re
from typing import Any
from uuid import uuid4

import psycopg
from psycopg.rows import dict_row

from coffee_shop.settings import settings


PROJECT_ROOT = Path(__file__).resolve().parents[2]
SQL_DIR = PROJECT_ROOT / "sql"


@dataclass(frozen=True)
class SaleResult:
    sale_id: int
    product_name: str
    quantity: int
    revenue: Decimal
    gross_profit: Decimal
    replayed: bool


def connect() -> psycopg.Connection:
    return psycopg.connect(settings.database_url, row_factory=dict_row)


def run_sql_file(conn: psycopg.Connection, path: Path) -> None:
    conn.execute(path.read_text(encoding="utf-8"))


def setup_database(reset: bool = False) -> None:
    with connect() as conn:
        if reset:
            conn.execute("DROP SCHEMA public CASCADE;")
            conn.execute("CREATE SCHEMA public;")
            conn.execute("GRANT ALL ON SCHEMA public TO public;")

        run_sql_file(conn, SQL_DIR / "001_schema.sql")
        run_sql_file(conn, SQL_DIR / "002_seed.sql")


def dashboard_snapshot() -> dict[str, Any]:
    with connect() as conn:
        daily = conn.execute(
            """
            SELECT *
            FROM daily_sales_summary
            ORDER BY sale_date DESC
            LIMIT 1;
            """
        ).fetchone()

        menu_mix = conn.execute(
            """
            SELECT product_name, category, drinks_sold, revenue, gross_profit
            FROM menu_mix_summary
            ORDER BY drinks_sold DESC, revenue DESC;
            """
        ).fetchall()

        inventory = conn.execute(
            """
            SELECT name, category, unit, quantity_on_hand, reorder_threshold,
                   inventory_value, stock_state, is_low_stock
            FROM inventory_snapshot
            ORDER BY
                CASE stock_state WHEN 'low' THEN 0 WHEN 'watch' THEN 1 ELSE 2 END,
                name;
            """
        ).fetchall()

        alerts = conn.execute(
            """
            SELECT a.alert_id, i.name, a.message, a.created_at
            FROM stock_alerts a
            JOIN inventory_items i ON i.inventory_item_id = a.inventory_item_id
            WHERE a.acknowledged_at IS NULL
            ORDER BY a.created_at DESC
            LIMIT 5;
            """
        ).fetchall()

        recent_sales = conn.execute(
            """
            SELECT sale_id, sold_at, barista, channel,
                   SUM(quantity) AS drinks_sold,
                   SUM(line_total)::NUMERIC(10, 2) AS revenue
            FROM sale_item_profit
            GROUP BY sale_id, sold_at, barista, channel
            ORDER BY sold_at DESC
            LIMIT 6;
            """
        ).fetchall()

        products = conn.execute(
            """
            SELECT name, price
            FROM products
            WHERE active = TRUE
            ORDER BY category, name;
            """
        ).fetchall()

    return {
        "daily": daily or {},
        "menu_mix": menu_mix,
        "inventory": inventory,
        "alerts": alerts,
        "recent_sales": recent_sales,
        "products": products,
    }


def record_sale(
    product_name: str,
    quantity: int = 1,
    barista: str = "House",
    channel: str = "counter",
    request_id: str | None = None,
) -> SaleResult:
    if quantity < 1:
        raise ValueError("quantity must be at least 1")
    request_id = request_id or uuid4().hex
    if re.fullmatch(r"[A-Za-z0-9._:-]{8,64}", request_id) is None:
        raise ValueError("request_id must contain 8-64 safe characters")
    barista = barista.strip() or "House"

    with connect() as conn:
        with conn.transaction():
            conn.execute(
                "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0));",
                (request_id,),
            )
            product = conn.execute(
                """
                SELECT product_id, name
                FROM products
                WHERE lower(name) = lower(%s)
                  AND active = TRUE;
                """,
                (product_name,),
            ).fetchone()
            if product is None:
                raise ValueError(f"No active menu item named {product_name!r}")

            existing = conn.execute(
                """
                SELECT sip.sale_id, sip.product_name, sip.quantity, sip.line_total,
                       sip.gross_profit, sip.barista, sip.channel
                FROM sale_item_profit sip
                JOIN sales s ON s.sale_id = sip.sale_id
                WHERE s.request_id = %s;
                """,
                (request_id,),
            ).fetchone()
            if existing is not None:
                same_request = (
                    existing["product_name"].casefold() == product["name"].casefold()
                    and existing["quantity"] == quantity
                    and existing["barista"] == barista
                    and existing["channel"] == channel
                )
                if not same_request:
                    raise ValueError("request_id was already used for a different sale")
                summary = existing
                replayed = True
            else:
                sale = conn.execute(
                    """
                    INSERT INTO sales (barista, channel, request_id)
                    VALUES (%s, %s, %s)
                    RETURNING sale_id;
                    """,
                    (barista, channel, request_id),
                ).fetchone()

                sale_id = sale["sale_id"]
                conn.execute(
                    """
                    INSERT INTO sale_items (sale_id, product_id, quantity)
                    VALUES (%s, %s, %s);
                    """,
                    (sale_id, product["product_id"], quantity),
                )

                summary = conn.execute(
                    """
                    SELECT sale_id, product_name, quantity, line_total, gross_profit
                    FROM sale_item_profit
                    WHERE sale_id = %s;
                    """,
                    (sale_id,),
                ).fetchone()
                replayed = False

    return SaleResult(
        sale_id=summary["sale_id"],
        product_name=summary["product_name"],
        quantity=summary["quantity"],
        revenue=summary["line_total"],
        gross_profit=summary["gross_profit"],
        replayed=replayed,
    )


def restock_inventory_item(
    item_name_or_sku: str,
    quantity: Decimal,
    note: str = "Manual restock",
) -> dict[str, Any]:
    if quantity <= 0:
        raise ValueError("quantity must be positive")

    with connect() as conn:
        with conn.transaction():
            item = conn.execute(
                """
                SELECT inventory_item_id
                FROM inventory_items
                WHERE lower(name) = lower(%s)
                   OR lower(sku) = lower(%s);
                """,
                (item_name_or_sku, item_name_or_sku),
            ).fetchone()
            if item is None:
                raise ValueError(f"No inventory item named {item_name_or_sku!r}")

            updated = conn.execute(
                """
                UPDATE inventory_items
                SET quantity_on_hand = quantity_on_hand + %s
                WHERE inventory_item_id = %s
                RETURNING name, quantity_on_hand, unit, is_low_stock;
                """,
                (quantity, item["inventory_item_id"]),
            ).fetchone()

            conn.execute(
                """
                INSERT INTO inventory_movements (
                    inventory_item_id,
                    movement_type,
                    quantity_delta,
                    note
                )
                VALUES (%s, 'restock', %s, %s);
                """,
                (item["inventory_item_id"], quantity, note),
            )

    return updated


def serialize_value(value: Any) -> Any:
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, (date, datetime)):
        return value.isoformat()
    return value


def serialize_row(row: dict[str, Any]) -> dict[str, Any]:
    return {key: serialize_value(value) for key, value in row.items()}


def serialize_rows(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return [serialize_row(row) for row in rows]
