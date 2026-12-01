/*
  Phase 0 - Step 2b: Repair after the data extension (only if needed)
  ---------------------------------------------------------------------
  Run this only if 01_extend_data_to_current_date.sql
    a) ended with "Setting SYSTEM_VERSIONING to ON failed because history table
       'WideWorldImporters.Warehouse.ColdRoomTemperatures_Archive' contains invalid records
       with end of period set before start" (microsoft/sql-server-samples#1275), or
    b) was cancelled before it finished.

  If you cancelled the run, first close the query window of the cancelled run and answer
  "No" when SSMS asks whether to commit the open transaction. Until then its locks block
  this script.

  What it does (safe to run more than once):
    1. Deletes cold-room sensor history rows whose period ends before it starts. The
       generator writes them; this project never reads sensor data.
    2. Re-enables system versioning on the 17 temporal tables the generator switches off,
       skipping tables that are already fine and reporting any table it cannot fix.
    3. Reseeds the sequences and re-applies row-level security, as the generator does.
    4. Shows the final state: every row should read SYSTEM_VERSIONED_TEMPORAL_TABLE.
*/
USE WideWorldImporters;
GO
SET NOCOUNT ON;

-- 1. Invalid cold-room history rows (the history table only accepts deletes while versioning is off).
IF EXISTS (SELECT 1
           FROM sys.tables
           WHERE object_id = OBJECT_ID(N'Warehouse.ColdRoomTemperatures')
             AND temporal_type <> 2)
BEGIN
    DECLARE @Removed int;
    -- Dynamic SQL: the DELETE is only compiled when versioning is really off.
    EXEC sys.sp_executesql
        N'DELETE FROM Warehouse.ColdRoomTemperatures_Archive WHERE ValidTo < ValidFrom;
          SET @Rows = @@ROWCOUNT;',
        N'@Rows int OUTPUT',
        @Rows = @Removed OUTPUT;
    PRINT CONCAT(N'Removed ', @Removed, N' invalid rows from Warehouse.ColdRoomTemperatures_Archive.');
END;
GO

-- 2. Re-enable system versioning where it is missing (same table list and steps as
--    DataLoadSimulation.ReactivateTemporalTablesAfterDataLoad, but idempotent).
DECLARE @Tables TABLE (SchemaName sysname NOT NULL, TableName sysname NOT NULL);
INSERT @Tables (SchemaName, TableName)
VALUES (N'Application', N'Cities'),          (N'Application', N'Countries'),
       (N'Application', N'DeliveryMethods'), (N'Application', N'PaymentMethods'),
       (N'Application', N'People'),          (N'Application', N'StateProvinces'),
       (N'Application', N'TransactionTypes'),
       (N'Purchasing',  N'SupplierCategories'), (N'Purchasing', N'Suppliers'),
       (N'Sales',       N'BuyingGroups'),       (N'Sales',      N'CustomerCategories'),
       (N'Sales',       N'Customers'),
       (N'Warehouse',   N'ColdRoomTemperatures'), (N'Warehouse', N'Colors'),
       (N'Warehouse',   N'PackageTypes'),         (N'Warehouse', N'StockGroups'),
       (N'Warehouse',   N'StockItems');

DECLARE @Schema sysname, @Table sysname, @FullName nvarchar(300), @ObjectId int, @Sql nvarchar(max);

DECLARE table_cursor CURSOR LOCAL FAST_FORWARD FOR
    SELECT SchemaName, TableName FROM @Tables;

OPEN table_cursor;
FETCH NEXT FROM table_cursor INTO @Schema, @Table;

WHILE @@FETCH_STATUS = 0
BEGIN
    SET @FullName = QUOTENAME(@Schema) + N'.' + QUOTENAME(@Table);
    SET @ObjectId = OBJECT_ID(@FullName);

    BEGIN TRY
        -- Trigger the generator adds while versioning is off.
        SET @Sql = N'DROP TRIGGER IF EXISTS ' + QUOTENAME(@Schema) + N'.'
                 + QUOTENAME(N'TR_' + @Schema + N'_' + @Table + N'_DataLoad_Modify') + N';';
        EXEC sys.sp_executesql @Sql;

        IF NOT EXISTS (SELECT 1 FROM sys.periods WHERE object_id = @ObjectId)
        BEGIN
            SET @Sql = N'ALTER TABLE ' + @FullName + N' ADD PERIOD FOR SYSTEM_TIME ([ValidFrom], [ValidTo]);';
            EXEC sys.sp_executesql @Sql;
        END;

        IF (SELECT temporal_type FROM sys.tables WHERE object_id = @ObjectId) <> 2
        BEGIN
            SET @Sql = N'ALTER TABLE ' + @FullName + N' SET (SYSTEM_VERSIONING = ON (HISTORY_TABLE = '
                     + QUOTENAME(@Schema) + N'.' + QUOTENAME(@Table + N'_Archive')
                     + N', DATA_CONSISTENCY_CHECK = ON));';
            BEGIN TRY
                EXEC sys.sp_executesql @Sql;
            END TRY
            BEGIN CATCH
                -- Sensor history is not used by this project: accept it as it is.
                IF @Table <> N'ColdRoomTemperatures'
                BEGIN
                    THROW;
                END;
                SET @Sql = REPLACE(@Sql, N'DATA_CONSISTENCY_CHECK = ON', N'DATA_CONSISTENCY_CHECK = OFF');
                EXEC sys.sp_executesql @Sql;
                PRINT N'Note: ' + @FullName + N' re-enabled without the data consistency check.';
            END CATCH;
            PRINT N'System versioning re-enabled on ' + @FullName + N'.';
        END;
    END TRY
    BEGIN CATCH
        PRINT N'FAILED on ' + @FullName + N': ' + ERROR_MESSAGE();
    END CATCH;

    FETCH NEXT FROM table_cursor INTO @Schema, @Table;
END;

CLOSE table_cursor;
DEALLOCATE table_cursor;
GO

-- 3. Sequences and row-level security, as the generator does at the end of a run.
EXEC Sequences.ReseedAllSequences;
EXEC [Application].Configuration_ApplyRowLevelSecurity;
GO

-- 4. Final state: expect 17 rows, all SYSTEM_VERSIONED_TEMPORAL_TABLE.
SELECT s.name AS schema_name, t.name AS table_name, t.temporal_type_desc
FROM sys.tables AS t
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
WHERE EXISTS (SELECT 1
              FROM sys.tables AS h
              WHERE h.schema_id = t.schema_id
                AND h.name = t.name + N'_Archive')
ORDER BY s.name, t.name;
GO
