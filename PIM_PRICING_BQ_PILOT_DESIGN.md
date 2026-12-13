# PIM Pricing BQ Integration: Pilot Design & Proof of Concept (POC)

---

## 1. Pilot Overview & Objectives

### 1.1 Purpose
This pilot proves the viability of transitioning **`stars-price-service`** from legacy on-the-fly pricing engine calculations to a **read-optimized, BigQuery-driven pricing cache for PIM (Product Information Management)**.

Instead of computing complex promotional cascades, Stella PCN stacking, and 14-day establishment rules in real time, our application consumes pre-calculated **30-day forward snapshot prices** directly from **Pricing BigQuery (BQ)**.

```
┌────────────────────────────────┐
│      Pricing BigQuery (BQ)     │
│   Daily 30-Day Snapshot Feed   │
└──────────────┬─────────────────┘
               │ (Pilot Ingestion Batch)
               ▼
┌────────────────────────────────────────────────────────┐
│                   Stars Pilot Schema                   │
│   ┌─────────────────────────┐  ┌─────────────────────┐ │
│   │   CATALOG_ITEM_MASTER   │  │ UPC_PRICE_SNAPSHOT  │ │
│   │ (Product ➔ CW ➔ UPC)    │  │ (30-Day BQ Prices)  │ │
│   └────────────┬────────────┘  └──────────┬──────────┘ │
└────────────────┼──────────────────────────┼────────────┘
                 └─────────────┬────────────┘
                               │ (Join on UPC & Location)
                               ▼
┌────────────────────────────────────────────────────────┐
│                   Pilot REST API                       │
│  - Single UPC Timeline: Yesterday ➔ Today ➔ Future     │
│  - Product / Colorway Roll-up: Price Range Detection   │
└──────────────────────────────┬─────────────────────────┘
                               │
                               ▼
┌────────────────────────────────────────────────────────┐
│                     PIM UI Screens                     │
│  - Merchandiser Price Schedule View                    │
│  - Style / Colorway Overview Table                     │
└────────────────────────────────────────────────────────┘
```

### 1.2 Pilot Hypotheses to Validate
1. **Engine Bypass:** Pricing BQ pre-calculated prices match 100% with the active selling prices expected by PIM without executing legacy pricing rules.
2. **Timeline Clarity:** A unified schema can deliver clear **Yesterday (Past)**, **Today (Current)**, and **Future (30-day schedule)** pricing to the PIM UI with sub-10ms query latency.
3. **No Product/Colorway Pricing Overhead:** Storing prices strictly at the **UPC level** and dynamically rolling them up to Product/Colorway levels completely handles color clearance and size surcharges with zero data duplication.
4. **Read-Only Stability:** Eliminating transactional write locks on `PRICEABLE_ITEM` removes database deadlocks and dramatically boosts PIM UI load performance.

---

## 2. Pilot Scope

| Attribute | Pilot Definition | Production Target (Post-Pilot) |
|---|---|---|
| **Target Channel** | `MCOM` (`loc_nbr = 875`) | `MCOM` (`875`) & `BCOM` (`959`) |
| **Merchandise Scope** | Select Pilot Depts (e.g., Dept 120 / Men's Denim) | Enterprise-wide (All Depts & Classes) |
| **Representative Item** | Product `560825` (Levi's 501 Jeans) across 2 Colorways & 4 UPCs | Full Catalog (~20M+ UPCs) |
| **Data Window** | 1 Snapshot Date (`gbq_partition_date`) covering `T - 1` to `T + 30` days | Daily rolling 30-day forward window |
| **Consumer** | PIM UI Pricing Tab / Pilot Widget | PIM UI, FCC, Downstream Feeds |

---

## 3. BigQuery Ingestion: Field Analysis & Feedback for BQ Team

### 3.1 Provided BQ Fields vs. Target Schema Mapping

| # | Pricing BQ Column | Pilot Table Column | PIM UI Field | Status / Requirement |
|---|---|---|---|---|
| 1 | `gbq_partition_date` | `SNAPSHOT_DATE` | *(Partition Filter)* | Mandatory. Snapshot load date. Used for partition pruning. |
| 2 | `loc_nbr` | `LOC_NBR` | `location` | Mandatory. `875` (MCOM) or `959` (BCOM). |
| 3 | *(Derived from loc_nbr)* | `DIVISION` | `division` | Derived: `875` ➔ `'MCOM'`, `959` ➔ `'BCOM'`. |
| 4 | `sku_upc_nbr` | `SKU_UPC_NBR` | `upcNumber` | Mandatory. Standard UPC barcode string. |
| 5 | `price_type` | `PRICE_TYPE` | `type` | Mandatory. `REGULAR`, `PROMO`, `PERM`, `CLEARANCE`. |
| 6 | `first_ticket_price` | `FIRST_TICKET_PRICE`| `original` | Mandatory. Base original ticket price. |
| 7 | `best_price` | `BEST_PRICE` | `retail` | Mandatory. Active selling price. |
| 8 | `display_code` | `DISPLAY_CODE` | `displayCode` | Optional. e.g. `'WILL BE'`. |
| 9 | `start_ts` | `START_TS` | `effective` | Mandatory for events. Start timestamp. |
| 10 | `end_ts` | `END_TS` | `expiration` | Mandatory for events. End timestamp (NULL for Perm). |
| 11 | `first_markdown_date`| `FIRST_MARKDOWN_DATE`| `firstMarkdownDate`| Mandatory for clearance badge calculation. |
| 12 | `intermediate_price` | `INTERMEDIATE_PRICE` | `intermediate` | Optional. Multi-tier promo price. |
| 13 | `sale_value` | `SALE_VALUE` | `saleValue` | Optional. Discount value ($ or %). |
| 14 | `intermediate_sale_value`| `INTERMEDIATE_SALE_VALUE`| `intermediateSaleValue` | Optional. Multi-tier discount value. |

### 3.2 Key Requests for Pricing BQ Team for Pilot Validation
To provide an intuitive user experience in PIM without ambiguous numbers, request these additions:
1. **`event_id` / `pcn_number` (`VARCHAR`):** Stella PCN or Event ID so merchandisers can trace the marketing event.
2. **`event_name` / `promo_desc` (`VARCHAR`):** Human-readable name (e.g. *"Winter Warm Up"*, *"One Day Sale"*).
3. **`prior_price` (`DECIMAL`):** The selling price immediately prior to the event starting (guarantees accurate "Yesterday" pricing).
4. **Historical Window (`T - 7` Days):** Ensure the daily snapshot includes active prices for the previous 7 days along with the 30-day future horizon.

---

## 4. Pilot GCP Setup & Connection Credentials

### 4.1 Service Account Configuration
* **Service Account ID:** `sa-stars-pricing-pilot@<GCP_PROJECT_ID>.iam.gserviceaccount.com`
* **Display Name:** `Stars Price Service BQ Pilot Reader`

### 4.2 Required IAM Permissions
* **`roles/bigquery.dataViewer`** granted on the Pricing dataset (`pricing_mart`).
* **`roles/bigquery.jobUser`** granted on the consuming GCP project.

### 4.3 Pilot Secret & Configuration
```properties
# BigQuery Pilot Ingestion Configuration
pricing.bq.pilot.enabled=true
pricing.bq.project-id=macy-pricing-pilot
pricing.bq.dataset-name=pricing_mart
pricing.bq.table-name=sku_pricing_daily_snapshot
pricing.bq.credentials-path=/etc/secrets/gcp/pilot-bq-credentials.json
pricing.bq.fetch-size=10000
```

---

## 5. Pilot Database Schema (Oracle DDL)

The pilot schema consists of two static lookup tables, one master hierarchy table, and one flat snapshot data table:

```sql
-- ============================================================================
-- 1. STATIC LOOKUP: PRICE_EVENT_TYPE
-- Translates BQ price_type into PIM UI-friendly labels, categories, and badges
-- ============================================================================
CREATE TABLE PRICE_EVENT_TYPE (
    PRICE_TYPE_CODE         VARCHAR2(30) NOT NULL,          -- Matches BQ: 'REGULAR', 'PROMO', 'CLEARANCE', 'PERM'
    DISPLAY_NAME            VARCHAR2(50) NOT NULL,          -- e.g., 'Promotional Sale', 'Clearance Markdown'
    CATEGORY                VARCHAR2(30) NOT NULL,          -- 'REGULAR', 'PROMOTION', 'CLEARANCE'
    PERMANENT_FLAG          CHAR(1) DEFAULT 'N' NOT NULL,   -- 'Y' for Perm/Clearance, 'N' for POS
    UI_BADGE_STYLE          VARCHAR2(30),                   -- 'badge-success', 'badge-danger', 'badge-secondary'
    DESCRIPTION             VARCHAR2(255),                  -- Merchandiser description
    CONSTRAINT PK_PRICE_EVENT_TYPE PRIMARY KEY (PRICE_TYPE_CODE)
);


-- ============================================================================
-- 2. STATIC LOOKUP: LOCATION_CHANNEL_REF
-- Maps BQ loc_nbr to channel, brand, currency, and timezone
-- ============================================================================
CREATE TABLE LOCATION_CHANNEL_REF (
    LOC_NBR                 NUMBER(5) NOT NULL,             -- 875, 959
    DIVISION                VARCHAR2(10) NOT NULL,          -- 'MCOM' or 'BCOM'
    CHANNEL_NAME            VARCHAR2(50) NOT NULL,          -- 'macys.com' or 'bloomingdales.com'
    CURRENCY_CODE           VARCHAR2(3) DEFAULT 'USD' NOT NULL,
    TIMEZONE                VARCHAR2(30) DEFAULT 'America/New_York' NOT NULL,
    CONSTRAINT PK_LOCATION_CHANNEL_REF PRIMARY KEY (LOC_NBR)
);


-- ============================================================================
-- 3. PILOT MASTER CATALOG TABLE
-- Maps Product ID and Colorway ID to child UPC barcodes
-- ============================================================================
CREATE TABLE CATALOG_ITEM_MASTER (
    UPC_NBR                 VARCHAR2(20) NOT NULL,          -- Primary SKU / Barcode
    PRODUCT_ID              NUMBER(12) NOT NULL,            -- Parent Product / Master Style ID
    COLORWAY_ID             NUMBER(12) NOT NULL,            -- Parent Colorway ID
    COLOR_NAME              VARCHAR2(50),                   -- e.g., "Black", "Red", "Navy"
    TENANT_CODE             VARCHAR2(10) NOT NULL,          -- 'MCOM' or 'BCOM'
    DIVISION_ID             NUMBER(5),                      -- Merchandise Division (15, 84, etc.)
    DEPT_ID                 NUMBER(5),                      -- Merchandise Department
    BRAND_NAME              VARCHAR2(100),                  -- e.g., "Levi's"
    ACTIVE_FLAG             CHAR(1) DEFAULT 'Y' NOT NULL,   -- Active status in PIM
    CREATED                 TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    LAST_UPDATED            TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT PK_CATALOG_ITEM_MASTER PRIMARY KEY (UPC_NBR, TENANT_CODE)
);

CREATE INDEX IDX_CATALOG_PRODUCT ON CATALOG_ITEM_MASTER (PRODUCT_ID, TENANT_CODE);
CREATE INDEX IDX_CATALOG_COLORWAY ON CATALOG_ITEM_MASTER (COLORWAY_ID, TENANT_CODE);


-- ============================================================================
-- 4. PILOT PRICE SNAPSHOT DATA LOAD TABLE
-- Read-optimized store for the 30-day BigQuery snapshot
-- ============================================================================
CREATE SEQUENCE UPC_PRICE_SNAPSHOT_SEQ 
    START WITH 1 INCREMENT BY 1 NOCACHE NOCYCLE;

CREATE TABLE UPC_PRICE_SNAPSHOT (
    PRICE_SNAPSHOT_ID       NUMBER(19) NOT NULL,
    SNAPSHOT_DATE           DATE NOT NULL,                  -- gbq_partition_date
    LOC_NBR                 NUMBER(5) NOT NULL,             -- 875 (MCOM) or 959 (BCOM)
    DIVISION                VARCHAR2(10) NOT NULL,          -- 'MCOM' or 'BCOM'
    SKU_UPC_NBR             VARCHAR2(20) NOT NULL,          -- SKU / UPC Barcode
    PRICE_TYPE              VARCHAR2(30) NOT NULL,          -- REGULAR, PROMO, CLEARANCE, PERM
    EVENT_ID                VARCHAR2(50),                   -- PCN / Promo Event ID
    EVENT_NAME              VARCHAR2(150),                  -- e.g., "Winter Warm Up Weekend"
    FIRST_TICKET_PRICE      NUMBER(10,2) NOT NULL,          -- Original Everyday Base Price
    BEST_PRICE              NUMBER(10,2) NOT NULL,          -- Active Retail Selling Price
    PRIOR_PRICE             NUMBER(10,2),                   -- Price prior to this event
    DISPLAY_CODE            VARCHAR2(50),                   -- e.g., "WILL BE"
    START_TS                TIMESTAMP NOT NULL,             -- Effective start timestamp
    END_TS                  TIMESTAMP,                      -- Expiration timestamp (NULL for Perm)
    FIRST_MARKDOWN_DATE     DATE,                           -- Clearance calculation date
    SALE_VALUE              NUMBER(10,2),                   -- Discount value ($ or %)
    INTERMEDIATE_PRICE      NUMBER(10,2),                   -- Multi-tier promo price
    INTERMEDIATE_SALE_VALUE NUMBER(10,2),                   -- Multi-tier promo value
    ACTIVE_FLAG             CHAR(1) DEFAULT 'Y' NOT NULL,   -- 'Y' = Current active snapshot
    CREATED                 TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT PK_UPC_PRICE_SNAPSHOT PRIMARY KEY (PRICE_SNAPSHOT_ID)
);

CREATE INDEX IDX_UPC_PRICE_TIMELINE 
    ON UPC_PRICE_SNAPSHOT (SKU_UPC_NBR, LOC_NBR, ACTIVE_FLAG, START_TS, END_TS);

CREATE INDEX IDX_UPC_SNAPSHOT_MGMT 
    ON UPC_PRICE_SNAPSHOT (SNAPSHOT_DATE, ACTIVE_FLAG);
```

---

## 6. Pilot Seed Data & Test Cases

Populate test cases for **Product `560825`** (Levi's 501 Jeans) with two colorways to validate:
* **Case 1: Standard Promotional Price (Black Colorway `142091`).**
* **Case 2: Colorway Divergence / Final Clearance (Red Colorway `142092`).**
* **Case 3: Timeline Progression (Yesterday Regular $120 ➔ Today Promo $89.99 ➔ Future One Day Sale $79.99).**

```sql
-- 1. Insert Static Lookup Reference Data
INSERT INTO PRICE_EVENT_TYPE VALUES ('REGULAR', 'Everyday Ticket Price', 'REGULAR', 'Y', 'badge-secondary', 'Standard non-promotional retail ticket price');
INSERT INTO PRICE_EVENT_TYPE VALUES ('PROMO', 'Promotional Event', 'PROMOTION', 'N', 'badge-success', 'Temporary POS promotional discount with start/end dates');
INSERT INTO PRICE_EVENT_TYPE VALUES ('CLEARANCE', 'Clearance Final Markdown', 'CLEARANCE', 'Y', 'badge-danger', 'Permanent clearance price reduction');
INSERT INTO PRICE_EVENT_TYPE VALUES ('PERM', 'Permanent Price Reduction', 'REGULAR', 'Y', 'badge-primary', 'Permanent base ticket price change');
INSERT INTO PRICE_EVENT_TYPE VALUES ('EDV', 'Everyday Value', 'REGULAR', 'Y', 'badge-info', 'Fixed non-promotional value pricing');

INSERT INTO LOCATION_CHANNEL_REF VALUES (875, 'MCOM', 'macys.com', 'USD', 'America/New_York');
INSERT INTO LOCATION_CHANNEL_REF VALUES (959, 'BCOM', 'bloomingdales.com', 'USD', 'America/New_York');

COMMIT;


-- 2. Insert Master Catalog Hierarchy
INSERT INTO CATALOG_ITEM_MASTER (UPC_NBR, PRODUCT_ID, COLORWAY_ID, COLOR_NAME, TENANT_CODE, DIVISION_ID, DEPT_ID, BRAND_NAME)
VALUES ('070625891234', 560825, 142091, 'Black', 'MCOM', 15, 120, 'Levi''s');

INSERT INTO CATALOG_ITEM_MASTER (UPC_NBR, PRODUCT_ID, COLORWAY_ID, COLOR_NAME, TENANT_CODE, DIVISION_ID, DEPT_ID, BRAND_NAME)
VALUES ('070625891235', 560825, 142091, 'Black', 'MCOM', 15, 120, 'Levi''s');

INSERT INTO CATALOG_ITEM_MASTER (UPC_NBR, PRODUCT_ID, COLORWAY_ID, COLOR_NAME, TENANT_CODE, DIVISION_ID, DEPT_ID, BRAND_NAME)
VALUES ('070625891236', 560825, 142092, 'Red', 'MCOM', 15, 120, 'Levi''s');

INSERT INTO CATALOG_ITEM_MASTER (UPC_NBR, PRODUCT_ID, COLORWAY_ID, COLOR_NAME, TENANT_CODE, DIVISION_ID, DEPT_ID, BRAND_NAME)
VALUES ('070625891237', 560825, 142092, 'Red', 'MCOM', 15, 120, 'Levi''s');

COMMIT;


-- 3. Insert BQ Price Snapshot (Snapshot Date: 2026-12-12)

-- A. UPC 070625891234 (Black, Size M)
-- Past / Yesterday: Regular Ticket $120.00
INSERT INTO UPC_PRICE_SNAPSHOT 
(PRICE_SNAPSHOT_ID, SNAPSHOT_DATE, LOC_NBR, DIVISION, SKU_UPC_NBR, PRICE_TYPE, EVENT_ID, EVENT_NAME, FIRST_TICKET_PRICE, BEST_PRICE, PRIOR_PRICE, DISPLAY_CODE, START_TS, END_TS, FIRST_MARKDOWN_DATE, SALE_VALUE, ACTIVE_FLAG)
VALUES 
(UPC_PRICE_SNAPSHOT_SEQ.NEXTVAL, TO_DATE('2026-12-12','YYYY-MM-DD'), 875, 'MCOM', '070625891234', 'REGULAR', NULL, 'Everyday Regular Ticket', 120.00, 120.00, NULL, NULL, TO_TIMESTAMP('2026-11-01 00:00:00','YYYY-MM-DD HH24:MI:SS'), TO_TIMESTAMP('2026-12-12 04:59:59','YYYY-MM-DD HH24:MI:SS'), NULL, NULL, 'Y');

-- Present / Today: Winter Warm Up Promo $89.99 (Effective Dec 12 - Dec 15)
INSERT INTO UPC_PRICE_SNAPSHOT 
(PRICE_SNAPSHOT_ID, SNAPSHOT_DATE, LOC_NBR, DIVISION, SKU_UPC_NBR, PRICE_TYPE, EVENT_ID, EVENT_NAME, FIRST_TICKET_PRICE, BEST_PRICE, PRIOR_PRICE, DISPLAY_CODE, START_TS, END_TS, FIRST_MARKDOWN_DATE, SALE_VALUE, ACTIVE_FLAG)
VALUES 
(UPC_PRICE_SNAPSHOT_SEQ.NEXTVAL, TO_DATE('2026-12-12','YYYY-MM-DD'), 875, 'MCOM', '070625891234', 'PROMO', 'PCN-789012', 'Winter Warm Up Weekend', 120.00, 89.99, 120.00, 'WILL BE', TO_TIMESTAMP('2026-12-12 05:00:00','YYYY-MM-DD HH24:MI:SS'), TO_TIMESTAMP('2026-12-15 04:59:59','YYYY-MM-DD HH24:MI:SS'), NULL, 25.00, 'Y');

-- Future: One Day Sale Special $79.99 (Effective Dec 17 - Dec 18)
INSERT INTO UPC_PRICE_SNAPSHOT 
(PRICE_SNAPSHOT_ID, SNAPSHOT_DATE, LOC_NBR, DIVISION, SKU_UPC_NBR, PRICE_TYPE, EVENT_ID, EVENT_NAME, FIRST_TICKET_PRICE, BEST_PRICE, PRIOR_PRICE, DISPLAY_CODE, START_TS, END_TS, FIRST_MARKDOWN_DATE, SALE_VALUE, ACTIVE_FLAG)
VALUES 
(UPC_PRICE_SNAPSHOT_SEQ.NEXTVAL, TO_DATE('2026-12-12','YYYY-MM-DD'), 875, 'MCOM', '070625891234', 'PROMO', 'PCN-790114', 'One Day Sale Special', 120.00, 79.99, 120.00, NULL, TO_TIMESTAMP('2026-12-17 05:00:00','YYYY-MM-DD HH24:MI:SS'), TO_TIMESTAMP('2026-12-18 04:59:59','YYYY-MM-DD HH24:MI:SS'), NULL, 33.33, 'Y');


-- B. UPC 070625891236 (Red, Size M - Clearance Colorway)
-- Present / Today: Clearance Markdown $59.99 (Effective Dec 10 onwards)
INSERT INTO UPC_PRICE_SNAPSHOT 
(PRICE_SNAPSHOT_ID, SNAPSHOT_DATE, LOC_NBR, DIVISION, SKU_UPC_NBR, PRICE_TYPE, EVENT_ID, EVENT_NAME, FIRST_TICKET_PRICE, BEST_PRICE, PRIOR_PRICE, DISPLAY_CODE, START_TS, END_TS, FIRST_MARKDOWN_DATE, SALE_VALUE, ACTIVE_FLAG)
VALUES 
(UPC_PRICE_SNAPSHOT_SEQ.NEXTVAL, TO_DATE('2026-12-12','YYYY-MM-DD'), 875, 'MCOM', '070625891236', 'CLEARANCE', 'PCN-788100', 'Clearance Final Markdown', 120.00, 59.99, 120.00, NULL, TO_TIMESTAMP('2026-12-10 05:00:00','YYYY-MM-DD HH24:MI:SS'), NULL, TO_DATE('2026-12-10','YYYY-MM-DD'), 50.00, 'Y');

COMMIT;
```

---

## 7. Pilot Verification Queries

### Test 1: Single UPC Timeline Verification
```sql
SELECT 
    p.SKU_UPC_NBR,
    m.PRODUCT_ID,
    m.COLOR_NAME,
    p.PRICE_TYPE,
    p.EVENT_NAME,
    p.BEST_PRICE,
    p.START_TS,
    p.END_TS,
    CASE 
        WHEN p.END_TS <= SYSTIMESTAMP THEN 'YESTERDAY (PAST)'
        WHEN p.START_TS <= SYSTIMESTAMP AND (p.END_TS > SYSTIMESTAMP OR p.END_TS IS NULL) THEN 'TODAY (ACTIVE)'
        WHEN p.START_TS > SYSTIMESTAMP THEN 'FUTURE (30-DAY SCHEDULE)'
    END AS TIMELINE_STATUS
FROM UPC_PRICE_SNAPSHOT p
JOIN CATALOG_ITEM_MASTER m ON m.UPC_NBR = p.SKU_UPC_NBR AND m.TENANT_CODE = p.DIVISION
WHERE p.SKU_UPC_NBR = '070625891234'
  AND p.LOC_NBR = 875
  AND p.ACTIVE_FLAG = 'Y'
ORDER BY p.START_TS ASC;
```

### Test 2: Product Style Rollup (Dynamic Range Verification)
```sql
SELECT 
    m.PRODUCT_ID,
    m.TENANT_CODE,
    COUNT(DISTINCT p.SKU_UPC_NBR) AS TOTAL_UPCS,
    MIN(p.FIRST_TICKET_PRICE) AS ORIGINAL_TICKET,
    MIN(p.BEST_PRICE) AS MIN_RETAIL,
    MAX(p.BEST_PRICE) AS MAX_RETAIL,
    CASE 
        WHEN MIN(p.BEST_PRICE) = MAX(p.BEST_PRICE) 
        THEN '$' || TO_CHAR(MIN(p.BEST_PRICE), 'FM999.00')
        ELSE '$' || TO_CHAR(MIN(p.BEST_PRICE), 'FM999.00') || ' - $' || TO_CHAR(MAX(p.BEST_PRICE), 'FM999.00')
    END AS DISPLAY_PRICE_RANGE
FROM CATALOG_ITEM_MASTER m
JOIN UPC_PRICE_SNAPSHOT p 
    ON p.SKU_UPC_NBR = m.UPC_NBR 
   AND p.DIVISION = m.TENANT_CODE
   AND p.LOC_NBR = 875 
   AND p.ACTIVE_FLAG = 'Y'
WHERE m.PRODUCT_ID = 560825
  AND p.START_TS <= SYSTIMESTAMP 
  AND (p.END_TS > SYSTIMESTAMP OR p.END_TS IS NULL)
GROUP BY m.PRODUCT_ID, m.TENANT_CODE;
```
* **Expected Output:** Returns `$59.99 - $89.99`, correctly detecting the price range created by clearance colors.

---

## 8. Pilot REST API Specification

### 8.1 Single UPC Timeline Endpoint
* **Endpoint:** `GET /pilot/v1/pricing/upc/{upcNumber}?location=875`
* **Response (`200 OK`):**
```json
{
  "upcNumber": "070625891234",
  "productId": 560825,
  "colorwayId": 142091,
  "colorName": "Black",
  "location": 875,
  "division": "MCOM",
  "originalTicketPrice": 120.00,

  "yesterday": {
    "retail": 120.00,
    "priceType": "REGULAR",
    "eventName": "Everyday Regular Ticket",
    "effectiveDate": "2026-12-11T05:00:00Z"
  },

  "today": {
    "retail": 89.99,
    "priceType": "PROMO",
    "eventNumber": "PCN-789012",
    "eventName": "Winter Warm Up Weekend",
    "saleValue": "25% Off",
    "displayCode": "WILL BE",
    "effectiveFrom": "2026-12-12T05:00:00Z",
    "effectiveTo": "2026-12-15T04:59:59Z"
  },

  "future": [
    {
      "retail": 79.99,
      "priceType": "PROMO",
      "eventNumber": "PCN-790114",
      "eventName": "One Day Sale Special",
      "saleValue": "33% Off",
      "displayCode": null,
      "effectiveFrom": "2026-12-17T05:00:00Z",
      "effectiveTo": "2026-12-18T04:59:59Z"
    }
  ]
}
```

### 8.2 Product Master Style Roll-up Endpoint
* **Endpoint:** `GET /pilot/v1/pricing/product/{productId}?location=875`
* **Response (`200 OK`):**
```json
{
  "productId": 560825,
  "location": 875,
  "division": "MCOM",
  "brand": "Levi's",
  "totalChildUpcs": 4,

  "todaySummary": {
    "originalTicket": 120.00,
    "hasPriceRange": true,
    "retailMin": 59.99,
    "retailMax": 89.99,
    "displayPrice": "$59.99 - $89.99",
    "dominantPriceType": "MULTI"
  },

  "colorwaySummaries": [
    {
      "colorwayId": 142091,
      "colorName": "Black",
      "todayRetail": 89.99,
      "priceType": "PROMO",
      "eventName": "Winter Warm Up Weekend"
    },
    {
      "colorwayId": 142092,
      "colorName": "Red",
      "todayRetail": 59.99,
      "priceType": "CLEARANCE",
      "eventName": "Clearance Final Markdown"
    }
  ]
}
```

---

## 9. Pilot Execution Checklist & Success Criteria

### 9.1 Execution Steps (50% Foundation Milestone)
- [x] Define Pilot Scope & Hypotheses.
- [x] Document Schema DDL for `CATALOG_ITEM_MASTER` and `UPC_PRICE_SNAPSHOT`.
- [x] Populate Seed Data for Product `560825` covering past, present, and future states.
- [x] Validate Master-to-Snapshot join SQL queries.
- [ ] Connect GCP Service Account and execute test query against Pricing BQ pilot dataset.
- [ ] Implement `PilotPriceResource` in Spring/JAX-RS to serve the REST payload to PIM UI.

### 9.2 Pilot Acceptance Criteria (Go / No-Go for Full Rollout)
1. **Price Accuracy Parity:** 100% match between Pilot BQ price output and legacy pricing service output for active promotions on pilot items.
2. **PIM UI Response Time:** API latency stays under 10ms for single UPC and under 25ms for Product-level roll-ups.
3. **Merchandiser Usability:** PIM UI users can clearly read Yesterday, Today, and Upcoming 30-day promotional schedules without training or confusion.
