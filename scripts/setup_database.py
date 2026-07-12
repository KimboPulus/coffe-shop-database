from __future__ import annotations

import argparse

from coffee_shop.db import setup_database


def main() -> None:
    parser = argparse.ArgumentParser(description="Apply the coffee shop PostgreSQL schema and seed data.")
    parser.add_argument("--reset", action="store_true", help="Drop and rebuild the public schema first.")
    args = parser.parse_args()

    setup_database(reset=args.reset)
    print("Database is ready.")


if __name__ == "__main__":
    main()
