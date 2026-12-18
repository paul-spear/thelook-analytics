with source as (

  select * from {{ source('thelook', 'order_items_changes') }}

),

renamed as (

  select
    -- keys
    id as order_item_id,
    order_id,
    user_id,
    product_id,
    inventory_item_id,

    -- attributes
    lower(status) as item_status,
    cast(sale_price as numeric) as sale_price,

    -- timestamps (UTC)
    created_at as item_created_at,
    updated_at as status_changed_at,

    -- load metadata
    _sim_date,
    _loaded_at

  from source

),

deduplicated as (

  select * from renamed
  -- the same status change can be delivered twice: keep the first arrival
  qualify row_number() over (
    partition by order_item_id, item_status, status_changed_at
    order by _loaded_at
  ) = 1

)

select
  *,
  -- Lifecycle position. Order an item's history by this, not by status_changed_at:
  -- the source's item created_at is unreliable (see is_created_at_unreliable).
  case item_status
    when 'processing' then 1
    when 'shipped' then 2
    when 'complete' then 3
    when 'returned' then 4
  end as status_rank,
  -- Source quirk: about 30% of items have created_at after a later status, because
  -- the generator sets item creation times independently of the order's lifecycle.
  item_created_at > min(status_changed_at) over (partition by order_item_id)
    as is_created_at_unreliable
from deduplicated
