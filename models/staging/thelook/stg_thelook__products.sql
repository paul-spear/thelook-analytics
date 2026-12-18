with source as (

  select * from {{ source('thelook', 'products') }}

),

renamed as (

  select
    -- keys
    id as product_id,
    distribution_center_id,

    -- attributes
    name as product_name,
    brand,
    category,
    department,
    sku,

    -- money (USD): the source stores FLOAT64, money belongs in NUMERIC
    cast(cost as numeric) as cost,
    cast(retail_price as numeric) as retail_price,

    -- timestamps (UTC)
    updated_at,

    -- load metadata
    _sim_date,
    _loaded_at

  from source

)

select * from renamed
