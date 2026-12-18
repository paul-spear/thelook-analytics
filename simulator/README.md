# Change simulator

Replays theLook into `raw_thelook` one simulated day per run, mutating rows so SCD2 and
incremental logic downstream are exercised. Built in Phase 1 of the guide.

## Usage

```bash
export GCP_PROJECT=thelook-analytics-512220
.venv/bin/python simulator/replay.py init --start 2026-06-01 --late-rate 0.02   # once
.venv/bin/python simulator/replay.py run --days 3        # land the next 3 days
.venv/bin/python simulator/replay.py status              # simulated clock and late rate
```

`init` recreates history and resets the clock to the day before `--start`. The late rate is
chosen at `init` and stored in `_sim_state`; every `run` reads it from there, so it cannot
change mid-replay (a change would lose or double late rows).

## How it works

| Piece | What it does |
| --- | --- |
| `thelook_source` dataset | Frozen copy of `bigquery-public-data.thelook_ecommerce`, taken 2026-10-26. The public dataset is regenerated daily (rows appear and disappear), so the simulator only ever reads this copy. |
| `_sim_state` | One row: the last simulated day that finished, and the late rate. Advanced only after every daily file succeeds. |
| `sql/init/*.sql` | Run once by `init`, in file order: create tables, load history before `--start` (stamped `_sim_date` = the day before). |
| `sql/daily/*.sql` | Run for each simulated day, in file order, with `@sim_date` and `@late_rate`. |
| Horizon | Replay stops at the day before the frozen copy was taken (2026-10-25). |

Every daily file is **idempotent**: it deletes rows for `@sim_date` and later, then inserts.
Rerunning a day, or rewinding `_sim_state` and replaying, gives identical results
(verified: same row count and fingerprint across all five landing tables for 2026-06-07,
late arrivals included, after a rewind and replay).

Two time columns on every landed row:

- `_sim_date`: the simulated day the row was loaded on.
- `_loaded_at`: wall-clock load time. Use it for incremental filters and freshness only.

## Raw tables

| Table | Pattern | Status |
| --- | --- | --- |
| `orders_changes` | Append-only change log, one row per status change, partitioned by `_sim_date` | Built |
| `users` | Full extract, replaced each run; moves and email changes applied from `_user_overrides` | Built |
| `products` | Full extract, replaced each run; price changes from `_product_overrides`, with `updated_at` | Built |
| `order_items_changes` | Append-only change log, one row per item status change, with late arrivals; partitioned by `_sim_date` | Built |
| `events` | Append-only, one row per web event, partitioned by `_sim_date` | Built |

## Mutations

Chosen with `farm_fingerprint`, so the same inputs always pick the same rows.

| Mutation | Rate | Detail |
| --- | --- | --- |
| User moves | 5 in 10,000 users per day | Address of another user, shuffled deterministically |
| Email changes | 2 in 10,000 users per day | `local+YYMMDD@domain` |
| Price changes | 20 in 10,000 products per day | -10% to +15% on the current price, compounding |
| Late order items | `--late-rate` (e.g. 0.02) of item status changes | Delivered 1-3 days late; `updated_at` keeps the real time, so late rows have `date(updated_at) < _sim_date` |

Daily mutations hash `id | sim_date | purpose`. Late arrivals hash `id | status` only, never
the date: the day that holds a row back and the day that releases it must agree.

Verified at 2% (2026-06-01 to 2026-06-07): 1.8-3.4% of each day's rows are late, never more
than 3 days; no (item, status) is duplicated; every status change up to 2026-06-04 is landed
(296,647 rows, matching the source exactly).

## Known quirks

Deliberately left in:

- A move keeps the old `latitude`/`longitude`, and a donor address can be in another country.
- In theLook itself, 30% of shipped order items have `shipped_at` before their own
  `created_at` (item creation times are random relative to the order). Raw keeps this as-is;
  Phase 2 staging must correct it before any SCD2 logic.
- Cancelled orders and items have no timestamps, so they never appear in the change logs.
- 46% of events are anonymous (`user_id` is null); every event has a `session_id`.

## Gotcha: inherited partition expiry

The project started in the BigQuery sandbox, which sets a 60-day default **partition**
expiry on datasets. Simulated dates are months old, so partitions inherited that expiry and
were deleted on write, silently. `raw_thelook` no longer has the default, and
`sql/init/00_tables.sql` clears it explicitly on each partitioned table. Do the same for any
new partitioned raw table.
