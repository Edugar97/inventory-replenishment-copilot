/*
  Phase 1 - Step 1: Where does the stock-ledger inflation come from?
  -------------------------------------------------------------------
  02_sanity_checks.sql showed the ledger (Warehouse.StockItemTransactions) adding up to
  ~3,110 million units against ~143 million on hand. These queries break the ledger down
  so the defect can be located before any view is built on top of it (docs/data-notes.md, N-5).
  Read-only; runs in seconds.
*/
USE WideWorldImporters;
GO

-- 1. Ledger by transaction type: which movement carries the inflation?
SELECT tt.TransactionTypeName,
       COUNT_BIG(*)                              AS movements,
       SUM(sit.Quantity)                         AS total_quantity,
       AVG(sit.Quantity)                         AS avg_quantity,
       MIN(sit.Quantity)                         AS min_quantity,
       MAX(sit.Quantity)                         AS max_quantity,
       CAST(MIN(sit.TransactionOccurredWhen) AS date) AS first_date,
       CAST(MAX(sit.TransactionOccurredWhen) AS date) AS last_date
FROM Warehouse.StockItemTransactions AS sit
JOIN [Application].TransactionTypes  AS tt ON tt.TransactionTypeID = sit.TransactionTypeID
GROUP BY tt.TransactionTypeName
ORDER BY ABS(SUM(sit.Quantity)) DESC;

-- 2. Receipts: ledger vs. what the purchase orders say was received.
--    If the ledger is right, both columns match for every purchase order.
WITH ledger_receipts AS (
    SELECT sit.PurchaseOrderID, SUM(sit.Quantity) AS ledger_units, COUNT_BIG(*) AS ledger_rows
    FROM Warehouse.StockItemTransactions AS sit
    WHERE sit.PurchaseOrderID IS NOT NULL
    GROUP BY sit.PurchaseOrderID
),
po_receipts AS (
    SELECT pol.PurchaseOrderID,
           SUM(CAST(pol.ReceivedOuters AS bigint) * si.QuantityPerOuter) AS po_units,
           COUNT_BIG(*) AS po_lines
    FROM Purchasing.PurchaseOrderLines AS pol
    JOIN Warehouse.StockItems AS si ON si.StockItemID = pol.StockItemID
    GROUP BY pol.PurchaseOrderID
)
SELECT COUNT(*)                                                       AS purchase_orders,
       SUM(CASE WHEN l.ledger_units = p.po_units THEN 1 ELSE 0 END)  AS orders_matching,
       SUM(COALESCE(l.ledger_units, 0))                               AS ledger_units,
       SUM(p.po_units)                                                AS po_units,
       SUM(COALESCE(l.ledger_rows, 0))                                AS ledger_rows,
       SUM(p.po_lines)                                                AS po_lines
FROM po_receipts AS p
LEFT JOIN ledger_receipts AS l ON l.PurchaseOrderID = p.PurchaseOrderID;

-- 3. Same comparison by year: when did the gap start, and does it grow?
WITH ledger_receipts AS (
    SELECT sit.PurchaseOrderID, SUM(sit.Quantity) AS ledger_units
    FROM Warehouse.StockItemTransactions AS sit
    WHERE sit.PurchaseOrderID IS NOT NULL
    GROUP BY sit.PurchaseOrderID
),
po_receipts AS (
    SELECT pol.PurchaseOrderID,
           SUM(CAST(pol.ReceivedOuters AS bigint) * si.QuantityPerOuter) AS po_units
    FROM Purchasing.PurchaseOrderLines AS pol
    JOIN Warehouse.StockItems AS si ON si.StockItemID = pol.StockItemID
    GROUP BY pol.PurchaseOrderID
)
SELECT YEAR(po.OrderDate)               AS order_year,
       COUNT(*)                         AS purchase_orders,
       SUM(COALESCE(l.ledger_units, 0)) AS ledger_units,
       SUM(p.po_units)                  AS po_units
FROM po_receipts AS p
JOIN Purchasing.PurchaseOrders AS po ON po.PurchaseOrderID = p.PurchaseOrderID
LEFT JOIN ledger_receipts AS l ON l.PurchaseOrderID = p.PurchaseOrderID
GROUP BY YEAR(po.OrderDate)
ORDER BY order_year;
GO
