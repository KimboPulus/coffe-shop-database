from __future__ import annotations

from decimal import Decimal

import psycopg
import pytest

from coffee_shop.db import connect, record_sale, restock_inventory_item, setup_database


@pytest.fixture(autouse=True)
def clean_database() -> None:
    setup_database(reset=True)


def test_seed_data_creates_low_stock_alert() -> None:
    with connect() as conn:
        oat_milk = conn.execute(
            """
            SELECT quantity_on_hand, reorder_threshold, is_low_stock
            FROM inventory_snapshot
            WHERE name = 'Oat milk';
            """
        ).fetchone()
        alert = conn.execute(
            """
            SELECT message
            FROM stock_alerts
            ORDER BY created_at DESC
            LIMIT 1;
            """
        ).fetchone()

    assert oat_milk["quantity_on_hand"] == Decimal("9.250")
    assert oat_milk["quantity_on_hand"] < oat_milk["reorder_threshold"]
    assert oat_milk["is_low_stock"] is True
    assert "Oat milk is low" in alert["message"]


def test_sale_trigger_consumes_recipe_inventory() -> None:
    with connect() as conn:
        before = conn.execute(
            "SELECT quantity_on_hand FROM inventory_items WHERE sku = 'BEAN-HOUSE';"
        ).fetchone()["quantity_on_hand"]

    result = record_sale("Caramel Macchiato", quantity=2, barista="Test")

    with connect() as conn:
        after = conn.execute(
            "SELECT quantity_on_hand FROM inventory_items WHERE sku = 'BEAN-HOUSE';"
        ).fetchone()["quantity_on_hand"]
        movement_count = conn.execute(
            """
            SELECT COUNT(*) AS count
            FROM inventory_movements
            WHERE sale_item_id IN (
                SELECT sale_item_id FROM sale_items WHERE sale_id = %s
            );
            """,
            (result.sale_id,),
        ).fetchone()["count"]

    assert result.revenue == Decimal("12.50")
    assert before - after == Decimal("36.000")
    assert movement_count == 4


def test_restock_updates_low_stock_state() -> None:
    updated = restock_inventory_item("MILK-OAT", Decimal("5.000"), note="Test restock")

    assert updated["name"] == "Oat milk"
    assert updated["quantity_on_hand"] == Decimal("14.250")
    assert updated["is_low_stock"] is False


def test_insufficient_inventory_rolls_back_sale() -> None:
    with connect() as conn:
        conn.execute("UPDATE inventory_items SET quantity_on_hand = 0.100 WHERE sku = 'MILK-OAT';")
        before_sales = conn.execute("SELECT COUNT(*) AS count FROM sales;").fetchone()["count"]

    with pytest.raises(psycopg.Error, match="Not enough Oat milk"):
        record_sale("Oat Flat White", quantity=1, barista="Test")

    with connect() as conn:
        after_sales = conn.execute("SELECT COUNT(*) AS count FROM sales;").fetchone()["count"]
        oat_milk = conn.execute(
            "SELECT quantity_on_hand FROM inventory_items WHERE sku = 'MILK-OAT';"
        ).fetchone()["quantity_on_hand"]

    assert after_sales == before_sales
    assert oat_milk == Decimal("0.100")


def test_retried_sale_is_idempotent() -> None:
    first = record_sale(
        "Espresso", quantity=2, barista="Test", request_id="pos-request-001"
    )
    second = record_sale(
        "Espresso", quantity=2, barista="Test", request_id="pos-request-001"
    )

    with connect() as conn:
        matching_sales = conn.execute(
            "SELECT COUNT(*) AS count FROM sales WHERE request_id = %s;",
            ("pos-request-001",),
        ).fetchone()["count"]

    assert first.sale_id == second.sale_id
    assert first.replayed is False
    assert second.replayed is True
    assert matching_sales == 1


def test_request_id_cannot_be_reused_for_changed_sale() -> None:
    record_sale("Espresso", quantity=1, barista="Test", request_id="pos-request-002")

    with pytest.raises(ValueError, match="different sale"):
        record_sale("Espresso", quantity=2, barista="Test", request_id="pos-request-002")
