# Data notes — how WideWorldImporters makes its data

WideWorldImporters is not real ERP data. Stored procedures in the `DataLoadSimulation` schema simulate each business day: customer orders, picking, invoicing, purchasing and receipts. Before trusting any number, I read that code. These notes record what it does and what each phase of the project must account for.

- **Source read:** the [`DataLoadSimulation` procedures](https://github.com/microsoft/sql-server-samples/tree/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation) on the master branch of `microsoft/sql-server-samples`.
- **Caveat:** the 2016 backup may contain an older revision of these procedures. Every note is a hypothesis until a query against the restored database confirms it. The **Check** line names that query; **Status** records the result.

---

## N-1 · Two revisions of the generator

- **Revised (master):** daily order volume = last year's average weekday volume × quarterly seasonality (±7–25 %, dips in Q1 and Q3, peaks in Q2 and Q4) × yearly growth × up to ±5 % daily noise. Growth is drawn between 3 % and 30 % each year, ramps to about twice that by 31 December and compounds at New Year. `@AverageNumberOfCustomerOrdersPerDay` is only used when the database has no orders.
- **Original (still visible as commented-out code):** roughly 30–90 orders per weekday, scaled by fixed yearly factors (×1.26 from 2017 onwards).
- **Impact:** simulating the revised formula from mid-2016 to late 2026 gives a daily volume 10–35 times higher than in 2016 — a run measured in days and a much larger database. Only the revised generator produces trend and seasonality for Phase 2 to find.
- **Check:** the revised generator needs the table `DataLoadSimulation.SeasonVariation`. `sql/01_extend_data_to_current_date.sql` stops if it exists; `sql/02_sanity_checks.sql` §1 reports it.
- **Status:** ✅ **Confirmed: original revision** (2026-11-26). The extension added 3,829 days and brought the total to 328,420 orders, with no compounding growth.

## N-2 · Demand is random by design

- Each order has 2–5 lines. Each line picks a stock item at random and orders 1–10 outer packs (`QuantityPerOuter × (1 + FLOOR(RAND() × 10))`). Saturdays run at 50 % and Sundays at 0 % of a weekday ([CreateCustomerOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/CreateCustomerOrders.sql)).
- **Impact:** items have no individual demand pattern beyond those rules. With about 227 items and a similar number of order lines per weekday, each item sells on roughly two weekdays out of three: daily series look intermittent, weekly series look smooth. Phase 2 must classify demand at the granularity orders are actually placed (weekly) and report honestly whether any model beats a simple average.
- **Check:** `sql/12_demand_views.sql` checks 3–4.
- **Status:** ✅ **Confirmed** (2026-12-01). Monday–Friday average 48 units per item per day, Saturday 24, Sunday 0. Each item sells on 2 of 3 weekdays (66.7 %). Over the last three years 36.8 % of daily periods have no demand against 0.24 % of weekly periods, so Phase 2 forecasts by week.

## N-3 · The baseline policy to beat

- [PlaceSupplierOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/PlaceSupplierOrders.sql) runs every day (its weekday guard is always true). Inventory position = on hand + on order − quantity allocated to unpicked order lines. Below `ReorderLevel`, it orders up to `TargetStockLevel` in whole outers, one purchase order per supplier, expected on the order date + the longest lead time on that order.
- The rounding is `CEILING(int / int)`: integer division truncates first, so it actually rounds down and under-orders by up to one outer.
- **Impact:** Phase 3 replays this exact rule, quirk included, as the baseline to compare against.
- **Check:** Phase 3 — replay the rule over history and compare with the purchase orders in the data.
- **Status:** partly confirmed (2026-12-01): orders are placed on Saturdays too (2,721 received lines), and item 193 has exactly as many units on order as allocated (363,144), as the rule predicts. Full replay in Phase 3.

## N-4 · Receipts ignore the lead time

- [ReceivePurchaseOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/ReceivePurchaseOrders.sql) runs on weekdays at 07:00 and receives every open order whose `ExpectedDeliveryDate >= today` — the comparison is reversed. Orders arrive the next weekday whatever `LeadTimeDays` says, and an order whose expected date has passed is never received.
- **Impact:** observed lead times are an artifact of the simulation. The policy uses the declared `LeadTimeDays`, and the reconciliation report lists purchase orders that never close.
- **Check:** `sql/02_sanity_checks.sql` §6 (declared vs. observed lead time) and §5 (oldest open order).
- **Status:** ✅ **Confirmed** (2026-11-26). Across 35,075 received PO lines, observed lead time averages 1.45 days (min 1, max 3) against 9.95 declared. Only 9 lines are open, the oldest from the last simulated day, so in this backup no order stays open forever.

## N-5 · Purchasing inflates itself; on-hand never catches up

- **Predicted from master:** the receipt `UPDATE` of `Warehouse.StockItemHoldings` does not filter on the order being received, so on-hand and ledger should drift apart.
- **Found in the data:** they do drift apart — none of the 227 items reconcile — but the ledger is not the faulty side. Receipts in `Warehouse.StockItemTransactions` match the purchase-order lines exactly (8,489 of 8,491 orders; the other 2 are still open). The inflation is in the purchases themselves: 3,151 million units bought against 41.6 million sold, with yearly purchases growing from 8.5 million (2013) to 427 million (2025) while the number of orders stays near 610 a year.
- **Root cause (chain):**
  1. Order lines that cannot be picked are never closed and pile up (N-7): about 1.48 million units by the end of 2024.
  2. `PlaceSupplierOrders` (N-3) subtracts those units as *allocated* every day: inventory position = on hand + on order − allocated.
  3. Allocated only grows, so each day the rule finds a bigger shortfall and orders more: ~1.57 million units a day in 2025 × the ordering days ≈ the 427 million bought that year.
  4. `QuantityOnHand` does not rise with those receipts (143 million on hand vs. 3,110 million in the ledger), so the old lines never find stock and the loop continues.
- **Impact:** neither the historical purchases nor `QuantityOnHand` describe a sane policy. Phase 3 replays both the baseline rule and the proposed policy in simulation, driven only by demand from order lines, with its own stock.
- **Check:** `sql/02_sanity_checks.sql` §7–§8, `sql/10_ledger_by_transaction_type.sql`, and the never-picked query in N-7.
- **Status:** ✅ **Root cause found** (2026-12-01). Item by item, the never-picked backlog and over-buying (units bought per unit ordered) correlate at 0.935 across the 227 items (`sql/14_stock_position_and_reconciliation.sql` check 2).

## N-6 · Backorders move lines, they don't duplicate them

- When an order cannot be fully picked, [InvoicePickedOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/InvoicePickedOrders.sql) creates a backorder with the same `OrderDate` and moves the unpicked lines to it.
- **Impact:** summing `Sales.OrderLines.Quantity` by `Sales.Orders.OrderDate` gives unconstrained demand without double counting. Invoice lines would understate demand whenever stock ran out.
- **Check:** `sql/12_demand_views.sql` checks 1–2.
- **Status:** ✅ **Confirmed** (2026-12-01). The demand views add up to exactly the 43,406,636 units in `Sales.OrderLines`, and the yearly gap between ordered and invoiced units equals the never-picked units of N-7 (e.g. 33,548 in 2013).

## N-7 · Some order lines are never picked

- `PickStockForCustomerOrders` picks a line only when available stock covers it. Lines that never find stock stay open forever: 288 lines in 2013, rising to 1,673 in 2025, for about 1.85 million units over the whole history.
- **Impact:** they feed the purchasing loop in N-5. For demand they are still real customer requests, so the Phase 1 demand view keeps them (unconstrained demand), while the simulation treats them as demand on their order date, not as permanent allocations.
- **Check:** order lines with `PickingCompletedWhen IS NULL`, by order year.
- **Status:** ✅ **Confirmed** (2026-12-01).

## N-8 · The baseline's reorder levels ignore demand

- `Warehouse.StockItemHoldings` sets `ReorderLevel` and `TargetStockLevel` far below what items sell. Item 192 sells about 1,321 units a week with a reorder level of 20 and a target of 50; the best-selling items look the same.
- **Impact:** replaying WWI's rule with these parameters would run out of stock almost every week, so beating it proves nothing. Phase 3 compares the proposed policy against two baselines: WWI's rule as it is, and a reasonable one (order enough to cover the last four weeks of demand plus the lead time).
- **Check:** `sql/14_stock_position_and_reconciliation.sql` check 3.
- **Status:** ✅ **Confirmed** (2026-12-01).
