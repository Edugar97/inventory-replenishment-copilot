# Design decisions

Running log of decisions and their rationale, newest last.

## D-001 · Extend the sample data to the current date

- **Context:** the backup ends on 2016-05-31. Microsoft ships a procedure, `DataLoadSimulation.PopulateDataToCurrentDate`, that simulates every missing day.
- **Options:** (A) run it up to yesterday; (B) keep 2013-01-01 → 2016-05-31 and treat 2016-05-31 as "today".
- **Decision:** A. "What should we order this week?" only reads naturally with current dates, and ten more years of history give the backtests more windows.
- **Guardrails:** the extension script stops if the backup contains the revised generator, whose volume compounds every year ([N-1](data-notes.md#n-1--two-revisions-of-the-generator)); a repair script handles the known failure at the end of the run ([microsoft/sql-server-samples#1275](https://github.com/microsoft/sql-server-samples/issues/1275)). The generator is random, so published results come from this repository's snapshot, not from a re-run.

## D-002 · Hosted demo is read-only

Streamlit Community Cloud cannot reach a local SQL Server and its file system is not persistent. The public demo reads a committed DuckDB/Parquet snapshot; purchase-order drafts and approvals run against the local SQL Server, where the MCP agent writes them.

## D-003 · "Today" comes from the data, not the clock

Every view, forecast and recommendation takes its as-of date from the data (the last order date), never from `GETDATE()`. The snapshot then gives the same answer to "this week" whenever it is opened, and results stay reproducible.
