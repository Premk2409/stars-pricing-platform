# GEMINI.md — XYZ Pricing Management Platform

> Purpose: Persistent project context and implementation instructions for Gemini, Claude, ChatGPT, or any AI coding assistant.
> Status: Working project specification. Items marked **OPEN** are not confirmed business decisions.

---

## 1. Project overview

Build a pricing management application for **XYZ**.

The application receives pricing data from an upstream pricing source in **Google BigQuery**, stages/transforms it through GCP services, stores an operational copy in **PostgreSQL**, exposes it through **Spring Boot REST APIs**, and presents it through a **Vue.js frontend**.

The application must help users understand pricing at three business levels:

1. Product
2. Colorway
3. UPC

The UI should communicate pricing clearly. Users should not need to understand source table names, ETL implementation details, or database hierarchy to use the application.

### Core goals

- Reliably load an initial pricing dataset and subsequent incremental changes.
- Serve UI requests from PostgreSQL through Spring Boot APIs.
- Present Product, Colorway, and UPC pricing as three distinct screens/tabs.
- Make Default, Current, and Upcoming pricing easy to review.
- Clearly communicate whether a price is directly assigned, inherited, missing, not applicable, scheduled, or expired.
- Preserve traceability of data loads and source updates.
- Keep business rules explicit and configurable rather than embedding assumptions in UI code.

---

## 2. Technology direction

| Layer | Current direction |
|---|---|
| Source pricing data | Google BigQuery Views exposed by Macy's PRICE team (`Product`, `Colorway`, `UPC`, `Pricing`, `Pricing Rules`) |
| Cloud platform | Google Cloud Platform (GCP) |
| Ingestion model | **Pull-Based Ingestion**: Cloud Scheduler triggers our Cloud Run BigQuery Ingestion Service |
| Staging / Raw Archive | Google Cloud Storage (Internal landing/archive owned by us for raw snapshots & replay; PRICE team does not push files) |
| Incremental extraction | Cloud Run queries BigQuery views directly using source watermark or partitioned batch query |
| Daily scheduling | Cloud Scheduler (triggers nightly pull) |
| Optional event updates | Pub/Sub (NOT required for nightly batch pull; reserved for future near-real-time event streaming) |
| Operational database | Cloud SQL for PostgreSQL (4 core serving tables) |
| Backend | Java 25 / Spring Boot 4.2.0 (Spring Framework 7, Jakarta EE 11 / JPA 3.2) |
| Frontend | Vue.js 3 (Vite) with Atomic UI (`@atomic-ui/*`), PrimeVue, and CSG tokens |
| E2E Testing | Playwright (TypeScript) Page Object Model (POM) suite (`stars_pricing_test`) |
| Containerization | Docker (Multi-stage Dockerfiles for backend and frontend; `docker-compose` for local stack) |
| CI/CD Pipeline | GitLab CI/CD (`.gitlab-ci.yml`: test, SonarQube/Snyk security, container build, push, and deploy) |
| API style | REST/JSON |
| Deployment | GCP Cloud Run (serverless container runtime via GCP Artifact Registry) |

Do not introduce Oracle into this architecture unless a confirmed requirement is added. PostgreSQL is the operational serving database in the current design.

Do not query BigQuery for normal UI page requests. The UI calls Spring Boot; Spring Boot reads the operational PostgreSQL database.

---

## 3. High-level architecture and data flow

### 3.1 Pull-Based BigQuery Ingestion Pipeline

The Macy's **PRICE Team will expose BigQuery Views** (`Product`, `Colorway`, `UPC`, `Pricing`, `Pricing Rules`). They will **not push files** to Cloud Storage buckets.

Our architecture uses a **Pull-Based Pipeline**:

```text
Macy's PRICE Team BigQuery Views
(Product | Colorway | UPC | Pricing | Pricing Rules)
                       |
                       | (Direct Authenticated Query)
                       v
     +-----------------------------------+
     | Cloud Scheduler (Nightly Trigger) |
     +-----------------------------------+
                       |
                       v
     +-----------------------------------+
     | Cloud Run Ingestion Service       |
     | - Authenticate via Service Account|
     | - Query GBQ Views in Batches      |
     +-----------------------------------+
                       |
        +--------------+--------------+
        |                             |
        v (Optional Archive)          v
+-----------------------+     +-------------------------------+
| Google Cloud Storage  |     | Validation & Transformation   |
| (Raw snapshots,       |     | - Data quality & mapping      |
|  ingestion archives,  |     | - Deduplication & upsert      |
|  audit & replay)      |     | - Deletes / status handling   |
+-----------------------+     +-------------------------------+
                                      |
                                      v
                      +-------------------------------+
                      | Cloud SQL (PostgreSQL)        |
                      | 4 Core Tables:                |
                      | - priceable_items             |
                      | - item_base_prices            |
                      | - price_events                |
                      | - price_schedules             |
                      +-------------------------------+
                                      |
                                      v
                      +-------------------------------+
                      | Spring Boot 3 REST APIs       |
                      | /api/v1/tenants/{tenant}/...  |
                      +-------------------------------+
                                      |
                                      v
                      +-------------------------------+
                      | Vue.js 3 (Vite) + Atomic UI   |
                      | Product | Colorway | UPC tabs  |
                      +-------------------------------+
```

### 3.2 Nightly Ingestion Execution Workflow

1. **Trigger**: Cloud Scheduler fires on a scheduled nightly cron.
2. **Authentication**: Cloud Run Ingestion Service authenticates against BigQuery using a least-privilege GCP Service Account.
3. **Query**: Cloud Run executes parameterized queries against the PRICE team's approved BigQuery views.
4. **Batch Fetch**: Records are streamed/fetched in manageable cursor batches to keep memory overhead bounded.
5. **Validation & Transform**: Records are validated against schema constraints and mapped to our 3-tier domain model.
6. **Optional Staging**: Raw batches can be persisted to an internal Cloud Storage landing zone for audit, backup, and historical replay.
7. **PostgreSQL Upsert**: Records are loaded into temporary/staging tables and merged idempotently into `priceable_items`, `item_base_prices`, `price_events`, and `price_schedules`.
8. **Audit & Checkpoint**: The job logs execution status, row counts (extracted, inserted, updated, rejected), failure details, and updates the watermark only on full success.

**Important**: We should not automatically perform a blunt full-table truncate/replace every night. Prefer incremental ingestion using a source-provided `updated_at` timestamp or change sequence, combined with periodic reconciliation. If the PRICE team cannot provide reliable change tracking, a safe partitioned full-snapshot merge strategy must be agreed upon.

### 3.3 What Changes in Our Existing Architecture

| Component | Required Change |
|---|---|
| **BigQuery** | Query the PRICE team's approved views directly (no push files from PRICE). |
| **Cloud Storage** | No longer receives incoming exports from PRICE; serves as our private landing/archive zone for raw snapshots and replay. |
| **Cloud Scheduler** | Triggers our nightly pull extraction. |
| **Cloud Run** | Pulls from BigQuery views, validates, transforms, and merges into PostgreSQL. |
| **Pub/Sub** | Not required for nightly batch polling; reserved for future near-real-time streaming. |
| **Cloud SQL** | Remains our serving database (4 core tables). |
| **Spring Boot** | Remains our backend API layer. |
| **Vue.js** | No architectural change; consumes Spring Boot REST APIs. |

### 3.4 Optional near-real-time event flow

Only add this if the upstream system can publish reliable change events and near-real-time updates are required:

```text
Pricing source event
       |
       v
Pub/Sub topic
       |
       v
Cloud Run consumer
       |
       v
Validate and upsert PostgreSQL
```

Pub/Sub is not required for the initial full load or scheduled daily batch load. Do not draw it as a mandatory dependency for those paths.

---

## 4. Pricing domain

### 4.1 Pricing levels

The three pricing levels are:

| Level | Meaning | Example |
|---|---|---|
| Product | Price assigned to a product | Product PRD-10001 |
| Colorway | Price assigned to a specific color/variant of a product | Black colorway |
| UPC | Price assigned to an individual sellable unit | Black / size M / UPC |

Relationship:

```text
Product
  |
  +-- Colorway A
  |      +-- UPC 1
  |      +-- UPC 2
  |
  +-- Colorway B
         +-- UPC 3
         +-- UPC 4
```

A product can have multiple colorways; a colorway can have multiple UPCs.

Do not assume every product has pricing at all three levels. A price may be present at one level and absent at another.

### 4.2 Default, Current, Upcoming

The UI has three pricing views:

- **Default**: baseline/default price, if this concept exists in the upstream pricing data.
- **Current**: price effective on the current date/time.
- **Upcoming**: scheduled price whose effective start is in the future.

These may be derived from effective dates rather than being separate price types. Confirm the source representation before implementing final business logic.

Typical effective-date logic, subject to timezone and inclusive/exclusive boundary confirmation:

- Current: `effective_start <= now` and (`effective_end` is null or `effective_end >= now`)
- Upcoming: `effective_start > now`
- Expired: `effective_end < now`

Do not silently place expired records in Current or Upcoming. Expose expired records through Price History.

### 4.3 Direct and inherited pricing

The 3-tier pricing hierarchy and inheritance rules are confirmed per `TABLE_RELATIONS_AND_MIGRATION_DESIGN.md`:

- **Hierarchy Structure**:
  - `PRODUCT` (Root: `parent_priceable_item_id = NULL`, `root_product_id = business_id`)
  - `COLORWAY` (Child: `parent_priceable_item_id` points to `PRODUCT`)
  - `UPC` (Child: `parent_priceable_item_id` points to `COLORWAY`)

- **Resolution Precedence**:
  1. `UPC Specific Price` (highest priority)
  2. `Colorway Specific Price` (inherited if UPC has no direct active price)
  3. `Product Level Price` (inherited if neither UPC nor Colorway has a direct active price)
  4. `Base Ticket Price` (`item_base_prices.ticket_price` fallback)

- **Price Source Tracking**:
  The API and UI must return and display the origin of the effective price:
  - `priceSource: UPC_SPECIFIC`
  - `priceSource: COLORWAY_INHERITED`
  - `priceSource: PRODUCT_INHERITED`
  - `priceSource: BASE_TICKET`

- **Integrity Rule**:
  Never copy a parent price into child-level database records merely to make child tables appear populated. Preserve clean separation between directly assigned and inherited pricing.

### 4.4 Pricing events

Pricing events/promotions should be modeled and displayed separately from base prices. Do not overwrite base-price records with event values.

Event scope may be Product, Colorway, or UPC. Eligibility, priority, stacking, and conflict resolution rules are **OPEN**.

---

## 5. Frontend behavior and screens

Use **Vue.js 3 (Vite)** with the enterprise **Atomic UI** (`@atomic-ui/*`) component library, integrated with **CSG (Common Style Guide)**, **PrimeVue**, and **Tailwind CSS**. Nuxt and macys-cli are not required; use a standard Vue 3 + Vite single-page application setup.

### Core Atomic UI Components to Use
- **`@atomic-ui/tabs/Tabs`**: Navigation between Product Pricing, Colorway Pricing, and UPC Pricing tabs, and segmented tabs for Default, Current, and Upcoming views.
- **`@atomic-ui/dataTable/DataTable`**: Tabular price presentation with built-in sorting, date formatting (`dataType: 'date'`), and responsive stack layout (`<= 600px`).
- **`@atomic-ui/accordion/Accordion`**: Expandable rows on the Colorway screen to inspect associated UPC children inline.
- **`@atomic-ui/date-picker/DatePicker`**: Effective date range selection and point-in-time pricing inspection.
- **`@atomic-ui/skeleton/Skeleton` & `@atomic-ui/spinner/Spinner`**: Smooth loading states while backend APIs are queried.
- **`@atomic-ui/notification/Notification` & `@atomic-ui/toast/Toast`**: Clean display of `NO_DATA`, `NOT_APPLICABLE`, `PENDING`, or ingestion alerts.

### Shared page structure

- XYZ header and application navigation
- Product context/header
- Three tabs: Product Pricing, Colorway Pricing, UPC Pricing
- Three views: Default Pricing, Current Pricing, Upcoming Pricing
- Search/filter where appropriate
- Effective dates and status
- Responsive layout

### Screen 1: Product Pricing

Show product-level pricing records for the selected product.

Suggested fields:
- Pricing level
- Price
- Currency
- Effective from
- Effective to
- Status
- Price source (when inheritance applies)

### Screen 2: Colorway Pricing

Show one row per colorway.

Suggested fields:
- Colorway ID
- Colorway name
- SKU
- Price for selected view
- UPC count
- Status
- Price source

Allow a row to expand and show its UPCs as child rows. Do not force the user to navigate away just to inspect associated UPCs.

### Screen 3: UPC Pricing

Show individual UPC records, grouped or filterable by Colorway.

Suggested fields:
- UPC
- Colorway
- Size/variant attributes where available
- Price
- Currency
- Effective from/to
- Status
- Price source

### UX rules

- Select Current Pricing by default.
- Do not render empty tables without explanation.
- Backend should return explicit states such as `AVAILABLE`, `NO_DATA`, `NOT_APPLICABLE`, `PENDING`, `EXPIRED`.
- Show Upcoming only when scheduled data exists, or show a clear no-upcoming-pricing state.
- Default may be collapsed or secondary if it is not the primary workflow.
- Keep expired prices in Price History.
- Show the source of a price if inherited.
- Use pagination for large UPC/colorway lists.
- Search/filter should work within the selected screen.
- Do not hardcode sample data into production components.

---

## 6. Backend/API direction

Spring Boot 4.2.0 (Java 25, Spring Framework 7, Jakarta EE 11 / JPA 3.2) is the API layer. It reads PostgreSQL and returns UI-ready DTOs. Keep database entities separate from API response DTOs.

### REST Endpoints (Multi-Tenant)

```http
GET  /api/v1/tenants/{tenant}/products/{productId}/summary
GET  /api/v1/tenants/{tenant}/products/{productId}?view=CURRENT
GET  /api/v1/tenants/{tenant}/products/{productId}/colorways?view=CURRENT
GET  /api/v1/tenants/{tenant}/products/{productId}/upcs?view=CURRENT
GET  /api/v1/tenants/{tenant}/prices/{type}/{businessId}
POST /api/v1/tenants/{tenant}/prices/resolve-batch
GET  /api/v1/tenants/{tenant}/products/{productId}/history
GET  /api/v1/admin/ingestion/status
GET  /api/v1/admin/ingestion/runs
GET  /api/v1/admin/ingestion/runs/{runId}
GET  /api/v1/health
```

- Path parameter `{tenant}`: `'MCOM'` or `'BCOM'`.
- Path parameter `{type}`: `'PRODUCT'`, `'COLORWAY'`, or `'UPC'`.
- Query parameter `view`: `'DEFAULT'`, `'CURRENT'`, `'UPCOMING'`.

### Standard Summary DTO

The summary endpoint helps the UI dynamically configure tabs, active counts, and availability badges:

```json
{
  "tenant": "MCOM",
  "productId": 10001,
  "pricingAvailability": {
    "product": {
      "default": "AVAILABLE",
      "current": "AVAILABLE",
      "upcoming": "AVAILABLE"
    },
    "colorway": {
      "default": "AVAILABLE",
      "current": "AVAILABLE",
      "upcoming": "AVAILABLE"
    },
    "upc": {
      "default": "AVAILABLE",
      "current": "AVAILABLE",
      "upcoming": "NO_DATA"
    }
  }
}
```

### Standard Price Detail DTO

```json
{
  "tenant": "MCOM",
  "itemType": "UPC",
  "businessId": 70625891234,
  "parentColorwayId": 458921,
  "rootProductId": 10001,
  "effectivePrice": 24.99,
  "originalTicketPrice": 49.50,
  "currency": "USD",
  "status": "CURRENT",
  "priceSource": "UPC_SPECIFIC",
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

Confirm timezone and precision boundary semantics with the business/source system.

### API engineering rules

- Validate path/query parameters.
- Use consistent error response format.
- Add pagination and sorting for potentially large lists.
- Use DTOs; do not expose JPA entities directly.
- Keep price calculation/inheritance logic in a domain/service layer, not Vue components.
- Add OpenAPI/Swagger documentation.
- Use database indexes based on actual access patterns.
- Protect admin/ingestion endpoints with authorization.
- Include correlation/request IDs in logs.

---

## 7. PostgreSQL data design (Serving Database)

The operational PostgreSQL schema is confirmed per `TABLE_RELATIONS_AND_MIGRATION_DESIGN.md`. It consolidates the legacy 9-table Oracle model into **4 core operational tables** optimized for low-latency REST queries:

### Core Serving Tables
1. **`priceable_items`** (Hierarchical Registry)
   - `priceable_item_id` (BIGSERIAL, PK)
   - `tenant_code` (`'MCOM'`, `'BCOM'`)
   - `priceable_item_type` (`'PRODUCT'`, `'COLORWAY'`, `'UPC'`)
   - `business_id` (External Product ID, Colorway ID, or UPC)
   - `parent_priceable_item_id` (FK -> `priceable_items.priceable_item_id`, NULL for Product)
   - `root_product_id` (Business ID of root Product for fast single-query hierarchy rollups)
   - Unique constraint: `(tenant_code, priceable_item_type, business_id)`

2. **`item_base_prices`** (Baseline / Standing Ticket Prices)
   - `base_price_id` (BIGSERIAL, PK)
   - `priceable_item_id` (BIGINT, FK -> `priceable_items`, 1-to-1, UNIQUE)
   - `ticket_price`, `ticket_price_unaltered`, `suggested_retail_price`, `owned_price` (NUMERIC(10,2))

3. **`price_events`** (Promotional & Markdown Campaigns)
   - `price_event_id` (BIGSERIAL, PK)
   - `tenant_code` (`'MCOM'`, `'BCOM'`)
   - `price_change_number` (VARCHAR(64), UNIQUE)
   - `event_type` (`'MARKDOWN'`, `'PROMO'`, `'TICKET'`, `'CLEARANCE'`)
   - `start_time`, `end_time` (TIMESTAMPTZ)
   - `sale_value` (NUMERIC(10,2))

4. **`price_schedules`** (Resolved Active & Upcoming Retail Pricing)
   - `schedule_id` (BIGSERIAL, PK)
   - `price_event_id` (FK -> `price_events`)
   - `priceable_item_id` (FK -> `priceable_items`)
   - `start_time`, `end_time` (TIMESTAMPTZ)
   - `price_retail` (NUMERIC(10,2), final customer-facing price)
   - `price_original`, `stored_value`, `owned_value`, `sale_value`
   - `disabled_flag` (BOOLEAN, indexed with start/end time for active window lookups)
   - Unique constraint: `(price_event_id, priceable_item_id)`

### Ingestion Audit Tables
- `ingestion_runs` (run_id, run_type, status, source_watermark, row counts, start/end timestamps)
- `ingestion_watermarks` (dataset, last_successful_watermark, updated_at)
- `ingestion_errors` (run_id, record_identifier, error_reason, raw_payload)

---

## 8. Ingestion engineering requirements

Each ingestion run should capture:
- Run ID
- Run type: `FULL` or `INCREMENTAL`
- Status: `STARTED`, `SUCCEEDED`, `FAILED`, `PARTIAL` (final statuses to confirm)
- Start and end timestamps
- Source watermark/snapshot
- Rows extracted
- Rows inserted
- Rows updated
- Rows unchanged
- Rows rejected
- Error summary and trace/correlation ID

Required behavior:
- Idempotent upserts
- Retry strategy with bounded attempts
- Checkpoint/watermark management
- Duplicate detection
- Data validation
- Rejected-row handling
- Reconciliation counts
- Monitoring and alerting
- Secure credentials through Secret Manager or approved GCP secret mechanism
- Least-privilege service accounts

### Critical Dependencies Needed from the PRICE Team
To implement the pull-based ingestion service, we must confirm:
1. **BigQuery Project, Dataset, and View Names** (`Product`, `Colorway`, `UPC`, `Pricing`, `Pricing Rules`).
2. **Read Permissions** (IAM access on BigQuery views for our Cloud Run service account).
3. **Identifier Mapping** (Product, Colorway, and UPC business keys).
4. **Effective Dates** (Pricing effective-from and effective-to timestamps and boundary semantics).
5. **Change Tracking Field** (`updated_at` timestamp, sequence, or CDC watermark).
6. **Deletions / Discontinuations** (How deleted or deactivated pricing records are represented).
7. **Volume & Query SLA** (Expected record volume and query frequency limits).
8. **View Freshness** (Upstream view refresh schedule and freshness SLA).
9. **Schema Evolution** (Notification process for view schema modifications).

Full and incremental loads must be distinguishable in logs and operational dashboards.

---

## 9. Testing strategy

### Backend
- Unit tests for pricing status/effective-date logic
- Unit tests for inheritance/precedence only after rules are approved
- Repository tests against PostgreSQL-compatible test environment
- Controller/API integration tests
- Validation and error-response tests
- Pagination/filter/sort tests

### Ingestion
- Full-load test
- Incremental-load test
- Retry/idempotency test
- Late-arriving update test
- Duplicate input test
- Failed-run watermark test
- Delete/deactivation test if applicable
- Source-to-target reconciliation test

### Frontend
- Tab navigation
- Default/Current/Upcoming selection
- Search/filter
- Colorway expand/collapse
- Empty/no-data/not-applicable states
- Loading and API error states
- Responsive layout
- Inherited vs directly assigned price display

### End-to-End (E2E) Testing (Playwright)
- Standalone Playwright TypeScript project in `stars_pricing_test/`.
- Page Object Model (POM) pattern for UI screens (`NavigationPage`, `ProductPricingPage`, `ColorwayPricingPage`, `UpcPricingPage`).
- Full flow assertions verifying 3-tier precedence (`UPC > Colorway > Product > Base Ticket`).
- Tenant isolation assertions (`MCOM` vs `BCOM`).
- Network request interception and API validation.
- Integrated into GitLab CI/CD pipeline (`test:e2e` stage).

Use representative synthetic data for development. Never place production customer or confidential pricing data in source control or AI prompts unless explicitly approved.

---

## 10. Development conventions for AI coding assistants

When making changes:

1. Read this file and `PLAN.md` first.
2. Inspect the existing repository before creating or changing files.
3. Follow the project's existing package structure, naming, linting, formatting, and test conventions.
4. Do not replace working code or restructure the repository without explaining why.
5. Implement one vertical slice at a time: database → repository → service → API → Vue screen → tests.
6. Keep business rules out of UI components.
7. Do not invent source columns, business identifiers, API fields, or precedence rules.
8. Mark unresolved requirements as `OPEN` and ask a focused question when a decision blocks implementation.
9. Keep mock data isolated from production API code.
10. Add/update tests with every behavior change.
11. Update this file and `PLAN.md` when architecture or confirmed business decisions change.
12. Before finishing a task, report files changed, behavior implemented, tests run, and remaining questions.

### Preferred implementation order

- First inspect repository and existing source data contract.
- Establish PostgreSQL schema and migration strategy.
- Build full and incremental ingestion with auditability.
- Build read APIs and DTOs.
- Connect the three Vue screens.
- Add operational monitoring, security, and deployment.

---

## 11. Decisions & Open Items

### Confirmed Decisions (per `TABLE_RELATIONS_AND_MIGRATION_DESIGN.md` & Ingestion Architecture)
| Topic | Confirmed Architecture / Decision |
|---|---|
| **Ingestion Pipeline** | **Pull-Based Ingestion**: Cloud Scheduler triggers Cloud Run Ingestion Service to query PRICE team's BigQuery Views directly. PRICE team will not push files. |
| **Cloud Storage** | Internal landing zone and raw snapshot archive owned by us for backup, audit, and replay; not an external dropzone. |
| **Pub/Sub** | Not required for nightly batch polling; reserved for future near-real-time streaming. |
| **Serving Database** | PostgreSQL with 4 core tables: `priceable_items`, `item_base_prices`, `price_events`, `price_schedules` |
| **BigQuery Model** | Master event ledger (`stars_pricing.pricing_events_ledger`) & materialized view (`mv_current_prices`) |
| **Tenancy** | Multi-tenant: `'MCOM'` and `'BCOM'` |
| **Inheritance** | 3-tier hierarchy: Product -> Colorway -> UPC |
| **Precedence** | `UPC_SPECIFIC` > `COLORWAY_INHERITED` > `PRODUCT_INHERITED` > `BASE_TICKET` |
| **Default Price** | Standing baseline in `item_base_prices.ticket_price` |
| **Frontend Stack** | Vue 3 (Vite) + Atomic UI (`@atomic-ui/*`) / PrimeVue + CSG styling (Nuxt/macys-cli not required) |
| **Containerization** | Docker (multi-stage Dockerfiles for backend and frontend; `docker-compose` for local stack) |
| **CI/CD Pipeline** | GitLab CI/CD (`.gitlab-ci.yml`: test, security scanning, image build, GCP deployment) |
| **Runtime Deployment** | GCP Cloud Run serverless microservices via GCP Artifact Registry |

### Remaining Open Items
| Topic | Decision needed |
|---|---|
| Incremental vs Full Snapshot | Does PRICE team provide a reliable incremental change field (`updated_at` / sequence), or must we query the complete pricing dataset every night? |
| Deletes | Soft-delete via `disabled_flag = TRUE` vs tombstone |
| Effective dates | Exact timezone boundary conventions (e.g. UTC vs EST/EDT) |
| Events stacking | Can multiple promotional events stack or does lowest price win? |
| Editing scope | Read-only viewer initially vs admin mutation/override UI |
| Security | Corporate SSO/OIDC auth integration for Spring Boot |
