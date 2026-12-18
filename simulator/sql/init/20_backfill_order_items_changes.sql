-- One-off history load: every order item status change delivered before the simulation start.
-- Rows are stamped as loaded on the day before @start_date.
-- Late rows whose delivery day falls on or after @start_date are left out here; the daily
-- file lands them. is_late and delay_days must stay identical to daily/11_order_items_changes.sql.
delete from `${project}.${raw}.order_items_changes` where _sim_date < @start_date;

insert into `${project}.${raw}.order_items_changes`
with item_events as (
  select
    oi.id,
    oi.order_id,
    oi.user_id,
    oi.product_id,
    oi.inventory_item_id,
    oi.sale_price,
    oi.created_at,
    e.status,
    e.event_ts,
    mod(abs(farm_fingerprint(format('%d|%s|late', oi.id, e.status))), 10000)
      < @late_rate * 10000 as is_late,
    1 + mod(abs(farm_fingerprint(format('%d|%s|delay', oi.id, e.status))), 3) as delay_days
  from `${project}.${source}.order_items` as oi,
    unnest([
      struct('Processing' as status, oi.created_at as event_ts),
      struct('Shipped', oi.shipped_at),
      struct('Complete', oi.delivered_at),
      struct('Returned', oi.returned_at)
    ]) as e
  where date(e.event_ts) < @start_date
)

select
  id,
  order_id,
  user_id,
  product_id,
  inventory_item_id,
  sale_price,
  created_at,
  status,
  event_ts as updated_at,
  date_sub(@start_date, interval 1 day) as _sim_date,
  current_timestamp() as _loaded_at
from item_events
where
  not is_late
  or date_add(date(event_ts), interval delay_days day) < @start_date;
