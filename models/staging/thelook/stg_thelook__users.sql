with source as (

  select * from {{ source('thelook', 'users') }}

),

renamed as (

  select
    -- keys
    id as user_id,

    -- attributes
    first_name,
    last_name,
    email,
    age,
    gender,
    traffic_source,

    -- current address (changes when a user moves)
    street_address,
    city,
    state,
    postal_code,
    country,
    latitude,
    longitude,

    -- timestamps (UTC)
    created_at as user_created_at,
    timestamp(_sim_date) as _extracted_at,

    -- load metadata
    _sim_date,
    _loaded_at

  from source

)

select * from renamed
