/*
  Phase 1 - Step 3: Demand views
  -------------------------------
  Demand = what customers asked for, by order date (unconstrained), from Sales.OrderLines.
  Backorders move unpicked lines to a new order with the same OrderDate, so nothing is
  counted twice (N-6). Lines that were never picked still count as demand (N-7).

  * rpl.v_daily_demand        : item x day, only days with orders
  * rpl.v_daily_demand_filled : item x day with zeros, from the item's first order to the as-of date
  * rpl.v_weekly_demand       : item x week (Monday), zero-filled, complete weeks only

  Requires 11_schema_and_calendar.sql. Views are created in seconds; the checks take a little longer.
*/
USE WideWorldImporters;
GO

CREATE OR ALTER VIEW rpl.v_daily_demand
AS
SELECT ol.StockItemID           AS stock_item_id,
       o.OrderDate              AS demand_date,
       SUM(ol.Quantity)         AS units,
       COUNT_BIG(*)             AS order_lines,
       COUNT(DISTINCT o.OrderID) AS orders
FROM Sales.OrderLines AS ol
JOIN Sales.Orders     AS o ON o.OrderID = ol.OrderID
GROUP BY ol.StockItemID, o.OrderDate;
GO

CREATE OR ALTER VIEW rpl.v_daily_demand_filled
AS
WITH item_span AS (
    SELECT ol.StockItemID AS stock_item_id, MIN(o.OrderDate) AS first_demand_date
    FROM Sales.OrderLines AS ol
    JOIN Sales.Orders     AS o ON o.OrderID = ol.OrderID
    GROUP BY ol.StockItemID
)
SELECT s.stock_item_id,
       c.calendar_date                AS demand_date,
       c.week_start,
       c.iso_weekday,
       COALESCE(d.units, 0)           AS units,
       COALESCE(d.order_lines, 0)     AS order_lines
FROM item_span AS s
JOIN rpl.Calendar AS c
  ON c.calendar_date >= s.first_demand_date
 AND c.is_future = 0
LEFT JOIN rpl.v_daily_demand AS d
  ON d.stock_item_id = s.stock_item_id
 AND d.demand_date   = c.calendar_date;
GO

CREATE OR ALTER VIEW rpl.v_weekly_demand
AS
SELECT f.stock_item_id,
       f.week_start,
       SUM(f.units)       AS units,
       SUM(f.order_lines) AS order_lines,
       COUNT(*)           AS days_in_week
FROM rpl.v_daily_demand_filled AS f
GROUP BY f.stock_item_id, f.week_start
HAVING COUNT(*) = 7;   -- drops the item's first partial week and the current partial week
GO

/* ---------------------------------------------------------------- checks */

-- 1. Totals must match Sales.OrderLines exactly (no double counting).
SELECT (SELECT SUM(CAST(Quantity AS bigint)) FROM Sales.OrderLines) AS order_line_units,
       (SELECT SUM(CAST(units AS bigint)) FROM rpl.v_daily_demand)  AS daily_view_units,
       (SELECT SUM(CAST(units AS bigint)) FROM rpl.v_daily_demand_filled) AS filled_view_units;

-- 2. N-6: demand (order lines) vs. what was invoiced, by year. Invoices should be lower
--    only by the lines that were never picked (N-7).
WITH ordered AS (
    SELECT YEAR(o.OrderDate) AS yr, SUM(CAST(ol.Quantity AS bigint)) AS units_ordered
    FROM Sales.OrderLines AS ol JOIN Sales.Orders AS o ON o.OrderID = ol.OrderID
    GROUP BY YEAR(o.OrderDate)
),
invoiced AS (
    SELECT YEAR(o.OrderDate) AS yr, SUM(CAST(il.Quantity AS bigint)) AS units_invoiced
    FROM Sales.InvoiceLines AS il
    JOIN Sales.Invoices AS i ON i.InvoiceID = il.InvoiceID
    JOIN Sales.Orders   AS o ON o.OrderID   = i.OrderID
    GROUP BY YEAR(o.OrderDate)
),
backorders AS (
    SELECT YEAR(OrderDate) AS yr, COUNT(*) AS backorder_orders
    FROM Sales.Orders
    WHERE OrderID IN (SELECT BackorderOrderID FROM Sales.Orders WHERE BackorderOrderID IS NOT NULL)
    GROUP BY YEAR(OrderDate)
)
SELECT o.yr, o.units_ordered, i.units_invoiced, o.units_ordered - i.units_invoiced AS not_invoiced,
       COALESCE(b.backorder_orders, 0) AS backorder_orders
FROM ordered AS o
LEFT JOIN invoiced   AS i ON i.yr = o.yr
LEFT JOIN backorders AS b ON b.yr = o.yr
ORDER BY o.yr;

-- 3. Weekday profile (N-2): Saturday should be about half of a weekday, Sunday zero.
SELECT f.iso_weekday,
       DATENAME(WEEKDAY, MIN(f.demand_date)) AS day_name,
       AVG(CAST(f.units AS decimal(18, 2)))  AS avg_units_per_item_day,
       AVG(CASE WHEN f.units > 0 THEN 1.0 ELSE 0.0 END) AS share_of_days_with_demand
FROM rpl.v_daily_demand_filled AS f
GROUP BY f.iso_weekday
ORDER BY f.iso_weekday;

-- 4. Intermittency preview (N-2): share of zero days, daily vs. weekly, over the last 3 years.
DECLARE @from date = (SELECT DATEADD(YEAR, -3, as_of_date) FROM rpl.v_as_of);
SELECT 'daily (Mon-Sat)' AS grain,
       AVG(CASE WHEN units = 0 THEN 1.0 ELSE 0.0 END) AS share_zero_periods
FROM rpl.v_daily_demand_filled
WHERE demand_date >= @from AND iso_weekday <= 6
UNION ALL
SELECT 'weekly',
       AVG(CASE WHEN units = 0 THEN 1.0 ELSE 0.0 END)
FROM rpl.v_weekly_demand
WHERE week_start >= @from;
GO
