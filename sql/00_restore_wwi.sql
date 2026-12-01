/*
  Phase 0 - Step 1: Restore WideWorldImporters
  ----------------------------------------------
  Before running:
    1. Download WideWorldImporters-Full.bak from the "wide-world-importers-v1.0" release of
       https://github.com/microsoft/sql-server-samples/releases
    2. Copy it to C:\SQLBackups\ (create the folder). Do not restore straight from Downloads,
       Desktop or OneDrive: the SQL Server service account cannot read your user profile and
       the restore fails with "Operating system error 5 (Access is denied)".
    3. Open this script in SSMS, connected to your local instance, and run it (F5).

  Data and log files go to the instance's default folders, so no paths need editing.
  The script refuses to overwrite an existing WideWorldImporters database: extending the
  data to the current date takes hours, and an accidental re-run must not wipe it.
*/
USE master;
GO

DECLARE @BackupFile nvarchar(260) = N'C:\SQLBackups\WideWorldImporters-Full.bak';  -- change if needed

IF DB_ID(N'WideWorldImporters') IS NOT NULL
BEGIN
    RAISERROR(N'WideWorldImporters already exists. Drop it first if you really want a fresh restore.', 16, 1);
    RETURN;
END;

DECLARE @DataPath nvarchar(260) = CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS nvarchar(260));
DECLARE @LogPath  nvarchar(260) = CAST(SERVERPROPERTY('InstanceDefaultLogPath')  AS nvarchar(260));
IF RIGHT(@DataPath, 1) <> N'\' SET @DataPath += N'\';
IF RIGHT(@LogPath, 1)  <> N'\' SET @LogPath  += N'\';

DECLARE @PrimaryFile  nvarchar(260) = @DataPath + N'WideWorldImporters.mdf';
DECLARE @UserDataFile nvarchar(260) = @DataPath + N'WideWorldImporters_UserData.ndf';
DECLARE @InMemoryDir  nvarchar(260) = @DataPath + N'WideWorldImporters_InMemory_Data_1';
DECLARE @LogFile      nvarchar(260) = @LogPath  + N'WideWorldImporters.ldf';

PRINT N'Backup file : ' + @BackupFile;
PRINT N'Data folder : ' + @DataPath;
PRINT N'Log folder  : ' + @LogPath;

-- Lists the files inside the backup; fails here if the .bak is missing or unreadable.
-- Expected logical names: WWI_Primary, WWI_UserData, WWI_Log, WWI_InMemory_Data_1.
RESTORE FILELISTONLY FROM DISK = @BackupFile;

RESTORE DATABASE WideWorldImporters
FROM DISK = @BackupFile
WITH MOVE N'WWI_Primary'         TO @PrimaryFile,
     MOVE N'WWI_UserData'        TO @UserDataFile,
     MOVE N'WWI_InMemory_Data_1' TO @InMemoryDir,
     MOVE N'WWI_Log'             TO @LogFile,
     STATS = 10;
GO

-- Development copy: simple recovery keeps the log small while the data is extended.
ALTER DATABASE WideWorldImporters SET RECOVERY SIMPLE;
GO

-- Quick verification: the original data ends on 2016-05-31.
SELECT name, compatibility_level, recovery_model_desc, state_desc
FROM sys.databases
WHERE name = N'WideWorldImporters';

SELECT MIN(OrderDate) AS first_order, MAX(OrderDate) AS last_order, COUNT_BIG(*) AS orders
FROM WideWorldImporters.Sales.Orders;
GO
