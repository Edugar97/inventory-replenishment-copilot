/*
  Phase 1 - Step 4: Open purchase orders and supplier lead times
  ---------------------------------------------------------------
  * rpl.v_open_po_lines : purchase-order lines still to be received, in units, with age at the as-of date
  * rpl.v_lead_times    : per item, declared LeadTimeDays vs. observed receipt delay (N-4)

  Requires 11_schema_and_calendar.sql.
*/
USE WideWorldImporters;
GO

CREATE OR ALTER VIEW rpl.v_open_po_lines
AS
SELECT pol.PurchaseOrderLineID                                   AS po_line_id,
       po.PurchaseOrderID                                        AS po_id,
       po.SupplierID                                             AS supplier_id,
       pol.StockItemID                                           AS stock_item_id,
       po.OrderDate                                              AS order_date,
       po.ExpectedDeliveryDate                                   AS expected_date,
       pol.OrderedOuters - pol.ReceivedOuters                    AS outers_pending,
       (pol.OrderedOuters - pol.ReceivedOuters) * si.QuantityPerOuter AS units_pending,
       DATEDIFF(DAY, po.OrderDate, a.as_of_date)                 AS days_open,
       CASE WHEN po.ExpectedDeliveryDate < a.as_of_date THEN 1 ELSE 0 END AS is_overdue
FROM Purchasing.PurchaseOrderLines AS pol
JOIN Purchasing.PurchaseOrders     AS po ON po.PurchaseOrderID = pol.PurchaseOrderID
JOIN Warehouse.StockItems          AS si ON si.StockItemID     = pol.StockItemID
CROSS JOIN rpl.v_as_of             AS a
WHERE pol.IsOrderLineFinalized = 0;
GO

CREATE OR ALTER VIEW rpl.v_lead_times
AS
WITH received AS (
    SELECT pol.StockItemID AS stock_item_id,
           DATEDIFF(DAY, po.OrderDate, pol.LastReceiptDate) AS observed_days,
           pol.LastReceiptDate
    FROM Purchasing.PurchaseOrderLines AS pol
    JOIN Purchasing.PurchaseOrders     AS po ON po.PurchaseOrderID = pol.PurchaseOrderID
    WHERE pol.LastReceiptDate IS NOT NULL
)
SELECT si.StockItemID                                   AS stock_item_id,
       si.SupplierID                                    AS supplier_id,
       si.LeadTimeDays                                  AS declared_days,
       COUNT(r.observed_days)                           AS received_lines,
       AVG(CAST(r.observed_days AS decimal(9, 2)))      AS observed_avg_days,
       MIN(r.observed_days)                             AS observed_min_days,
       MAX(r.observed_days)                             AS observed_max_days,
       STDEV(r.observed_days)                           AS observed_stdev_days,
       MAX(r.LastReceiptDate)                           AS last_receipt_date
FROM Warehouse.StockItems AS si
LEFT JOIN received        AS r ON r.stock_item_id = si.StockItemID
GROUP BY si.StockItemID, si.SupplierID, si.LeadTimeDays;
GO

/* ---------------------------------------------------------------- checks */

-- 1. Open lines: expect few, all recent (N-4).
SELECT COUNT(*) AS open_lines, SUM(units_pending) AS units_pending,
       MAX(days_open) AS max_days_open, SUM(is_overdue) AS overdue_lines
FROM rpl.v_open_po_lines;

-- 2. Lead times by supplier: declared vs. observed.
SELECT s.SupplierName,
       COUNT(*)                                        AS items,
       AVG(CAST(lt.declared_days AS decimal(9, 2)))    AS avg_declared_days,
       AVG(lt.observed_avg_days)                       AS avg_observed_days,
       MAX(lt.observed_max_days)                       AS max_observed_days,
       SUM(lt.received_lines)                          AS received_lines
FROM rpl.v_lead_times      AS lt
JOIN Purchasing.Suppliers  AS s ON s.SupplierID = lt.supplier_id
GROUP BY s.SupplierName
ORDER BY s.SupplierName;

-- 3. Observed delay by weekday of the order: Friday-Sunday orders should take longer (received Monday).
SELECT DATENAME(WEEKDAY, po.OrderDate) AS order_weekday,
       COUNT(*) AS received_lines,
       AVG(CAST(DATEDIFF(DAY, po.OrderDate, pol.LastReceiptDate) AS decimal(9, 2))) AS avg_observed_days
FROM Purchasing.PurchaseOrderLines AS pol
JOIN Purchasing.PurchaseOrders     AS po ON po.PurchaseOrderID = pol.PurchaseOrderID
WHERE pol.LastReceiptDate IS NOT NULL
GROUP BY DATENAME(WEEKDAY, po.OrderDate), DATEPART(WEEKDAY, po.OrderDate)
ORDER BY DATEPART(WEEKDAY, po.OrderDate);
GO
