# Coffee Shop Database

I wanted a small database project that feels like something a real neighborhood cafe could actually use: ring up drinks, watch ingredients move, and catch low-stock problems before the morning rush gets messy.

This repo is a PostgreSQL + Python tracker for a local coffee shop. It has a real schema, seed data, triggers, aggregation views, a tiny FastAPI dashboard, and a CLI for logging demo sales.

## Why this exists

Most beginner database demos stop at CRUD. This one tries to show the stuff I actually like about SQL:

- a sale automatically burns through the recipe ingredients
- low-stock alerts are created by database triggers, not by hoping the app remembers
- revenue, menu mix, inventory value, and gross profit come from reusable aggregation views
- the Python layer stays thin because PostgreSQL does the important accounting work

## Screenshots

These are actual screenshots taken from the local FastAPI app running against PostgreSQL.

![Desktop dashboard](docs/screenshots/dashboard-desktop.png)


## Stack

- PostgreSQL 18
- Python 3.13
- FastAPI
- psycopg 3
- Typer + Rich for the CLI
- pytest for database smoke tests

## Local setup

This project was built on Windows with PostgreSQL installed on `D:`:

```text
D:\rust projects\.tools\PostgreSQL\18
D:\rust projects\.tools\postgresql-data\coffee-shop-18
```

If you use the same folder layout, the helper scripts can start and stop the local cluster:

```powershell
.\scripts\start_postgres.ps1
.\scripts\stop_postgres.ps1
```

Create your environment:

```powershell
python -m venv .venv
.\.venv\Scripts\python -m pip install --upgrade pip
.\.venv\Scripts\python -m pip install -e ".[dev]"
Copy-Item .env.example .env
```

Point `DATABASE_URL` at a PostgreSQL database you own. My local dev database uses:

```text
postgresql://coffee_app:coffee_app_password@localhost:56321/coffee_shop
```

Apply the schema and seed data. Use `--reset` when you want the seeded demo numbers back:

```powershell
.\.venv\Scripts\python scripts\setup_database.py --reset
```

Run the dashboard:

```powershell
.\.venv\Scripts\coffee-shop-web
```

Log a quick sale from another terminal:

```powershell
.\.venv\Scripts\coffee-shop sale "Caramel Macchiato" --quantity 2 --barista Mina
```

Run tests:

```powershell
.\.venv\Scripts\pytest
```

Tests require PostgreSQL because they verify real trigger and transaction
behavior; no database mock is used. CI creates a fresh PostgreSQL 18 service,
loads the schema before each test, and checks the setup script separately.

## Database highlights

- `sale_items_after_insert` trigger subtracts recipe ingredients whenever a drink is sold.
- `inventory_low_stock_alert_after_update` trigger creates a stock alert when an item crosses its reorder threshold.
- `daily_sales_summary`, `menu_mix_summary`, and `inventory_snapshot` views keep the reporting queries readable.
- The app does not calculate stock burn-down in Python. It inserts a sale, and PostgreSQL handles the inventory side effects inside the same transaction.
- POS writes accept a stable `request_id`. PostgreSQL transaction-scoped advisory lock serializes retries; repeated identical request returns original sale, while changed payload is rejected. This prevents double inventory consumption after client timeout.
- Portable PostgreSQL scripts accept `COFFEE_POSTGRES_BIN` and `COFFEE_POSTGRES_DATA`; defaults still use workspace-local `.tools`.

## Example queries

```sql
SELECT * FROM daily_sales_summary ORDER BY sale_date DESC;
SELECT name, quantity_on_hand, reorder_threshold FROM inventory_snapshot WHERE is_low_stock;
SELECT product_name, drinks_sold, revenue FROM menu_mix_summary ORDER BY drinks_sold DESC;
```

## Project shape

```text
sql/                    PostgreSQL schema and seed data
src/coffee_shop/        Python package: database access, CLI, web app
scripts/                Setup helpers
tests/                  Database behavior checks
docs/screenshots/       Real screenshots captured from the running dashboard
```
