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
- **Status:** to confirm.

## N-2 · Demand is random by design

- Each order has 2–5 lines. Each line picks a stock item at random and orders 1–10 outer packs (`QuantityPerOuter × (1 + FLOOR(RAND() × 10))`). Saturdays run at 50 % and Sundays at 0 % of a weekday ([CreateCustomerOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/CreateCustomerOrders.sql)).
- **Impact:** items have no individual demand pattern beyond those rules. With about 227 items and a similar number of order lines per weekday, each item sells on roughly two weekdays out of three: daily series look intermittent, weekly series look smooth. Phase 2 must classify demand at the granularity orders are actually placed (weekly) and report honestly whether any model beats a simple average.
- **Check:** Phase 1 demand view — share of zero-demand days, ADI and CV² per item.
- **Status:** to confirm.

## N-3 · The baseline policy to beat

- [PlaceSupplierOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/PlaceSupplierOrders.sql) runs every day (its weekday guard is always true). Inventory position = on hand + on order − quantity allocated to unpicked order lines. Below `ReorderLevel`, it orders up to `TargetStockLevel` in whole outers, one purchase order per supplier, expected on the order date + the longest lead time on that order.
- The rounding is `CEILING(int / int)`: integer division truncates first, so it actually rounds down and under-orders by up to one outer.
- **Impact:** Phase 3 replays this exact rule, quirk included, as the baseline to compare against.
- **Check:** Phase 3 — replay the rule over history and compare with the purchase orders in the data.
- **Status:** to confirm.

## N-4 · Receipts ignore the lead time

- [ReceivePurchaseOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/ReceivePurchaseOrders.sql) runs on weekdays at 07:00 and receives every open order whose `ExpectedDeliveryDate >= today` — the comparison is reversed. Orders arrive the next weekday whatever `LeadTimeDays` says, and an order whose expected date has passed is never received.
- **Impact:** observed lead times are an artifact of the simulation. The policy uses the declared `LeadTimeDays`, and the reconciliation report lists purchase orders that never close.
- **Check:** `sql/02_sanity_checks.sql` §6 (declared vs. observed lead time) and §5 (oldest open order).
- **Status:** to confirm.

## N-5 · On-hand drifts away from the stock ledger

- In the same procedure, the `UPDATE` of `Warehouse.StockItemHoldings` joins every purchase-order line of each item but does not filter on the order being received. Each receipt adds an arbitrary past quantity to every item with purchase history, while `Warehouse.StockItemTransactions` records only the real receipt.
- **Impact:** `QuantityOnHand` should sit well above what the ledger supports, and the inflated stock means fewer reorders and almost no backorders. The Phase 1 reconciliation report sizes the gap; later phases rebuild stock from the ledger and replay both policies in simulation instead of trusting `QuantityOnHand`.
- **Check:** `sql/02_sanity_checks.sql` §7–§8.
- **Status:** to confirm.

## N-6 · Backorders move lines, they don't duplicate them

- When an order cannot be fully picked, [InvoicePickedOrders](https://github.com/microsoft/sql-server-samples/blob/master/samples/databases/wide-world-importers/wwi-ssdt/wwi-ssdt/DataLoadSimulation/Stored%20Procedures/InvoicePickedOrders.sql) creates a backorder with the same `OrderDate` and moves the unpicked lines to it.
- **Impact:** summing `Sales.OrderLines.Quantity` by `Sales.Orders.OrderDate` gives unconstrained demand without double counting. Invoice lines would understate demand whenever stock ran out.
- **Check:** Phase 1 demand view — order-line totals vs. invoice-line totals.
- **Status:** to confirm.
