-- Change log for one simulated day: order item status changes delivered on @sim_date.
-- Delete-then-insert makes the day idempotent; ">=" also clears later days after a rewind.
--
-- Late arrivals: a share (@late_rate) of status changes is delivered 1-3 days after it
-- happened. Late rows keep their real updated_at, so for them date(updated_at) < _sim_date.
-- The late decision hashes only the row's identity (item id + status), never @sim_date, so
-- the day that holds a row back and the day that releases it always agree.
delete from `${project}.${raw}.order_items_changes`
where _sim_date >= @sim_date;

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
  -- delays are at most 3 days, so only the last 4 days can land today
  where date(e.event_ts) between date_sub(@sim_date, interval 3 day) and @sim_date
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
  @sim_date as _sim_date,
  current_timestamp() as _loaded_at
from item_events
where
  (not is_late and date(event_ts) = @sim_date)
  or (is_late and date_add(date(event_ts), interval delay_days day) = @sim_date);
