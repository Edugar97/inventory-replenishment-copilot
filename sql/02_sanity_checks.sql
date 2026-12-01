/*
  Phase 0 - Step 3: Sanity checks
  ---------------------------------
  Run after the data extension (it also works right after the restore).
  Checks 1-5 confirm the environment; each says what to expect.
  Checks 6-8 are measurements, not pass/fail: they test predictions that docs/data-notes.md
  makes from the generator's source code (N-4 and N-5). Note the results: they open the
  Phase 1 reconciliation report.
*/
USE WideWorldImporters;
GO

-- 1. Environment. Expect an edition containing "Developer", version 17.x, SIMPLE recovery.
--    generator_revision: see docs/data-notes.md (N-1).
SELECT CAST(SERVERPROPERTY('Edition') AS nvarchar(128))        AS edition,
       CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(128)) AS product_version,
       d.recovery_model_desc                                    AS recovery_model,
       d.compatibility_level,
       CASE WHEN OBJECT_ID(N'DataLoadSimulation.SeasonVariation') IS NULL
            THEN N'original (flat volume)'
            ELSE N'revised (volume compounds every year)'
       END                                                      AS generator_revision
FROM sys.databases AS d
WHERE d.database_id = DB_ID();

-- 2. Date range and volume. After the extension, the last dates should be yesterday or close to it.
SELECT 'Sales.Orders' AS source, MIN(OrderDate) AS first_date, MAX(OrderDate) AS last_date,
       COUNT_BIG(*) AS row_count
FROM Sales.Orders
UNION ALL
SELECT 'Purchasing.PurchaseOrders', MIN(OrderDate), MAX(OrderDate), COUNT_BIG(*)
FROM Purchasing.PurchaseOrders
UNION ALL
SELECT 'Warehouse.StockItemTransactions',
       CAST(MIN(TransactionOccurredWhen) AS date), CAST(MAX(TransactionOccurredWhen) AS date), COUNT_BIG(*)
FROM Warehouse.StockItemTransactions;

-- 3. Temporal tables left switched off by the generator. Expect 0; otherwise run 01b_repair_after_extension.sql.
SELECT COUNT(*) AS temporal_tables_still_disabled
FROM sys.tables AS t
WHERE t.temporal_type <> 2
  AND EXISTS (SELECT 1
              FROM sys.tables AS h
              WHERE h.schema_id = t.schema_id
                AND h.name = t.name + N'_Archive');

-- 4. Fields the replenishment policy depends on. Expect zeros in the three problem columns.
SELECT COUNT(*)                                                   AS stock_items,
       SUM(CASE WHEN si.LeadTimeDays <= 0 THEN 1 ELSE 0 END)     AS non_positive_lead_time,
       SUM(CASE WHEN si.QuantityPerOuter <= 0 THEN 1 ELSE 0 END) AS non_positive_pack_size,
       SUM(CASE WHEN h.StockItemID IS NULL THEN 1 ELSE 0 END)    AS missing_holding_row,
       MIN(si.LeadTimeDays)     AS min_lead_time_days,
       MAX(si.LeadTimeDays)     AS max_lead_time_days,
       MIN(si.QuantityPerOuter) AS min_pack_size,
       MAX(si.QuantityPerOuter) AS max_pack_size
FROM Warehouse.StockItems AS si
LEFT JOIN Warehouse.StockItemHoldings AS h ON h.StockItemID = si.StockItemID;

-- 5. Open purchase-order lines, in outers and units. oldest_open_order far in the past means
--    purchase orders that are never received (N-4).
SELECT COUNT(*)                                                         AS open_po_lines,
       SUM(pol.OrderedOuters - pol.ReceivedOuters)                      AS outers_pending,
       SUM((pol.OrderedOuters - pol.ReceivedOuters) * si.QuantityPerOuter) AS units_pending,
       MIN(po.OrderDate)                                                AS oldest_open_order
FROM Purchasing.PurchaseOrderLines AS pol
JOIN Purchasing.PurchaseOrders AS po ON po.PurchaseOrderID = pol.PurchaseOrderID
JOIN Warehouse.StockItems      AS si ON si.StockItemID     = pol.StockItemID
WHERE pol.IsOrderLineFinalized = 0;

-- 6. Declared vs. observed supplier lead time (N-4). The code predicts observed lead times of
--    1-3 days, well below the declared LeadTimeDays.
SELECT COUNT(*)                                                                       AS received_po_lines,
       AVG(CAST(si.LeadTimeDays AS decimal(9, 2)))                                    AS avg_declared_days,
       AVG(CAST(DATEDIFF(DAY, po.OrderDate, pol.LastReceiptDate) AS decimal(9, 2)))   AS avg_observed_days,
       MIN(DATEDIFF(DAY, po.OrderDate, pol.LastReceiptDate))                          AS min_observed_days,
       MAX(DATEDIFF(DAY, po.OrderDate, pol.LastReceiptDate))                          AS max_observed_days
FROM Purchasing.PurchaseOrderLines AS pol
JOIN Purchasing.PurchaseOrders AS po ON po.PurchaseOrderID = pol.PurchaseOrderID
JOIN Warehouse.StockItems      AS si ON si.StockItemID     = pol.StockItemID
WHERE pol.LastReceiptDate IS NOT NULL;

-- 7. Stock ledger vs. on-hand, summary (N-5). The code predicts on-hand well above the ledger.
WITH ledger AS (
    SELECT StockItemID, SUM(Quantity) AS ledger_quantity
    FROM Warehouse.StockItemTransactions
    GROUP BY StockItemID
)
SELECT COUNT(*)                                                                     AS stock_items,
       SUM(CASE WHEN h.QuantityOnHand =  COALESCE(l.ledger_quantity, 0) THEN 1 ELSE 0 END) AS items_matching,
       SUM(CASE WHEN h.QuantityOnHand <> COALESCE(l.ledger_quantity, 0) THEN 1 ELSE 0 END) AS items_with_difference,
       SUM(CAST(h.QuantityOnHand AS bigint))                                        AS total_on_hand,
       SUM(COALESCE(l.ledger_quantity, 0))                                          AS total_ledger
FROM Warehouse.StockItemHoldings AS h
LEFT JOIN ledger AS l ON l.StockItemID = h.StockItemID;

-- 8. The 20 largest differences, item by item.
WITH ledger AS (
    SELECT StockItemID, SUM(Quantity) AS ledger_quantity
    FROM Warehouse.StockItemTransactions
    GROUP BY StockItemID
)
SELECT TOP (20)
       h.StockItemID,
       si.StockItemName,
       h.QuantityOnHand,
       COALESCE(l.ledger_quantity, 0)                    AS ledger_quantity,
       h.QuantityOnHand - COALESCE(l.ledger_quantity, 0) AS difference
FROM Warehouse.StockItemHoldings AS h
JOIN Warehouse.StockItems AS si ON si.StockItemID = h.StockItemID
LEFT JOIN ledger AS l ON l.StockItemID = h.StockItemID
ORDER BY ABS(h.QuantityOnHand - COALESCE(l.ledger_quantity, 0)) DESC;
GO
