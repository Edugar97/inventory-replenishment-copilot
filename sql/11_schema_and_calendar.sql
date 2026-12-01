/*
  Phase 1 - Step 2: Project schema, as-of date and calendar
  ----------------------------------------------------------
  Everything this project builds lives in its own schema, rpl, so WideWorldImporters'
  own objects are never touched.

  * rpl.v_as_of  : "today" for the whole project = last order date in the data (decision D-003).
  * rpl.Calendar : one row per day from the first order to one year after the as-of date
                   (the future part is for forecasts). Re-run this script after extending the data.

  Run once (F5). Safe to re-run.
*/
USE WideWorldImporters;
GO

IF SCHEMA_ID(N'rpl') IS NULL
    EXEC (N'CREATE SCHEMA rpl AUTHORIZATION dbo;');
GO

-- As-of date (D-003): never GETDATE().
CREATE OR ALTER VIEW rpl.v_as_of
AS
SELECT MAX(o.OrderDate) AS as_of_date
FROM Sales.Orders AS o;
GO

-- Calendar table. Weeks start on Monday (1900-01-01 was a Monday), independent of SET DATEFIRST.
DROP TABLE IF EXISTS rpl.Calendar;
CREATE TABLE rpl.Calendar
(
    calendar_date date    NOT NULL CONSTRAINT PK_rpl_Calendar PRIMARY KEY,
    week_start    date    NOT NULL,
    year_number   int     NOT NULL,
    month_number  tinyint NOT NULL,
    iso_weekday   tinyint NOT NULL,  -- 1 = Monday ... 7 = Sunday
    is_weekend    bit     NOT NULL,
    is_future     bit     NOT NULL   -- after the as-of date
);
GO

DECLARE @first date = (SELECT MIN(OrderDate) FROM Sales.Orders);
DECLARE @as_of date = (SELECT as_of_date FROM rpl.v_as_of);
DECLARE @last  date = DATEADD(YEAR, 1, @as_of);

WITH tally AS (
    SELECT TOP (DATEDIFF(DAY, @first, @last) + 1)
           ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n
    FROM sys.all_objects AS a
    CROSS JOIN sys.all_objects AS b
),
days AS (
    SELECT DATEADD(DAY, n, @first) AS d FROM tally
)
INSERT rpl.Calendar (calendar_date, week_start, year_number, month_number, iso_weekday, is_weekend, is_future)
SELECT d,
       CAST(DATEADD(DAY, (DATEDIFF(DAY, '19000101', d) / 7) * 7, '19000101') AS date),
       YEAR(d),
       MONTH(d),
       DATEDIFF(DAY, '19000101', d) % 7 + 1,
       CASE WHEN DATEDIFF(DAY, '19000101', d) % 7 >= 5 THEN 1 ELSE 0 END,
       CASE WHEN d > @as_of THEN 1 ELSE 0 END
FROM days;
GO

-- Checks: expect first_date 2013-01-01, as_of 2026-11-24, weeks starting on Monday.
SELECT (SELECT as_of_date FROM rpl.v_as_of) AS as_of_date,
       MIN(calendar_date) AS first_date,
       MAX(calendar_date) AS last_date,
       COUNT(*)           AS days,
       SUM(CASE WHEN is_future = 1 THEN 1 ELSE 0 END) AS future_days
FROM rpl.Calendar;

SELECT TOP (8) calendar_date, DATENAME(WEEKDAY, calendar_date) AS day_name, week_start, iso_weekday, is_weekend
FROM rpl.Calendar
ORDER BY calendar_date;
GO
