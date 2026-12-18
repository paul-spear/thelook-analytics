with source as (

  select * from {{ source('thelook', 'orders_changes') }}

),

renamed as (

  select
    -- keys
    order_id,
    user_id,

    -- attributes
    lower(status) as order_status,
    num_of_item as item_count,

    -- timestamps (UTC)
    created_at as order_created_at,
    updated_at as status_changed_at,

    -- load metadata
    _sim_date,
    _loaded_at

  from source

)

select * from renamed
-- the same status change can be delivered twice: keep the first arrival
qualify row_number() over (
  partition by order_id, order_status, status_changed_at
  order by _loaded_at
) = 1
