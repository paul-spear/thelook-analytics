"""Replay the frozen theLook copy into raw_thelook, one simulated day per run.

Usage:
    python simulator/replay.py init --start 2026-06-01 --late-rate 0.02   # tables + history
    python simulator/replay.py run --days 3                               # next 3 days
    python simulator/replay.py status                                     # simulated clock

--late-rate is fixed at init and stored in _sim_state, so every run uses the same value.

The project comes from --project or the GCP_PROJECT environment variable.
"""

import argparse
import datetime as dt
import os
import sys
from pathlib import Path
from string import Template

from google.cloud import bigquery

SQL_DIR = Path(__file__).parent / "sql"
SOURCE_DATASET = "thelook_source"  # frozen copy; the simulator never reads the public data
RAW_DATASET = "raw_thelook"
MAX_BYTES_BILLED = 2 * 10**9  # per script; a day touches well under 1 GB


def render(path: Path, project: str) -> str:
    return Template(path.read_text()).substitute(
        project=project, source=SOURCE_DATASET, raw=RAW_DATASET
    )


def run_script(client: bigquery.Client, sql: str, params: list) -> None:
    config = bigquery.QueryJobConfig(
        query_parameters=params, maximum_bytes_billed=MAX_BYTES_BILLED
    )
    client.query(sql, job_config=config).result()


def run_folder(client: bigquery.Client, project: str, folder: str, params: list) -> None:
    for path in sorted((SQL_DIR / folder).glob("*.sql")):
        print(f"  {folder}/{path.name}")
        run_script(client, render(path, project), params)


def get_state(client: bigquery.Client, project: str) -> tuple[dt.date | None, float]:
    """The last landed day and the late rate chosen at init."""
    rows = list(client.query(
        f"select sim_date, ifnull(late_rate, 0) as late_rate "
        f"from `{project}.{RAW_DATASET}._sim_state` order by sim_date desc limit 1"
    ).result())
    return (rows[0].sim_date, rows[0].late_rate) if rows else (None, 0.0)


def set_state(client: bigquery.Client, project: str, sim_date: dt.date, late_rate: float) -> None:
    run_script(
        client,
        f"""
        delete from `{project}.{RAW_DATASET}._sim_state` where true;
        insert into `{project}.{RAW_DATASET}._sim_state` (sim_date, updated_at, late_rate)
        values (@sim_date, current_timestamp(), @late_rate);
        """,
        [bigquery.ScalarQueryParameter("sim_date", "DATE", sim_date),
         bigquery.ScalarQueryParameter("late_rate", "FLOAT64", late_rate)],
    )


def horizon(client: bigquery.Client, project: str) -> dt.date:
    """Last day the frozen copy covers: the day it was copied."""
    table = client.get_table(f"{project}.{SOURCE_DATASET}.orders")
    return table.created.date() - dt.timedelta(days=1)


def cmd_init(client: bigquery.Client, project: str, start: dt.date, late_rate: float) -> None:
    print(f"Initialising {project}.{RAW_DATASET}, history before {start}, late rate {late_rate}")
    run_folder(client, project, "init",
               [bigquery.ScalarQueryParameter("start_date", "DATE", start),
                bigquery.ScalarQueryParameter("late_rate", "FLOAT64", late_rate)])
    set_state(client, project, start - dt.timedelta(days=1), late_rate)
    print(f"Done. Next run lands {start}.")


def cmd_run(client: bigquery.Client, project: str, days: int) -> None:
    last, late_rate = get_state(client, project)
    if last is None:
        sys.exit("No simulator state found. Run `init` first.")
    limit = horizon(client, project)
    for _ in range(days):
        sim_date = last + dt.timedelta(days=1)
        if sim_date > limit:
            print(f"Reached the end of the frozen data ({limit}). Stopping.")
            break
        print(f"Landing {sim_date}")
        run_folder(client, project, "daily",
                   [bigquery.ScalarQueryParameter("sim_date", "DATE", sim_date),
                    bigquery.ScalarQueryParameter("late_rate", "FLOAT64", late_rate)])
        set_state(client, project, sim_date, late_rate)  # only after every file succeeded
        last = sim_date


def cmd_status(client: bigquery.Client, project: str) -> None:
    last, late_rate = get_state(client, project)
    print(f"Last landed day: {last}")
    print(f"Late rate:       {late_rate}")
    print(f"Data runs out:   {horizon(client, project)}")


def rate(value: str) -> float:
    """argparse type for a share between 0 and 1."""
    share = float(value)
    if not 0 <= share <= 1:
        raise argparse.ArgumentTypeError(f"must be between 0 and 1, got {value}")
    return share


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--project", default=os.environ.get("GCP_PROJECT"))
    sub = parser.add_subparsers(dest="command", required=True)
    init = sub.add_parser("init", help="create tables and load history")
    init.add_argument("--start", type=dt.date.fromisoformat, required=True)
    init.add_argument("--late-rate", type=rate, default=0.0,
                      help="share of order item status changes delivered 1-3 days late")
    run = sub.add_parser("run", help="land the next N simulated days")
    run.add_argument("--days", type=int, default=1)
    sub.add_parser("status", help="show the simulated clock")
    args = parser.parse_args()

    if not args.project:
        sys.exit("Set --project or the GCP_PROJECT environment variable.")
    client = bigquery.Client(project=args.project)

    if args.command == "init":
        cmd_init(client, args.project, args.start, args.late_rate)
    elif args.command == "run":
        cmd_run(client, args.project, args.days)
    else:
        cmd_status(client, args.project)


if __name__ == "__main__":
    main()
