/*
  Phase 0 - Step 2: Extend the sample data up to yesterday
  ----------------------------------------------------------
  The restored data ends on 2016-05-31. DataLoadSimulation.PopulateDataToCurrentDate
  simulates every missing day (orders, picking, invoices, purchase orders, receipts and
  stock movements), one committed transaction per day, from the last order date to yesterday.

  Read before running:
    * Ten years of data take hours. Start it when the PC can stay on, with sleep disabled.
      Progress is printed as "Processing <day> ... Days Remaining".
    * Do NOT cancel it. Days already processed stay committed, but cancelling skips the
      clean-up the generator runs at the end (temporal tables, sequences).
    * If it ends with "Setting SYSTEM_VERSIONING to ON failed ... ColdRoomTemperatures_Archive"
      (known issue microsoft/sql-server-samples#1275), or if you had to cancel it, run
      01b_repair_after_extension.sql. The generated data is kept either way.
    * Running it again later only adds the days missing since the last run.
    * The generator is random: your figures will not match anyone else's.

  Monitor progress from a second query window (read-only):
      SELECT MAX(OrderDate) AS generated_up_to FROM WideWorldImporters.Sales.Orders WITH (NOLOCK);
*/
USE WideWorldImporters;
GO

-- 1. Pre-flight: where the data ends, how many days will be generated and which generator revision
--    the backup contains (see docs/data-notes.md, N-1).
SELECT MAX(OrderDate)                                                AS last_order_date,
       DATEDIFF(DAY, MAX(OrderDate), CAST(SYSDATETIME() AS date)) - 1 AS days_to_generate,
       CASE WHEN OBJECT_ID(N'DataLoadSimulation.SeasonVariation') IS NULL
            THEN N'original (flat volume)'
            ELSE N'revised (volume compounds every year)'
       END                                                           AS generator_revision
FROM Sales.Orders;
GO

-- 2. Faster commits while generating (Microsoft's own tip for this procedure; development copy only).
--    Reverted in step 4.
ALTER DATABASE WideWorldImporters SET DELAYED_DURABILITY = FORCED;
GO

-- 3. Generate the data with Microsoft's documented parameters.
--    Guard: the revised generator multiplies order volume roughly 10-35x over ten years, which means
--    a run measured in days. Read docs/data-notes.md (N-1) before setting @AllowRevisedGenerator = 1.
DECLARE @AllowRevisedGenerator bit = 0;

IF OBJECT_ID(N'DataLoadSimulation.SeasonVariation') IS NOT NULL AND @AllowRevisedGenerator = 0
BEGIN
    RAISERROR(N'This backup contains the revised data generator. Read docs/data-notes.md (N-1) before extending.', 16, 1);
    RETURN;
END;

EXECUTE DataLoadSimulation.PopulateDataToCurrentDate
    @AverageNumberOfCustomerOrdersPerDay = 60,
    @SaturdayPercentageOfNormalWorkDay   = 50,
    @SundayPercentageOfNormalWorkDay     = 0,
    @IsSilentMode                        = 1,
    @AreDatesPrinted                     = 1;
GO

-- 4. Back to normal durability (runs even if step 3 failed).
ALTER DATABASE WideWorldImporters SET DELAYED_DURABILITY = DISABLED;
GO

-- 5. Result: last_order should be yesterday.
SELECT MIN(OrderDate) AS first_order, MAX(OrderDate) AS last_order, COUNT_BIG(*) AS orders
FROM Sales.Orders;
GO
