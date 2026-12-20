-- Fact table: Open Parking & Camera Violations (NYPD)
-- Grain: one row per open parking or camera violation summons (summons_number, controlled in staging model)

-- Make sure you have access to staging and its grain
WITH stg_violations AS (
    SELECT * FROM {{ ref('stg_open_camera_violations') }}
),

-- All the dimensions in their own CTEs for easy reference
dim_dates AS (
    SELECT * FROM {{ ref('dim_dates') }}
),

dim_time AS (
    SELECT * FROM {{ ref('dim_time') }}
),

dim_agency AS (
    SELECT * FROM {{ ref('dim_agency') }}
),

dim_precinct AS (
    SELECT * FROM {{ ref('dim_precinct') }}
),

dim_license_plate AS (
    SELECT * FROM {{ ref('dim_license_plate') }}
),

-- Derive the natural keys needed to join to dim_time and dim_precinct
-- (same parsing logic as those dimension models)
stg_prepped AS (
    SELECT
        *,
        SAFE_CAST(police_precinct AS INT64) AS precinct_num,
        CASE
            WHEN REGEXP_CONTAINS(violation_time, r'^(0[1-9]|1[0-2])[0-5][0-9][AP]$')
            THEN MOD(SAFE_CAST(SUBSTR(violation_time, 1, 2) AS INT64), 12)
                 + IF(RIGHT(violation_time, 1) = 'P', 12, 0)
        END AS violation_hour
    FROM stg_violations
),

-- Build initial CTE for fact table
fact AS (

    SELECT
        -- Fact's own surrogate key, from the grain (this is deduped in staging)
        {{ dbt_utils.generate_surrogate_key(['s.summons_number']) }} AS violation_key,
        -- Degenerate dimensions (business identifiers)
        s.summons_number,
        s.plate,
        -- Staging guarantees issue_date: a NULL key here is a bug
        issue_d.date_key AS issue_date_key,
        -- Many open summonses have no judgment yet -> unknown member
        CASE WHEN s.judgment_entry_date IS NULL THEN '-1' ELSE judg_d.date_key END AS judgement_entry_date_key,
        -- Unparseable violation times -> unknown member
        CASE WHEN s.violation_hour IS NULL THEN '-1' ELSE t.time_key END AS violation_time_key,
        -- Staging filters to NYPD, so agency always matches
        ag.agency_key AS issuing_agency_key,
        p.precinct_key,
        lp.license_key,

        -- Plus the data we're passing on right from staging -> fact table
        s.type_of_violation,
        s.violation_status,
        s.fine_amount,
        s.penalty_amount,
        s.interest_amount,
        s.reduction_amount,
        s.payment_amount,
        s.amount_due
    FROM stg_prepped s

    -- Left joins because you want all the rows from staging in the fact rep'd, with key information from dimensions
    -- JOIN ON the items that make up the surrogate key in the dimension
    LEFT JOIN dim_dates issue_d
        ON CAST(s.issue_date AS DATE) = issue_d.full_date
    LEFT JOIN dim_dates judg_d
        ON CAST(s.judgment_entry_date AS DATE) = judg_d.full_date

    LEFT JOIN dim_time t
        ON s.violation_hour = t.hour

    LEFT JOIN dim_agency ag
        ON s.agency_name = ag.agency_name

    -- IS NOT DISTINCT FROM so a NULL precinct matches the dim row
    LEFT JOIN dim_precinct p
        ON  s.borough      IS NOT DISTINCT FROM p.borough
        AND s.precinct_num IS NOT DISTINCT FROM p.police_precinct

    LEFT JOIN dim_license_plate lp
        ON  s.state        IS NOT DISTINCT FROM lp.state
        AND s.license_type IS NOT DISTINCT FROM lp.license_type
)

SELECT * FROM fact