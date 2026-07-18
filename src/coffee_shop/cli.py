from __future__ import annotations

from decimal import Decimal, InvalidOperation

import typer
from rich.console import Console
from rich.table import Table

from coffee_shop.db import dashboard_snapshot, record_sale, restock_inventory_item, setup_database


app = typer.Typer(help="Coffee shop inventory and sales tracker.")
console = Console()


@app.command()
def setup(reset: bool = typer.Option(False, help="Drop and rebuild the public schema.")) -> None:
    """Apply the PostgreSQL schema and seed data."""
    setup_database(reset=reset)
    console.print("[green]Database is ready.[/green]")


@app.command()
def sale(
    product_name: str = typer.Argument(..., help="Exact menu item name, for example 'Caramel Macchiato'."),
    quantity: int = typer.Option(1, "--quantity", "-q", min=1),
    barista: str = typer.Option("House", "--barista", "-b"),
    channel: str = typer.Option("counter", "--channel", "-c"),
    request_id: str | None = typer.Option(None, "--request-id", help="Stable key used when retrying a POS request."),
) -> None:
    """Record a sale and let PostgreSQL subtract recipe ingredients."""
    result = record_sale(
        product_name,
        quantity=quantity,
        barista=barista,
        channel=channel,
        request_id=request_id,
    )
    replay_label = " [yellow](replayed)[/yellow]" if result.replayed else ""
    console.print(
        f"[green]Sale #{result.sale_id}[/green]: {result.quantity} x {result.product_name} "
        f"for ${result.revenue:.2f} (${result.gross_profit:.2f} gross profit){replay_label}"
    )


@app.command()
def restock(
    item: str = typer.Argument(..., help="Inventory name or SKU."),
    quantity: str = typer.Argument(..., help="Amount to add in that item's unit."),
    note: str = typer.Option("Manual restock", "--note", "-n"),
) -> None:
    """Add inventory and create a movement record."""
    try:
        amount = Decimal(quantity)
    except InvalidOperation as exc:
        raise typer.BadParameter("quantity must be a number") from exc

    updated = restock_inventory_item(item, amount, note)
    console.print(
        f"[green]Restocked[/green] {updated['name']}: "
        f"{updated['quantity_on_hand']} {updated['unit']} now on hand"
    )


@app.command()
def stock() -> None:
    """Show inventory levels ordered by urgency."""
    snapshot = dashboard_snapshot()
    table = Table(title="Inventory")
    table.add_column("Item")
    table.add_column("Qty", justify="right")
    table.add_column("Unit")
    table.add_column("Threshold", justify="right")
    table.add_column("State")

    for row in snapshot["inventory"]:
        style = "red" if row["stock_state"] == "low" else "yellow" if row["stock_state"] == "watch" else "green"
        table.add_row(
            row["name"],
            f"{row['quantity_on_hand']:.3f}",
            row["unit"],
            f"{row['reorder_threshold']:.3f}",
            row["stock_state"],
            style=style,
        )

    console.print(table)


@app.command()
def dashboard() -> None:
    """Print the main sales summary."""
    snapshot = dashboard_snapshot()
    daily = snapshot["daily"]
    console.print(
        f"[bold]Today[/bold]: ${daily.get('revenue', 0):.2f} revenue, "
        f"{daily.get('drinks_sold', 0)} drinks, "
        f"${daily.get('gross_profit', 0):.2f} gross profit"
    )

    table = Table(title="Menu Mix")
    table.add_column("Drink")
    table.add_column("Sold", justify="right")
    table.add_column("Revenue", justify="right")
    table.add_column("Gross profit", justify="right")
    for row in snapshot["menu_mix"]:
        table.add_row(
            row["product_name"],
            str(row["drinks_sold"]),
            f"${row['revenue']:.2f}",
            f"${row['gross_profit']:.2f}",
        )
    console.print(table)


if __name__ == "__main__":
    app()
