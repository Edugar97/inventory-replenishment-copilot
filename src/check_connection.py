"""Phase 0: check that Python reaches WideWorldImporters and that the data is in place.

Run from the repository root with the virtual environment active:
    python src/check_connection.py
"""

from __future__ import annotations

import sys

from sqlalchemy.exc import SQLAlchemyError

from db import ConnectionSetupError, read_sql, resolve_driver

CHECKS = {
    "Server": """
        SELECT CAST(SERVERPROPERTY('Edition') AS nvarchar(128))        AS edition,
               CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(128)) AS product_version,
               DB_NAME()                                                AS database_name
    """,
    "Data range": """
        SELECT 'Sales.Orders' AS source, MIN(OrderDate) AS first_date,
               MAX(OrderDate) AS last_date, COUNT_BIG(*) AS row_count
        FROM Sales.Orders
        UNION ALL
        SELECT 'Purchasing.PurchaseOrders', MIN(OrderDate), MAX(OrderDate), COUNT_BIG(*)
        FROM Purchasing.PurchaseOrders
    """,
}

HINTS = (
    "Is the SQL Server service running? (services.msc > SQL Server (MSSQLSERVER))",
    "Does SQL_SERVER in .env match your instance? localhost, or localhost\\NAME for a named one.",
    "Was sql/00_restore_wwi.sql run successfully?",
)


def main() -> int:
    try:
        print(f"ODBC driver: {resolve_driver()}")
        for title, query in CHECKS.items():
            print(f"\n{title}")
            print(read_sql(query).to_string(index=False))
    except ConnectionSetupError as exc:
        print(f"\nSetup problem: {exc}", file=sys.stderr)
        return 1
    except SQLAlchemyError as exc:
        print(f"\nCould not query SQL Server:\n{exc}\n", file=sys.stderr)
        print("\n".join(f"  - {hint}" for hint in HINTS), file=sys.stderr)
        return 1
    print("\nConnection OK.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
