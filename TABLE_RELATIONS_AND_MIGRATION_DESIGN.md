# Stars Price Service: Complete Data Model, Table Relations, & REST Service Migration Guide

## 1. Document Overview & Objective
This document provides an exhaustive blueprint for migrating the **`stars-price-service`** from its legacy **Oracle Relational (JPA/Hibernate) 2-tier architecture** to a **3-tier pricing model (Product -> Colorway -> UPC)** powered by **Google Cloud BigQuery** (Event Ledger / Analytical Store) and a **Serving SQL Database** (Cloud SQL / PostgreSQL / Spanner) for high-concurrency, low-latency REST API consumption.

---

## 2. Current State (Oracle DB): Tables & Entity Relations

### 2.1 Current Relational Schema Overview
The legacy schema is strictly normalized across 9 core tables, supporting 2 tiers: `PRODUCT` and `COLORWAY`.

```
                        +----------------------+
                        |      CORP / STELLA   |
                        +----------------------+
                                   |
                                   v
                        +----------------------+
                        |    PRICEABLE_ITEM    | <---------------+
                        +----------------------+                 |
                         | 1                1 |                  |
                         |                    |                  |
                         v 1..*               v 1..*             |
+------------------------------+   +-------------------+         |
| PRICEABLE_DESTINATION_CHANNEL|   |   STORED_PRICE    |         |
+------------------------------+   +-------------------+         |
                         ^                                       |
                         |                                       |
                         | 1                                     |
+------------------------------+                 0..1            |
|     PRICEABLE_ITEM_GROUP     | --------------------------------+
| (Parent Product -> Colorway) | (Self-referencing hierarchy)
+------------------------------+
                         |
                         | 1
                         |
                         v 1..*
+------------------------------------+          +--------------------+
|       PRICE_EVENT_PRICEABLE        | -------> | PRICE_EVENT_TYPE   |
+------------------------------------+          +--------------------+
| - price_event_priceable_id (PK)    |                    ^
| - price_event_id (FK)              |                    | 1
| - priceable_item_id (FK)           |                    |
| - stored_value, owned_value        |                    v 1..*
| - price_original, price_retail     |          +--------------------+
| - parent_priceable_item_id (FK)    | <------- |    PRICE_EVENT     |
+------------------------------------+          +--------------------+
      | 1                     | 1               | - price_event_id   |
      |                       |                 | - price_change_no  |
      v 0..*                  v 0..*            | - start/end_time   |
+-------------------+   +--------------------+  | - sale_value       |
|PRICE_EVENT_PRICE- |   |   PRICE_OVERRIDE   |  +--------------------+
|ABLE_ERROR         |   +--------------------+
+-------------------+
```

### 2.2 Table Definitions in Current Oracle DB

#### 1. `PRICEABLE_ITEM`
Base registry for every entity that can receive a price.
*   `PRICEABLE_ITEM_ID` (NUMBER, PK, Sequence `PRICEABLE_ITEM_SEQ`)
*   `PRICEABLE_ITEM_TYPE_CODE` (VARCHAR2(20)): In current production, limited to `'PRODUCT'` and `'COLORWAY'`.
*   `BUSINESS_ID` (NUMBER): Stella Product ID or Product Colorway ID.
*   `TENANT_CODE` (VARCHAR2(8)): `'MCOM'` or `'BCOM'`.
*   `FIRST_AVAILABLE_PURCHASE_DATE` (TIMESTAMP)
*   `DIVISION_HARD_LIMIT` (NUMBER): Hard cap for price event duration.
*   `DIVISION_SOFT_LIMIT` (NUMBER): Soft cap for warning alerts.
*   *Auditing:* `CREATED`, `CREATED_BY`, `LAST_UPDATED`, `LAST_UPDATED_BY`.
*   *Unique Constraint:* `(PRICEABLE_ITEM_TYPE_CODE, BUSINESS_ID, TENANT_CODE)`.

#### 2. `PRICEABLE_ITEM_GROUP`
Defines the Parent-Child hierarchy tree.
*   `PRICEABLE_ITEM_GROUP_ID` (NUMBER, PK, Sequence `PRICEABLE_ITEM_GROUP_SEQ`)
*   `PARENT_PRICEABLE_ITEM_ID` (NUMBER, FK -> `PRICEABLE_ITEM.PRICEABLE_ITEM_ID`): References the Parent Product.
*   `PRICEABLE_ITEM_ID` (NUMBER, FK -> `PRICEABLE_ITEM.PRICEABLE_ITEM_ID`): References the Child Colorway.

#### 3. `STORED_PRICE`
Current baseline / static prices for a priceable item (independent of promo events).
*   `STORED_PRICE_ID` (NUMBER, PK, Sequence `STORED_PRICE_SEQ`)
*   `PRICEABLE_ITEM_ID` (NUMBER, FK -> `PRICEABLE_ITEM.PRICEABLE_ITEM_ID`, 1-to-1)
*   `TICKET_PRICE` (NUMBER(10,2)): Normal everyday ticket price.
*   `TICKET_PRICE_UNALTERED` (NUMBER(10,2))
*   `OWNED_PRICE` (NUMBER(10,2)): Base owned cost/promo anchor.
*   `SUGGESTED_RETAIL_PRICE` (NUMBER(10,2)): MSRP.
*   `EVENT_PRICE`, `EVENT_PRICE_TWO` (NUMBER(10,2))
*   `SPECIAL_SAVINGS_PRICE`, `SPECIAL_SAVINGS_PRICE_TWO` (NUMBER(10,2))

#### 4. `PRICE_EVENT`
Represents an administrative pricing promotion, markdown, or event envelope.
*   `PRICE_EVENT_ID` (NUMBER, PK, Sequence `PRICE_EVENT_SEQ`)
*   `PRICE_EVENT_TYPE_ID` (NUMBER, FK -> `PRICE_EVENT_TYPE.PRICE_EVENT_TYPE_ID`)
*   `PRICE_CHANGE_NUMBER` (VARCHAR2(64)): Stella PCN tracking code.
*   `START_TIME` (TIMESTAMP): When the promotion starts.
*   `END_TIME` (TIMESTAMP): When the promotion expires (nullable for permanent).
*   `SALE_VALUE` (NUMBER(10,2)): Dollar or percentage off.
*   `AUTO_ROUND_FLAG` (CHAR(1) 'Y'/'N')
*   `AUTO_ROUND_VALUE` (NUMBER(10,2))
*   `MASS_PRICE_EVENT_FLAG` (CHAR(1) 'Y'/'N')
*   `EVENT_CODE` (VARCHAR2(6)), `EVENT_CODE_DESC` (VARCHAR2(30))
*   `COLORWAY_POS_PRICING_FLAG` (CHAR(1) 'Y'/'N')

#### 5. `PRICE_EVENT_PRICEABLE` (The Core Junction Table)
Calculated, resolved pricing schedule for a specific item during a specific event.
*   `PRICE_EVENT_PRICEABLE_ID` (NUMBER, PK, Sequence `PRICE_EVENT_PRICEABLE_SEQ`)
*   `PRICE_EVENT_ID` (NUMBER, FK -> `PRICE_EVENT.PRICE_EVENT_ID`)
*   `PRICEABLE_ITEM_ID` (NUMBER, FK -> `PRICEABLE_ITEM.PRICEABLE_ITEM_ID`)
*   `PARENT_PRICEABLE_ITEM_ID` (NUMBER, FK -> `PRICEABLE_ITEM.PRICEABLE_ITEM_ID`, nullable)
*   `STORED_VALUE` (NUMBER(10,2)): Effective price during this window.
*   `OWNED_VALUE` (NUMBER(10,2))
*   `PRICE_ORIGINAL` (NUMBER(10,2)): Ticket before event.
*   `PRICE_INTERMEDIATE` (NUMBER(10,2))
*   `PRICE_RETAIL` (NUMBER(10,2)): Final customer-facing retail price.
*   `SALE_VALUE` (NUMBER(10,2))
*   `START_TIME`, `END_TIME` (TIMESTAMP): Active window for this item.
*   `DISABLED_FLAG` (CHAR(1) 'Y'/'N')
*   `SCHEDULABLE_FLAG` (CHAR(1) 'Y'/'N')
*   `REASON_UNSCHEDULABLE` (VARCHAR2(1024))
*   `NOT_APPLICABLE_FLAG` (CHAR(1) 'Y'/'N')
*   `SEND_TO_SITE_FLAG` (CHAR(1) 'Y'/'N')
*   `SENT_TO_SITE_DATE` (TIMESTAMP)

#### 6. `PRICE_OVERRIDE`
Manual or rule-based overrides applied to events or items.
*   `PRICE_OVERRIDE_ID` (NUMBER, PK)
*   `PRICEABLE_ITEM_ID` (NUMBER, FK)
*   `PRICE_EVENT_ID` (NUMBER, FK, nullable)
*   `PRICE_EVENT_PRICEABLE_ID` (NUMBER, FK, nullable)
*   `PRICE_OVERRIDE_FLAG` (CHAR(1) 'Y'/'N')
*   `PRICE_OVERRIDE_TYPE_CODE` (VARCHAR2(64))
*   `PRICE_OVERRIDE_LEVEL` (VARCHAR2(32)): e.g. `'ITEM'`, `'EVENT'`.
*   `ESTABLISHED_IN_STORE_DATE` (TIMESTAMP)

#### 7. `PRICEABLE_DESTINATION_CHANNEL`
Manages website and channel sync state.
*   `PRICEABLE_DEST_CHANNEL_ID` (NUMBER, PK)
*   `PRICEABLE_ITEM_ID` (NUMBER, FK)
*   `PUBLISH_ENTRY_DATE` (TIMESTAMP)
*   `ACTUAL_PUBLISH_DATE` (TIMESTAMP)
*   `PUBLISH_FLAG` (CHAR(1))
*   `CURRENT_FLAG` (CHAR(1))

---

## 3. How Relationships Change After Migration (Adding UPC Level)

### 3.1 The 3-Tier Hierarchy Model
In the legacy system, prices cascaded from `PRODUCT` -> `COLORWAY`. In the target model, prices cascade across 3 tiers:

```
[ Tier 1: PRODUCT ] (business_id = product_id)
        |
        +---> Inherited by default unless overridden
        |
        v
[ Tier 2: COLORWAY ] (business_id = product_colorway_id)
        |
        +---> Inherited by default unless overridden
        |
        v
[ Tier 3: UPC ] (business_id = upc_id / barcode)
```

### 3.2 Hierarchy Resolution Rules
1.  **Resolution Precedence:**
    `UPC Specific Price` > `Colorway Specific Price` > `Product Level Price`.
2.  **Parent Pointer Changes:**
    *   For a `COLORWAY`: `parent_priceable_item_id` points to the `PRODUCT`.
    *   For a `UPC`: `parent_priceable_item_id` points to the `COLORWAY`.
    *   A root `PRODUCT` has `parent_priceable_item_id = NULL`.
3.  **Inheritance Behavior:**
    *   If a promotion is created at the `PRODUCT` level, all associated `COLORWAY`s and `UPC`s inherit it automatically *unless* an explicit override exists at the `COLORWAY` or `UPC` level.
    *   If a markdown is applied directly to a specific `UPC`, only that `UPC` receives the new `price_retail`; sibling UPCs under the same Colorway remain unaffected.

---

## 4. Target Architecture: BigQuery + Serving SQL Database

### Why Dual Data Store?
*   **Google Cloud BigQuery (OLAP / Event Ledger):**
    *   Acts as the **Master Event Store** and **Audit Log** for every price transaction, PCN execution, and historical mutation.
    *   Handles mass ingestion, enterprise analytics, reconciliation, and batch recalculations.
    *   *Constraint:* BigQuery query latencies are 1-3 seconds, which is too slow for real-time checkout/product detail pages (PDR).
*   **Serving SQL Database (Cloud SQL PostgreSQL / Spanner - OLTP):**
    *   Stores the **Current Active State** and upcoming schedules.
    *   Guarantees sub-10ms response times for the REST API.
    *   Receives real-time streaming updates from the BigQuery/PubSub pipeline.

```
+-----------------------------------------------------------------------------------+
|                              STARS INGESTION LAYER                                |
|                  (Stella, Merchandising, Markdown Batch Jobs)                     |
+-----------------------------------------------------------------------------------+
                                          |
                                          v
                         +----------------------------------+
                         |       Google Cloud Pub/Sub       |
                         |   (Topic: price-mutation-events) |
                         +----------------------------------+
                                  |                 |
          +-----------------------+                 +------------------------+
          v                                                                  v
+---------------------------------------+                +------------------------------------+
|         GOOGLE CLOUD BIGQUERY         |                |       SERVING SQL DATABASE         |
|         (Master Event Store)          |                |     (PostgreSQL / Cloud SQL)       |
+---------------------------------------+                +------------------------------------+
| - pricing_events_ledger (Append-only) |                | - priceable_items (3-tier)         |
| - price_events_master                 |  Sync/CDC via  | - current_active_prices            |
| - price_schedule_history              | -------------> | - price_schedules                  |
| - BigQuery Materialized Views         |  Dataflow/PubSub| - price_overrides                  |
+---------------------------------------+                +------------------------------------+
                                                                            ^
                                                                            | < 10ms read
                                                                 +---------------------+
                                                                 |  NEW REST SERVICE   |
                                                                 |   (Spring Boot 3)   |
                                                                 +---------------------+
                                                                            ^
                                                                            | HTTP GET/POST
                                                                 +---------------------+
                                                                 | Clients: Web/POS/App|
                                                                 +---------------------+
```

---

## 5. BigQuery Table Schema (Master Event Store)

### 5.1 `pricing_events_ledger` (Append-Only Event Table)
Every change to a price, status, or schedule is recorded as an immutable event.
*   **Partitioning:** By Day on `event_timestamp`.
*   **Clustering:** `tenant_code`, `priceable_item_type`, `business_id`.

```sql
CREATE TABLE `stars_pricing.pricing_events_ledger` (
  event_id STRING NOT NULL,
  event_timestamp TIMESTAMP NOT NULL,
  event_action STRING NOT NULL, -- 'CREATE', 'UPDATE', 'DISABLE', 'DELETE', 'OVERRIDE'
  tenant_code STRING NOT NULL,  -- 'MCOM', 'BCOM'
  
  -- Item Identification (3 Tiers)
  priceable_item_id INT64 NOT NULL,
  priceable_item_type STRING NOT NULL, -- 'PRODUCT', 'COLORWAY', 'UPC'
  business_id INT64 NOT NULL,          -- Product ID, Colorway ID, or UPC numeric ID
  parent_priceable_item_id INT64,      -- Product ID for Colorway; Colorway ID for UPC
  root_product_id INT64,               -- Always points to root Product for fast rollups
  
  -- Event & Schedule Details
  price_event_id INT64,
  price_change_number STRING,
  price_event_type_id INT64,
  price_event_type_code STRING,        -- 'MARKDOWN_PERM', 'SPECIAL_SAVINGS', 'PROMO', etc.
  start_time TIMESTAMP NOT NULL,
  end_time TIMESTAMP,                  -- Nullable for permanent changes
  
  -- Price Values
  ticket_price NUMERIC,
  stored_value NUMERIC,
  owned_value NUMERIC,
  sale_value NUMERIC,
  price_original NUMERIC,
  price_retail NUMERIC,                -- Final computed retail price
  
  -- Flags & Audit
  disabled_flag BOOLEAN DEFAULT FALSE,
  schedulable_flag BOOLEAN DEFAULT TRUE,
  not_applicable_flag BOOLEAN DEFAULT FALSE,
  audit_user_id STRING NOT NULL,
  raw_payload JSON                     -- Contains full context, override rules, division limits
);
```

### 5.2 BigQuery Materialized View: `mv_current_prices`
Allows analytical and downstream systems to query the current effective price for any item level directly from BigQuery without doing manual aggregations.

```sql
CREATE MATERIALIZED VIEW `stars_pricing.mv_current_prices` AS
SELECT 
  tenant_code,
  priceable_item_type,
  business_id,
  priceable_item_id,
  parent_priceable_item_id,
  root_product_id,
  ARRAY_AGG(
    STRUCT(
      price_event_id,
      price_change_number,
      price_event_type_code,
      start_time,
      end_time,
      ticket_price,
      price_retail,
      sale_value,
      disabled_flag
    )
    ORDER BY event_timestamp DESC LIMIT 1
  )[OFFSET(0)] AS current_price_state
FROM `stars_pricing.pricing_events_ledger`
WHERE disabled_flag IS FALSE
  AND (end_time IS NULL OR end_time > CURRENT_TIMESTAMP())
GROUP BY 
  tenant_code,
  priceable_item_type,
  business_id,
  priceable_item_id,
  parent_priceable_item_id,
  root_product_id;
```

---

## 6. Serving SQL Database Schema (Cloud SQL / PostgreSQL)

This database powers the Spring Boot REST API for sub-second responses.

### 6.1 `priceable_items` Table
Unifies `PRICEABLE_ITEM` and `PRICEABLE_ITEM_GROUP` into an optimized hierarchical table.

```sql
CREATE TABLE priceable_items (
    priceable_item_id BIGSERIAL PRIMARY KEY,
    tenant_code VARCHAR(8) NOT NULL,          -- 'MCOM', 'BCOM'
    priceable_item_type VARCHAR(16) NOT NULL, -- 'PRODUCT', 'COLORWAY', 'UPC'
    business_id BIGINT NOT NULL,              -- Product ID, Colorway ID, or UPC
    parent_priceable_item_id BIGINT REFERENCES priceable_items(priceable_item_id),
    root_product_id BIGINT,                   -- Root product business ID for index lookups
    division_hard_limit INT,
    division_soft_limit INT,
    first_available_purchase_date TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_tenant_type_business UNIQUE (tenant_code, priceable_item_type, business_id)
);

CREATE INDEX idx_priceable_items_parent ON priceable_items(parent_priceable_item_id);
CREATE INDEX idx_priceable_items_root ON priceable_items(root_product_id);
CREATE INDEX idx_priceable_items_lookup ON priceable_items(tenant_code, priceable_item_type, business_id);
```

### 6.2 `item_base_prices` Table (Replaces `STORED_PRICE`)
Holds base standing prices for items at any level (Product, Colorway, or UPC).

```sql
CREATE TABLE item_base_prices (
    base_price_id BIGSERIAL PRIMARY KEY,
    priceable_item_id BIGINT NOT NULL UNIQUE REFERENCES priceable_items(priceable_item_id) ON DELETE CASCADE,
    ticket_price NUMERIC(10,2) NOT NULL,
    ticket_price_unaltered NUMERIC(10,2),
    owned_price NUMERIC(10,2),
    suggested_retail_price NUMERIC(10,2),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
```

### 6.3 `price_events` Table (Replaces `PRICE_EVENT`)
Holds metadata about promotional and markdown campaigns.

```sql
CREATE TABLE price_events (
    price_event_id BIGSERIAL PRIMARY KEY,
    tenant_code VARCHAR(8) NOT NULL,
    price_change_number VARCHAR(64) UNIQUE,
    event_type VARCHAR(32) NOT NULL,          -- 'MARKDOWN', 'PROMO', 'TICKET', 'CLEARANCE'
    start_time TIMESTAMPTZ NOT NULL,
    end_time TIMESTAMPTZ,                     -- NULL for permanent markdowns
    sale_value NUMERIC(10,2),
    auto_round_flag BOOLEAN DEFAULT FALSE,
    mass_event_flag BOOLEAN DEFAULT FALSE,
    event_code VARCHAR(16),
    event_code_desc VARCHAR(64),
    created_by VARCHAR(64) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_price_events_pcn ON price_events(price_change_number);
CREATE INDEX idx_price_events_dates ON price_events(start_time, end_time);
```

### 6.4 `price_schedules` Table (Replaces `PRICE_EVENT_PRICEABLE`)
Stores the resolved active prices across the 3 tiers.

```sql
CREATE TABLE price_schedules (
    schedule_id BIGSERIAL PRIMARY KEY,
    price_event_id BIGINT NOT NULL REFERENCES price_events(price_event_id) ON DELETE CASCADE,
    priceable_item_id BIGINT NOT NULL REFERENCES priceable_items(priceable_item_id) ON DELETE CASCADE,
    start_time TIMESTAMPTZ NOT NULL,
    end_time TIMESTAMPTZ,
    price_original NUMERIC(10,2) NOT NULL,
    price_retail NUMERIC(10,2) NOT NULL,     -- Customer purchase price
    stored_value NUMERIC(10,2),
    owned_value NUMERIC(10,2),
    sale_value NUMERIC(10,2),
    disabled_flag BOOLEAN DEFAULT FALSE,
    schedulable_flag BOOLEAN DEFAULT TRUE,
    not_applicable_flag BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_event_item UNIQUE (price_event_id, priceable_item_id)
);

CREATE INDEX idx_schedules_item_active ON price_schedules(priceable_item_id, start_time, end_time) 
    WHERE disabled_flag IS FALSE;
```

---

## 7. Field-by-Field Before vs. After Mapping Matrix

| Legacy Oracle Table & Column | Target Store | Target Table & Column | Transformation / Rule |
| :--- | :--- | :--- | :--- |
| `PRICEABLE_ITEM.PRICEABLE_ITEM_ID` | Both | `priceable_item_id` | Preserved as primary internal ID. |
| `PRICEABLE_ITEM.PRICEABLE_ITEM_TYPE_CODE` | Both | `priceable_item_type` | Now supports `'UPC'` alongside `'PRODUCT'`, `'COLORWAY'`. |
| `PRICEABLE_ITEM.BUSINESS_ID` | Both | `business_id` | Supports Stella Product ID, Colorway ID, or UPC Barcode/ID. |
| `PRICEABLE_ITEM.TENANT_CODE` | Both | `tenant_code` | `'MCOM'` or `'BCOM'`. |
| `PRICEABLE_ITEM_GROUP.PARENT_...` | Both | `parent_priceable_item_id` | Unified directly into the items table. For UPC, points to Colorway. |
| `STORED_PRICE.TICKET_PRICE` | SQL DB / BQ | `ticket_price` | Base ticket price stored in `item_base_prices` & ledger. |
| `PRICE_EVENT.PRICE_EVENT_ID` | Both | `price_event_id` | Maintained as the unique identifier for a pricing action. |
| `PRICE_EVENT.PRICE_CHANGE_NUMBER` | Both | `price_change_number` | Indexed in SQL DB; clustered/partitioned in BigQuery. |
| `PRICE_EVENT.SALE_VALUE` | Both | `sale_value` | Exact decimal value. |
| `PRICE_EVENT_PRICEABLE.STORED_VALUE` | Both | `stored_value` | Historical values logged to BQ; active in `price_schedules`. |
| `PRICE_EVENT_PRICEABLE.PRICE_RETAIL` | Both | `price_retail` | The ultimate customer price served by the REST API. |
| `PRICE_EVENT_PRICEABLE.DISABLED_FLAG` | Both | `disabled_flag` | Boolean flag (`true`/`false` instead of `'Y'`/`'N'`). |

---

## 8. REST Service Design (Spring Boot 3)

The new REST service communicates directly with the **Serving SQL Database** for low-latency queries and publishes write mutations to **Pub/Sub (which streams into BigQuery)**.

### 8.1 API Endpoints Specification

#### 1. Get Effective Price by Level (Product, Colorway, or UPC)
*   **Method:** `GET`
*   **Path:** `/api/v1/tenants/{tenant}/prices/{type}/{businessId}`
    *   `tenant`: `MCOM` or `BCOM`
    *   `type`: `PRODUCT`, `COLORWAY`, or `UPC`
    *   `businessId`: e.g. UPC number `070625891234` or Product ID `12345`
*   **Response (200 OK):**
```json
{
  "tenant": "MCOM",
  "itemType": "UPC",
  "businessId": 70625891234,
  "parentColorwayId": 458921,
  "rootProductId": 12345,
  "effectivePrice": 24.99,
  "originalTicketPrice": 49.50,
  "activePromotion": {
    "priceChangeNumber": "PCN-2026-FALL-01",
    "eventType": "MARKDOWN",
    "startTime": "2026-11-20T08:00:00Z",
    "endTime": "2026-12-05T23:59:59Z",
    "saleValue": 24.99
  },
  "isUpcOverridden": true
}
```

#### 2. Batch Price Resolution for UPCs (Cart / Checkout / POS)
*   **Method:** `POST`
*   **Path:** `/api/v1/tenants/{tenant}/prices/resolve-batch`
*   **Request Body:**
```json
{
  "upcList": [70625891234, 70625891235, 80451239841]
}
```
*   **Resolution Logic inside Service:**
    Executes a hierarchical fallback query:
    ```sql
    -- Resolves UPC price, falling back to Colorway, falling back to Product
    SELECT 
        u.business_id AS requested_upc,
        COALESCE(ps_upc.price_retail, ps_col.price_retail, ps_prod.price_retail, bp_upc.ticket_price, bp_col.ticket_price, bp_prod.ticket_price) AS resolved_price,
        CASE 
            WHEN ps_upc.price_retail IS NOT NULL THEN 'UPC_SPECIFIC'
            WHEN ps_col.price_retail IS NOT NULL THEN 'COLORWAY_INHERITED'
            WHEN ps_prod.price_retail IS NOT NULL THEN 'PRODUCT_INHERITED'
            ELSE 'BASE_TICKET'
        END AS price_source
    FROM priceable_items u
    LEFT JOIN priceable_items c ON u.parent_priceable_item_id = c.priceable_item_id
    LEFT JOIN priceable_items p ON c.parent_priceable_item_id = p.priceable_item_id
    -- Active promo joins
    LEFT JOIN price_schedules ps_upc ON ps_upc.priceable_item_id = u.priceable_item_id AND ps_upc.disabled_flag = FALSE AND (ps_upc.end_time IS NULL OR ps_upc.end_time > NOW())
    LEFT JOIN price_schedules ps_col ON ps_col.priceable_item_id = c.priceable_item_id AND ps_col.disabled_flag = FALSE AND (ps_col.end_time IS NULL OR ps_col.end_time > NOW())
    LEFT JOIN price_schedules ps_prod ON ps_prod.priceable_item_id = p.priceable_item_id AND ps_prod.disabled_flag = FALSE AND (ps_prod.end_time IS NULL OR ps_prod.end_time > NOW())
    -- Base price joins
    LEFT JOIN item_base_prices bp_upc ON bp_upc.priceable_item_id = u.priceable_item_id
    LEFT JOIN item_base_prices bp_col ON bp_col.priceable_item_id = c.priceable_item_id
    LEFT JOIN item_base_prices bp_prod ON bp_prod.priceable_item_id = p.priceable_item_id
    WHERE u.tenant_code = :tenant
      AND u.priceable_item_type = 'UPC'
      AND u.business_id IN (:upcList);
    ```

#### 3. Create or Update Price Event (Command/Mutation)
*   **Method:** `POST`
*   **Path:** `/api/v1/tenants/{tenant}/price-events`
*   **Workflow:**
    1. Validates request and pricing rules (e.g., Markdown rules, date ranges).
    2. Writes changes to the **Serving SQL Database** inside a local ACID transaction.
    3. Emits a `PriceMutationEvent` to **Google Cloud Pub/Sub**.
    4. Cloud Dataflow / BigQuery Subscription pipes the event into `stars_pricing.pricing_events_ledger` asynchronously.

---

## 9. Data Migration Strategy (Oracle -> BigQuery & Serving DB)

### Step 1: Export Oracle Data
Run SQL extraction scripts to export table contents into partitioned Parquet / JSONL files stored in Google Cloud Storage (`gs://macys-pricing-migration-staging/`).

### Step 2: Ingest into BigQuery Initial Ledger
Load the exported files directly into BigQuery:
```bash
bq load --source_format=PARQUET \
  stars_pricing.pricing_events_ledger \
  gs://macys-pricing-migration-staging/price_event_priceable/*.parquet
```

### Step 3: Populate Serving SQL Database
A batch migration process reads the latest resolved state from BigQuery and seeds the `priceable_items`, `item_base_prices`, and `price_schedules` tables in PostgreSQL.

### Step 4: Verification & Cutover
Run reconciliation SQL queries comparing Oracle's `PRICE_EVENT_PRICEABLE.PRICE_RETAIL` against PostgreSQL's `price_schedules.price_retail` across 100% of SKUs before routing production traffic.
