"""Database access shared by every phase of the project.

Connection settings come from environment variables (see .env.example). Windows
authentication is used, so no user name or password is stored anywhere.
"""

from __future__ import annotations

import os
from functools import lru_cache

import pandas as pd
import pyodbc
from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL, Engine

load_dotenv()

# Newest first: SQL Server 2025 setup installs both.
SUPPORTED_DRIVERS = ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server")


class ConnectionSetupError(RuntimeError):
    """The local environment is missing something needed to reach SQL Server."""


def resolve_driver() -> str:
    """Return the configured ODBC driver, or the newest supported one installed."""
    installed = pyodbc.drivers()
    configured = os.getenv("SQL_DRIVER", "").strip()
    if configured:
        if configured not in installed:
            raise ConnectionSetupError(
                f"ODBC driver '{configured}' is not installed. "
                f"Installed drivers: {', '.join(installed) or 'none'}."
            )
        return configured
    for driver in SUPPORTED_DRIVERS:
        if driver in installed:
            return driver
    raise ConnectionSetupError(
        "No SQL Server ODBC driver found. Install 'ODBC Driver 18 for SQL Server' "
        f"(SQL Server setup includes it). Installed drivers: {', '.join(installed) or 'none'}."
    )


def connection_string() -> str:
    """ODBC connection string for the configured instance and database."""
    return (
        f"DRIVER={{{resolve_driver()}}};"
        f"SERVER={os.getenv('SQL_SERVER', 'localhost')};"
        f"DATABASE={os.getenv('SQL_DATABASE', 'WideWorldImporters')};"
        "Trusted_Connection=yes;"
        f"TrustServerCertificate={os.getenv('SQL_TRUST_CERT', 'yes')};"
    )


@lru_cache(maxsize=1)
def get_engine() -> Engine:
    """One SQLAlchemy engine per process, on top of pyodbc."""
    url = URL.create("mssql+pyodbc", query={"odbc_connect": connection_string()})
    return create_engine(url)


def read_sql(query: str, **params: object) -> pd.DataFrame:
    """Run a query and return a DataFrame. Use :name placeholders for parameters."""
    with get_engine().connect() as conn:
        return pd.read_sql(text(query), conn, params=params or None)
