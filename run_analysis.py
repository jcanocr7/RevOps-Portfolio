"""
run_analysis.py
---------------
Utility script to run all SQL analyses against the local CSV data using DuckDB.

What it does:
- Loads the 4 core CSVs from the `data/` folder into DuckDB as views
  (customers, subscriptions, usage_events, sales_touches).
- For each SQL file in `sql/`, checks for a DuckDB-native override in
  `sql/duckdb/` first.  If none exists, falls back to the original SQL
  with a lightweight Postgres → DuckDB text transform.
- Executes the query and writes the result to `data/processed/<name>.csv`.

The original SQL files in `sql/` remain pure Postgres and are never modified.

Usage (from the project root):
> pip install duckdb pandas
> python run_analysis.py
"""

from pathlib import Path

import duckdb
import pandas as pd


ROOT_DIR = Path(__file__).parent
DATA_DIR = ROOT_DIR / "data"
SQL_DIR = ROOT_DIR / "sql"
DUCKDB_SQL_DIR = SQL_DIR / "duckdb"
PROCESSED_DIR = DATA_DIR / "processed"


def init_duckdb() -> duckdb.DuckDBPyConnection:
    """Create an in-memory DuckDB connection and register CSV views."""
    con = duckdb.connect(database=":memory:")

    csv_files = {
        "customers": DATA_DIR / "customers.csv",
        "subscriptions": DATA_DIR / "subscriptions.csv",
        "usage_events": DATA_DIR / "usage_events.csv",
        "sales_touches": DATA_DIR / "sales_touches.csv",
    }

    for view_name, path in csv_files.items():
        if not path.exists():
            raise FileNotFoundError(f"Expected CSV not found: {path}")
        con.execute(
            f"CREATE OR REPLACE VIEW {view_name} AS "
            f"SELECT * FROM read_csv_auto('{path.as_posix()}')"
        )

    return con


def get_sql_for_file(sql_path: Path) -> str:
    """Return DuckDB-compatible SQL for a given query file.

    Prefers a hand-written DuckDB override in sql/duckdb/<name>.sql.
    Falls back to a simple text transform of the Postgres original.
    """
    override = DUCKDB_SQL_DIR / sql_path.name
    if override.exists():
        return override.read_text(encoding="utf-8")

    # Lightweight Postgres → DuckDB transform (only covers trivial cases)
    sql = sql_path.read_text(encoding="utf-8")
    sql = sql.replace("TO_CHAR(", "strftime(").replace("'YYYY-MM'", "'%Y-%m'")
    return sql


def run_sql_files(con: duckdb.DuckDBPyConnection) -> None:
    """Execute each SQL file in sql/ and write results to data/processed/."""
    PROCESSED_DIR.mkdir(parents=True, exist_ok=True)

    sql_files = sorted(
        p for p in SQL_DIR.glob("*.sql") if p.name != "schema.sql"
    )

    for sql_path in sql_files:
        print(f"\n=== Running {sql_path.name} ===")
        sql_text = get_sql_for_file(sql_path)

        try:
            df = con.execute(sql_text).fetch_df()
        except Exception as e:
            print(f"  ERROR: {e}")
            continue

        output_name = sql_path.with_suffix(".csv").name
        output_path = PROCESSED_DIR / output_name
        df.to_csv(output_path, index=False)
        print(f"  -> {len(df)} rows -> {output_path}")


def main() -> None:
    print("Initializing DuckDB and loading CSV data...")
    con = init_duckdb()

    print("Running SQL analyses from 'sql/' ...")
    run_sql_files(con)

    print("\nDone. Processed CSVs are in 'data/processed/'.")


if __name__ == "__main__":
    main()

