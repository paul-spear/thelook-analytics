with source as (

  select * from {{ source('thelook', 'events') }}

),

renamed as (

  select
    -- keys
    id as event_id,
    session_id,
    user_id,

    -- attributes
    event_type,
    sequence_number as event_sequence,
    uri as page_path,
    browser,
    traffic_source,
    user_id is null as is_anonymous,

    -- visitor location
    ip_address,
    city,
    state,
    postal_code,

    -- timestamps (UTC)
    created_at as event_at,

    -- load metadata
    _sim_date,
    _loaded_at

  from source

)

select * from renamed
