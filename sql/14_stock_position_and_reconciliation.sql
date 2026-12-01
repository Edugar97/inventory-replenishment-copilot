/*
  Phase 1 - Step 5: Stock position and reconciliation report
  -----------------------------------------------------------
  * rpl.v_stock_reconciliation : per item, on-hand vs. ledger, the ledger split by movement type,
                                 receipts checked against purchase orders, and never-picked demand.
                                 This is the reconciliation report of Phase 1 (N-5, N-7).
  * rpl.v_stock_position       : per item, the numbers a buyer looks at, with recent demand and the
                                 position WWI's own reorder rule uses (N-3). On-hand is shown as-is
                                 but flagged: the reconciliation shows it cannot be trusted.

  Requires 11, 12 and 13.
*/
USE WideWorldImporters;
GO

CREATE OR ALTER VIEW rpl.v_stock_reconciliation
AS
WITH ledger AS (
    SELECT sit.StockItemID AS stock_item_id,
           SUM(sit.Quantity) AS ledger_balance,
           SUM(CASE WHEN tt.TransactionTypeName = N'Stock Receipt' THEN sit.Quantity ELSE 0 END) AS ledger_receipts,
           SUM(CASE WHEN tt.TransactionTypeName = N'Stock Issue'   THEN sit.Quantity ELSE 0 END) AS ledger_issues,
           SUM(CASE WHEN tt.TransactionTypeName NOT IN (N'Stock Receipt', N'Stock Issue')
                    THEN sit.Quantity ELSE 0 END)                                             AS ledger_adjustments
    FROM Warehouse.StockItemTransactions AS sit
    JOIN [Application].TransactionTypes  AS tt ON tt.TransactionTypeID = sit.TransactionTypeID
    GROUP BY sit.StockItemID
),
po_received AS (
    SELECT pol.StockItemID AS stock_item_id,
           SUM(CAST(pol.ReceivedOuters AS bigint) * si.QuantityPerOuter) AS po_units_received
    FROM Purchasing.PurchaseOrderLines AS pol
    JOIN Warehouse.StockItems          AS si ON si.StockItemID = pol.StockItemID
    GROUP BY pol.StockItemID
),
demand AS (
    SELECT ol.StockItemID AS stock_item_id,
           SUM(CAST(ol.Quantity AS bigint))                                                   AS units_ordered,
           SUM(CASE WHEN ol.PickingCompletedWhen IS NULL THEN CAST(ol.Quantity AS bigint) ELSE 0 END) AS units_never_picked
    FROM Sales.OrderLines AS ol
    GROUP BY ol.StockItemID
)
SELECT si.StockItemID                                         AS stock_item_id,
       si.StockItemName                                       AS stock_item_name,
       h.QuantityOnHand                                       AS on_hand,
       COALESCE(l.ledger_balance, 0)                          AS ledger_balance,
       h.QuantityOnHand - COALESCE(l.ledger_balance, 0)       AS on_hand_minus_ledger,
       COALESCE(l.ledger_receipts, 0)                         AS ledger_receipts,
       COALESCE(p.po_units_received, 0)                       AS po_units_received,
       COALESCE(l.ledger_receipts, 0) - COALESCE(p.po_units_received, 0) AS receipts_minus_po,
       COALESCE(l.ledger_issues, 0)                           AS ledger_issues,
       COALESCE(l.ledger_adjustments, 0)                      AS ledger_adjustments,
       COALESCE(d.units_ordered, 0)                           AS units_ordered,
       COALESCE(d.units_never_picked, 0)                      AS units_never_picked,
       CASE WHEN COALESCE(d.units_ordered, 0) = 0 THEN NULL
            ELSE CAST(COALESCE(l.ledger_receipts, 0) / d.units_ordered AS decimal(18, 1))
       END                                                    AS bought_per_unit_ordered,
       CASE WHEN h.QuantityOnHand = COALESCE(l.ledger_balance, 0)         THEN N'Reconciled'
            WHEN COALESCE(l.ledger_receipts, 0) <> COALESCE(p.po_units_received, 0)
                                                                          THEN N'Ledger receipts differ from POs'
            ELSE N'On-hand differs from a ledger that matches the POs'
       END                                                    AS finding
FROM Warehouse.StockItems         AS si
JOIN Warehouse.StockItemHoldings  AS h ON h.StockItemID = si.StockItemID
LEFT JOIN ledger                  AS l ON l.stock_item_id = si.StockItemID
LEFT JOIN po_received             AS p ON p.stock_item_id = si.StockItemID
LEFT JOIN demand                  AS d ON d.stock_item_id = si.StockItemID;
GO

CREATE OR ALTER VIEW rpl.v_stock_position
AS
WITH recent AS (
    SELECT f.stock_item_id,
           SUM(f.units) / 13.0 AS avg_weekly_units_13w
    FROM rpl.v_daily_demand_filled AS f
    CROSS JOIN rpl.v_as_of AS a
    WHERE f.demand_date > DATEADD(WEEK, -13, a.as_of_date)
    GROUP BY f.stock_item_id
),
on_order AS (
    SELECT stock_item_id, SUM(units_pending) AS units_on_order
    FROM rpl.v_open_po_lines
    GROUP BY stock_item_id
),
allocated AS (
    SELECT StockItemID AS stock_item_id, SUM(CAST(Quantity AS bigint)) AS units_allocated
    FROM Sales.OrderLines
    WHERE PickingCompletedWhen IS NULL
    GROUP BY StockItemID
)
SELECT si.StockItemID                       AS stock_item_id,
       si.StockItemName                     AS stock_item_name,
       si.SupplierID                        AS supplier_id,
       si.QuantityPerOuter                  AS pack_size,
       si.LeadTimeDays                      AS lead_time_days,
       si.IsChillerStock                    AS is_chiller,
       h.QuantityOnHand                     AS on_hand_reported,
       CAST(1 AS bit)                       AS on_hand_unreliable,   -- see rpl.v_stock_reconciliation
       COALESCE(oo.units_on_order, 0)       AS units_on_order,
       COALESCE(al.units_allocated, 0)      AS units_allocated,
       h.QuantityOnHand + COALESCE(oo.units_on_order, 0) - COALESCE(al.units_allocated, 0)
                                            AS wwi_inventory_position,  -- what PlaceSupplierOrders uses (N-3)
       h.ReorderLevel                       AS reorder_level,
       h.TargetStockLevel                   AS target_stock_level,
       CAST(COALESCE(r.avg_weekly_units_13w, 0) AS decimal(18, 1)) AS avg_weekly_units_13w,
       h.LastCostPrice                      AS last_cost_price,
       si.UnitPrice                         AS unit_price
FROM Warehouse.StockItems        AS si
JOIN Warehouse.StockItemHoldings AS h  ON h.StockItemID      = si.StockItemID
LEFT JOIN recent                 AS r  ON r.stock_item_id    = si.StockItemID
LEFT JOIN on_order               AS oo ON oo.stock_item_id   = si.StockItemID
LEFT JOIN allocated              AS al ON al.stock_item_id   = si.StockItemID;
GO

/* ---------------------------------------------------------------- checks */

-- 1. Reconciliation summary: how many items fall in each finding.
SELECT finding,
       COUNT(*)                         AS items,
       SUM(CAST(on_hand AS bigint))     AS on_hand,
       SUM(ledger_balance)              AS ledger_balance,
       SUM(ledger_receipts)             AS ledger_receipts,
       SUM(ledger_issues)               AS ledger_issues,
       SUM(units_never_picked)          AS units_never_picked
FROM rpl.v_stock_reconciliation
GROUP BY finding;

-- 2. Does over-buying follow the never-picked backlog? (N-5 root cause, item by item)
SELECT TOP (15) stock_item_id, stock_item_name, units_ordered, units_never_picked,
       ledger_receipts, bought_per_unit_ordered, on_hand
FROM rpl.v_stock_reconciliation
ORDER BY bought_per_unit_ordered DESC;

SELECT CAST(AVG(CAST(units_never_picked AS float)) AS decimal(18, 1)) AS avg_never_picked,
       CAST(AVG(CAST(bought_per_unit_ordered AS float)) AS decimal(18, 1)) AS avg_bought_per_unit_ordered,
       -- correlation between backlog and over-buying across items
       CAST((AVG(CAST(units_never_picked AS float) * CAST(bought_per_unit_ordered AS float))
             - AVG(CAST(units_never_picked AS float)) * AVG(CAST(bought_per_unit_ordered AS float)))
            / NULLIF(STDEVP(CAST(units_never_picked AS float)) * STDEVP(CAST(bought_per_unit_ordered AS float)), 0)
            AS decimal(5, 3)) AS correlation
FROM rpl.v_stock_reconciliation;

-- 3. Stock position: a buyer's view, items with the largest recent demand first.
SELECT TOP (15) stock_item_id, stock_item_name, pack_size, lead_time_days,
       on_hand_reported, units_on_order, units_allocated, wwi_inventory_position,
       reorder_level, target_stock_level, avg_weekly_units_13w
FROM rpl.v_stock_position
ORDER BY avg_weekly_units_13w DESC;
GO
