# Inventory Replenishment Copilot

> Demand forecasting, reorder policy and a human-in-the-loop AI agent on top of ERP-style data (Microsoft WideWorldImporters).

**Status:** 🚧 Work in progress — Phase 1 (data reconciliation)

## The problem

Distributors carry thousands of SKUs. Many sell irregularly, lead times vary by supplier, and purchase orders must respect pack sizes. Buyers end up either over-stocking or running out. This project answers one question with data: **what should we order this week, and why?**

## Data first

WideWorldImporters is simulated by stored procedures, so before modelling anything I read the generator's source code. [docs/data-notes.md](docs/data-notes.md) records eight behaviours the later phases must handle — among them receipts that ignore supplier lead times and a purchasing rule that inflates itself: never-picked order lines pile up as allocated stock, so the simulated company buys 76 times what it sells. Each one is checked against the restored database before it is relied on.

## Architecture (planned)

```
SQL Server (WideWorldImporters, "the ERP")
   │  SQL views: daily demand, stock on hand, open POs, lead times
   ▼
Python (pandas + SQLAlchemy/pyodbc) ──► statsforecast (Croston, TSB, ADIDA, ETS…)
   │                                     reorder point · safety stock · pack-size rounding
   ▼
DuckDB (portable analytics layer)
   ├──► Streamlit dashboard (public demo on Community Cloud)
   └──► MCP server ──► Claude: explains recommendations, drafts POs
                        drafts land in a pending table → a human approves
```

## Roadmap

| Phase | Scope | Status |
|---|---|---|
| 0 | Environment: SQL Server 2025 Developer, WideWorldImporters, repo | ✅ |
| 1 | SQL views + stock reconciliation report (ledger vs. on-hand) | 🚧 |
| 2 | Demand classification + forecasting with backtesting | ⏳ |
| 3 | Reorder policy + simulation vs. the database's own policy | ⏳ |
| 4 | DuckDB export + Streamlit dashboard | ⏳ |
| 5 | MCP agent: read tools, PO drafts, audit log, idempotency | ⏳ |
| 6 | Results write-up + demo video | ⏳ |

## Results

_To be filled in Phase 3: stockouts avoided and inventory reduction vs. the baseline policy._

## Repository layout

```
sql/    restore, data extension, sanity checks and (Phase 1) analytical views
src/    database access, forecasting, policy and MCP server (Python)
app/    Streamlit dashboard
docs/   setup guide, data notes and design decisions
data/   local exports (DuckDB / Parquet) — not committed until Phase 4
```

## How to run

Full walkthrough: [docs/setup-windows.md](docs/setup-windows.md).

1. Install SQL Server 2025 Developer and SSMS 22 (Windows).
2. Copy `WideWorldImporters-Full.bak` (release `wide-world-importers-v1.0` of [microsoft/sql-server-samples](https://github.com/microsoft/sql-server-samples/releases)) to `C:\SQLBackups\`.
3. Run, in SSMS:
   - `sql/00_restore_wwi.sql` — restore (minutes)
   - `sql/01_extend_data_to_current_date.sql` — simulate 2016 → yesterday (hours; read its header first)
   - `sql/01b_repair_after_extension.sql` — only if the extension fails at the end or is cancelled
   - `sql/02_sanity_checks.sql` — environment checks and first data measurements
4. Phase 1 — run in order; each script creates its objects in the `rpl` schema and ends with its checks:
   - `sql/10_ledger_by_transaction_type.sql` — where the stock-ledger inflation comes from
   - `sql/11_schema_and_calendar.sql` — `rpl` schema, as-of date and calendar
   - `sql/12_demand_views.sql` — daily and weekly demand per item
   - `sql/13_purchasing_views.sql` — open purchase orders and supplier lead times
   - `sql/14_stock_position_and_reconciliation.sql` — reconciliation report and stock position
5. Create a virtual environment and install `requirements.txt` (Python 3.11–3.13).
6. Copy `.env.example` to `.env` and run `python src/check_connection.py`.

Design decisions are logged in [docs/decisions.md](docs/decisions.md).

## Data

WideWorldImporters is a sample database published by Microsoft under the MIT license. No proprietary data is used in this project.
