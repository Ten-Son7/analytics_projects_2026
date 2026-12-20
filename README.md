# Complaints vs. Enforcement: NYC 311 Parking & Traffic Complaints vs. Open Parking and Camera Violations

**CIS 9440 – Data Warehousing & Analytics (Group 6)**
Tenzin Sonam · William Guevara Tabora · Yonglin Mei · Kevin Ochoa

An end-to-end ELT pipeline and Kimball-style dimensional warehouse that tests whether NYC 311 complaint volume for parking and traffic issues lines up with actual open parking and camera violations across precincts and boroughs.

---

## Table of Contents

- [Project Overview](#project-overview)
- [Key Metrics](#key-metrics)
- [Data Sources](#data-sources)
- [Architecture](#architecture)
- [Dimensional Model](#dimensional-model)
- [Repository Structure](#repository-structure)
- [Getting Started](#getting-started)
- [Analysis & Dashboard](#analysis--dashboard)
- [Key Findings](#key-findings)
- [Limitations](#limitations)
- [Challenges & Lessons Learned](#challenges--lessons-learned)
- [Team](#team)

---

## Project Overview

New Yorkers file thousands of 311 complaints each year about blocked driveways and illegal parking, while the NYPD issues parking and camera summonses on the same streets. This project asks whether those two signals match up.

Questions we set out to answer:

- How do complaint and violation counts compare across precincts and boroughs?
- Are the top 10 precincts by 311 complaint volume the same as the top 10 by open violations?
- How have complaint and violation volumes changed over time and by day of the week?
- What share of open violations involve license plates registered in the Tri-State Area (NY, NJ, CT)?

**Potential stakeholders:** NYPD precinct commanders and traffic enforcement leadership, NYC DOT, City Council members and community boards, and residents who rely on 311.

## Key Metrics

| Metric | Definition |
|---|---|
| Total Complaints | Parking- and traffic-related 311 service requests handled by the NYPD |
| Total Violations | Open parking and camera violation summonses issued by the NYPD |
| Complaint-to-Violation Ratio | Total complaints ÷ total open violations, by precinct and borough, compared with the citywide ratio |
| Top 10 Precinct Rankings & Overlap | Highest-volume precincts for each measure and how many appear in both lists |
| Tri-State Violation Percentage | Share of open violations tied to NY, NJ, or CT plates |

## Data Sources

| Dataset | Description | Link |
|---|---|---|
| 311 Service Requests (2020–present) | Non-emergency requests submitted to NYC 311: complaint type and descriptor, created/closed dates, status, location, borough, police precinct, channel | [NYC Open Data](https://data.cityofnewyork.us/d/erm2-nwe9) |
| Open Parking and Camera Violations | Open (unpaid or unresolved) summonses: summons number, plate, registration state, license type, violation type, issue date/time, precinct, county, issuing agency, and fine/penalty/interest/payment/amount-due values | [NYC Open Data](https://data.cityofnewyork.us/d/nc67-uf89) |

## Architecture

The pipeline follows the **ELT (Extract, Load, Transform)** pattern: data is loaded into BigQuery unchanged, and all transformation happens inside the warehouse with dbt.

```
NYC Open Data (Socrata API)
        │
        ▼
Google Cloud Functions (Python)    ← Extract & Load, 5,000-row chunks, filters applied
        │
        ▼
BigQuery: raw                      ← source tables loaded as-is
        │
        ▼  dbt
BigQuery: project_group6_staging   ← cleaned, typed, deduplicated
        │
        ▼  dbt
BigQuery: project_group6_final_warehouse   ← Kimball star schema + aggregate tables
        │
        ▼
Tableau Public dashboard
```

### Tools

| Tool | Purpose |
|---|---|
| NYC Open Data (Socrata API) | Source of both datasets |
| Google Cloud Functions (Python) | Extract and load into BigQuery |
| Google BigQuery | Stores raw, staging, and final datasets; runs all transformations |
| dbt (dbt Studio) + `dbt_utils` | Staging, dimension, and fact models; sources; surrogate keys; data quality tests |
| GitHub | Version control and collaboration |
| dbdiagram.io | Designing and documenting the dimensional model |
| Tableau Public | Dashboards built on aggregate tables from the final warehouse |

### Pipeline Layers

1. **Extract & Load (raw):** Two Python Cloud Functions page through the Socrata API in 5,000-row chunks. The 311 function filters and loads `source_311_service_requests_project`; the violations function filters to summonses issued by the Police Department and loads `source_open_parking_project`.
2. **Staging:** One dbt model per source (`stg_311_requests`, `stg_open_camera_violations`) parses dates into timestamps, trims and casts fields, standardizes the 311 `borough` and violations `county` fields into the same five borough names, and deduplicates to one row per request or summons. The 311 model also cleans ZIP codes; the violations model casts dollar amounts to numeric.
3. **Final warehouse:** dbt builds a Kimball star schema from staging (see below).
4. **Analysis:** Three `CREATE TABLE AS` queries aggregate each fact table separately, then join the results for use in Tableau.

## Dimensional Model

> Add the dbdiagram.io export here, e.g. `![Dimensional model](docs/dimensional_model.png)`

**Fact tables**

| Table | Grain |
|---|---|
| `fact_311complaint` | One row per NYPD parking- or traffic-related 311 service request |
| `fact_open_parking_camera_violations` | One row per open parking or camera violation summons issued by the NYPD to a license plate |

**Dimension tables (7)**

| Table | Used by | Description |
|---|---|---|
| `dim_dates` | Both (conformed) | One row per day: year, month, day, month name, day of week, weekend and federal holiday flags |
| `dim_time` | Both (conformed) | One row per hour, plus an Unknown row: hour, AM/PM, time-of-day category |
| `dim_agency` | Both (conformed) | One row per agency; "New York City Police Department" is standardized to "POLICE DEPARTMENT" so both sources map to one row |
| `dim_precinct` | Both (conformed) | `police_precinct` and `borough` |
| `dim_complaint_types` | 311 only | One row per complaint type and descriptor (e.g., Blocked Driveway, Illegal Parking, Noise - Vehicle, Traffic) |
| `dim_locations` | 311 only | Location type, incident address, ZIP, street name, city, borough |
| `dim_license_plate` | Violations only | One row per registration state and license type |

**Modeling decisions**

- **Kimball lineage:** Surrogate keys are generated only in dimensions with `dbt_utils.generate_surrogate_key`. Facts look up keys by joining to dimensions on natural keys, so lineage runs staging → dimensions → facts and keys always match.
- **Unknown members:** `dim_dates`, `dim_time`, and `dim_locations` include a `-1` "Unknown" row for legitimately missing values (e.g., a 311 request that is still open, a summons without a judgment yet, or an unparseable violation time).
- **Degenerate dimensions:** `plate`, `summons_number`, `unique_key`, and the fine, penalty, interest, reduction, payment, and amount-due fields stay in the fact tables, since each is unique or near-unique per row.
- **Conformed borough:** The violations data calls it `county` and the 311 data calls it `borough`; both are standardized to the same five borough names in staging so `dim_precinct` is truly shared.

## Repository Structure

The dbt models for this project live in `models/project_group6_work`:

```
models/project_group6_work/
├── staging/                              # stg_311_requests, stg_open_camera_violations
└── marts/
    ├── conformed/                        # dim_dates, dim_time, dim_agency, dim_precinct
    ├── parking_traffic_311/              # fact_311complaint, dim_complaint_types, dim_locations
    └── open_parking_camera_violations/   # fact_open_parking_camera_violations, dim_license_plate
```

Other project files:

- `project-311-nyc-dot-data.ipynb` – Cloud Function code for the 311 extract
- `project-nyc-open-camera-and-violations.ipynb` – Cloud Function code for the violations extract

> Adjust the folder names above if they differ in your repo.

## Getting Started

### Prerequisites

- A Google Cloud project with BigQuery enabled
- Python 3 (for the Cloud Functions)
- dbt with the BigQuery adapter (or dbt Studio) and the `dbt_utils` package
- Access to the NYC Open Data Socrata API

### Steps

1. **Clone the repo**
   ```bash
   git clone https://github.com/willjguevara/nyc_analytics_project_wg.git
   cd nyc_analytics_project_wg
   git checkout beginning-staging-work
   ```
2. **Deploy the Cloud Functions** from the two notebooks to extract and load both datasets into your raw BigQuery dataset.
3. **Configure dbt** to point at your BigQuery project and datasets, and install packages:
   ```bash
   dbt deps
   ```
4. **Build the models**
   ```bash
   dbt run
   dbt test
   ```
5. **Run the aggregate queries** (see below) in BigQuery to create the tables used by the dashboard.

> **Tip:** Agree on key conventions up front and share one dataset snapshot across the team. Row counts can differ between members' builds otherwise (see [Challenges](#challenges--lessons-learned)).

## Analysis & Dashboard

Three aggregate tables in the final warehouse feed six Tableau Public visualizations:

| Aggregate table | Contents | Supports |
|---|---|---|
| `aggregate_complaints_and_violations_by_date` | Complaints by created date and violations by issue date, joined by date and borough, with ratio | Annual trend and day-of-week charts |
| `aggregate_state_violation_counts` | Violations by plate registration state, classified Tri-State vs. Non-Tri-State | Tri-State pie chart |
| `aggregate_complaints_and_violations_by_county_and_precints` | Both facts aggregated separately by precinct and borough, then joined; counts and ratio | Borough map and top 10 precinct charts |

**Dashboard visualizations**

1. Borough map: complaints by borough
2. Tri-State pie chart: open violations by plate registration
3. Top 10 precincts by complaints
4. Top 10 precincts by violations
5. Yearly trend (dual-axis line chart with year-over-year % change)
6. Day-of-week bar chart

> Add your Tableau Public link and a dashboard screenshot here.

## Key Findings

- **Complaints and enforcement don't line up geographically.** Only two precincts, **104** and **114** (both in Queens), appear in both top 10 lists.
- **Complaints concentrate in Queens and Brooklyn.** Eight of the top 10 precincts by complaints are in Queens and two are in Brooklyn. Precinct 104 leads with 201,240 complaints, followed by precinct 62 (Brooklyn, 159,112) and 114 (Queens, 156,824). By borough, Brooklyn has the most complaints, followed by Queens, the Bronx, and Manhattan.
- **Open violations concentrate in Manhattan.** Six of the top 10 precincts by violations are in Manhattan, two in Queens, one in Brooklyn, and one in the Bronx. Precinct 17 (Manhattan) leads with 124,191, ahead of 18 (80,742) and 14 (77,974).
- **Complaints grew every year from 2020 through 2025,** while violations fluctuated, with the largest increases in 2022 (+15.53%) and 2025 (+19.23%). Both declined in 2026, which is an incomplete year.
- **No strong day-of-week pattern.** Both are spread fairly evenly across the week.
- **About 80.4% of open violations involve Tri-State plates,** suggesting most involve local or regional drivers.

**Interpretation:** The weak overlap suggests 311 complaints and open violations aren't tracking the same problem. The results point to questions for community boards and City Council members (why complaints grew in Queens and Brooklyn) and for NYC DOT (whether curb regulations, signage, or cameras explain why violations concentrate in Manhattan, and whether similar tools could help high-complaint areas).

## Limitations

- Geographic analysis focuses on NYC boroughs.
- Both fact tables are aggregated separately before joining to avoid duplicate counts. Cross-mart queries keep only combinations present in both datasets.
- 2026 data is an incomplete calendar year.
- The Non-Tri-State category includes nonstandard registration codes.
- The parking dataset contains **open** violations, not all issued violations, so the complaint-to-violation ratio should not be read as a measure of enforcement effectiveness.

## Challenges & Lessons Learned

- **Mismatched keys:** Our first dbt build created keys inside the fact tables that didn't match the dimension keys. We fixed this by generating surrogate keys only in dimensions and having facts look them up on natural keys.
- **Differing row counts:** Members' builds produced different row counts. After about 30 minutes of searching staging and dimension code without finding the cause, we agreed to copy one member's dataset.
- **Borough/county inconsistencies:** Staging handled names like "Kings County" and "Richmond County," but aggregate tables showed unexpectedly low or null counts. Many values were single-letter initials (e.g., `K` for Brooklyn, `Q` for Queens).
- **Process:** Work was coordinated through a WhatsApp group chat, scheduled Zoom meetings, and shared code on GitHub.

This project reinforced how ELT, dbt, and the Kimball method fit together in practice.

## Team

| Name | Role |
|---|---|
| Tenzin Sonam | NYC 311 diagrams, dimensional modeling, dbt, analysis |
| William Guevara Tabora | Open Parking diagrams, dbt, BigQuery, GitHub |
| Yonglin Mei | NYC 311 diagrams, dimensional modeling, dbt, analysis |
| Kevin Ochoa | Open Parking diagrams, dimensional modeling, dbt, analysis |

*Roles are based on the meeting log. Edit to reflect actual contributions.*

---

*Course project for CIS 9440 – Data Warehousing & Analytics, Baruch College (CUNY), Fall 2026.*
