# Setup on Windows (Phase 0)

Target environment: Windows 11, SQL Server 2025 Developer, SSMS 22, Python 3.11–3.13.

## 1. Keep the repository out of OneDrive

Clone or create the repository in a local folder that OneDrive does not sync (for example `C:\dev\inventory-replenishment-copilot`). Syncing a virtual environment and Git's internal files makes OneDrive slow and causes file-lock errors.

## 2. Install SQL Server 2025 Developer

1. Download **SQL Server 2025 Developer** from <https://www.microsoft.com/sql-server/sql-server-downloads>.
2. Choose **Basic**. It installs the Enterprise Developer edition with Windows authentication and your account as administrator, plus ODBC Drivers 17 and 18.
3. The last screen shows the instance name. If it is not `MSSQLSERVER` (the default instance), set `SQL_SERVER=localhost\<instance>` in `.env` later.
4. Optional on a desktop PC — cap SQL Server's memory and start it only when you work:

   ```sql
   EXEC sys.sp_configure N'show advanced options', 1; RECONFIGURE;
   EXEC sys.sp_configure N'max server memory (MB)', 4096; RECONFIGURE;
   ```

   In `services.msc`, set **SQL Server (MSSQLSERVER)** to *Manual* and start it before each session.

## 3. Install SSMS 22

Install it from <https://learn.microsoft.com/ssms/install/install> (the download opens the Visual Studio Installer). Connect to `localhost` with Windows authentication and tick **Trust server certificate** (a local instance uses a self-signed certificate).

## 4. Restore and extend the database

1. Download `WideWorldImporters-Full.bak` from the `wide-world-importers-v1.0` release of [microsoft/sql-server-samples](https://github.com/microsoft/sql-server-samples/releases) and copy it to `C:\SQLBackups\`.
2. Run `sql/00_restore_wwi.sql`. The data should end on 2016-05-31.
3. In `sql/01_extend_data_to_current_date.sql`, run only the first query (pre-flight). If `generator_revision` says *original*, run the whole script and leave the PC on: it takes hours. If it says *revised*, stop and read [data notes N-1](data-notes.md#n-1--two-revisions-of-the-generator).
4. If the run ends with an error about `ColdRoomTemperatures_Archive`, or you had to cancel it, run `sql/01b_repair_after_extension.sql`.
5. Run `sql/02_sanity_checks.sql` and save the results: checks 6–8 open the Phase 1 reconciliation report.

## 5. Python environment

```powershell
py -3.13 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip
pip install -r requirements.txt
Copy-Item .env.example .env
python src\check_connection.py
```

If PowerShell refuses to run `Activate.ps1`, allow local scripts once with `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

`check_connection.py` prints the ODBC driver, the server edition and the date range of orders and purchase orders, and ends with `Connection OK.`

## 6. Git and GitHub

```powershell
git init -b main
git add .
git commit -m "Phase 0: environment setup"
```

Create an empty repository on GitHub (no README or license), then:

```powershell
git remote add origin https://github.com/<user>/inventory-replenishment-copilot.git
git push -u origin main
```
