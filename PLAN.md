# PLAN.md — XYZ Pricing Management Platform Delivery Plan

> Purpose: Execution roadmap for fast, controlled implementation.
> Status: Initial plan based on current discussions. Refine after source schema and business rules are confirmed.

---

## 1. Delivery objective

Deliver a working pricing application that:
1. Loads pricing data from BigQuery into PostgreSQL on GCP.
2. Supports initial full load and scheduled incremental loads.
3. Exposes pricing through Spring Boot REST APIs.
4. Presents Product, Colorway, and UPC pricing through Vue.js 3.
5. Shows Default, Current, and Upcoming pricing with clear availability/status.
6. Provides ingestion auditability, testing, security, and deployment readiness.

## 2. Workstreams and sequence

```text
Phase 0: Confirm source contract and business rules
                    |
                    v
Phase 1: Foundation and environments
                    |
                    v
Phase 2: PostgreSQL model and migrations
                    |
                    v
Phase 3: Initial full load
                    |
                    v
Phase 4: Incremental load and operations
                    |
                    v
Phase 5: Spring Boot read APIs
                    |
                    v
Phase 6: Vue.js Product / Colorway / UPC screens
                    |
                    v
Phase 7: End-to-end testing and reconciliation
                    |
                    v
Phase 8: Security, monitoring, CI/CD and release
```

Some frontend work can proceed in parallel using synthetic data and agreed API contracts. Do not integrate against guessed production source fields.

---

## 3. Phase 0 — Requirements and source discovery (PRICE Team Dependencies)

**Goal:** Remove the unknowns that could cause rework and establish formal contract with the PRICE team.

### Critical dependencies needed from the PRICE team
- [ ] BigQuery project, dataset, and view names (`Product`, `Colorway`, `UPC`, `Pricing`, `Pricing Rules`).
- [ ] Read permissions for our Cloud Run service account on the BigQuery views.
- [ ] Product, Colorway, and UPC business identifier mappings.
- [ ] Pricing effective-from and effective-to dates and timezone conventions.
- [ ] Updated timestamp or change sequence field (to determine incremental vs nightly snapshot query).
- [ ] How deleted or discontinued pricing records are represented (soft-delete vs flag).
- [ ] Expected data volume, partition layout, and query frequency limits.
- [ ] Upstream view refresh schedule and freshness SLA.
- [ ] Schema change notification and versioning process.

### Deliverables
- Source-to-target mapping from BigQuery views to PostgreSQL 4 core tables
- Approved pricing business-rule matrix (Precedence: UPC > Colorway > Product > Base)
- Initial multi-tenant API contract (`/api/v1/tenants/{tenant}/...`)
- Ingestion SLA and query quota assumptions

### Exit criteria
No implementation-critical source identifiers or price semantics are being guessed.

---

## 4. Phase 1 — GCP and application foundation

### Tasks
- [ ] Establish development, test/QA and production environment strategy.
- [ ] Create or configure GCP project resources.
- [ ] Configure service accounts with least privilege.
- [ ] Configure Secret Manager or approved secret storage.
- [ ] Provision Cloud SQL for PostgreSQL.
- [ ] Configure connectivity from Cloud Run to Cloud SQL.
- [ ] Create Cloud Storage staging bucket and retention policy.
- [ ] Configure Cloud Scheduler for the incremental schedule.
- [ ] Set up logging, metrics and alerting.
- [ ] Create Spring Boot 4 and Vue.js 3 repository/application structure.
- [ ] Add multi-stage `Dockerfile`s for backend and frontend.
- [ ] Add `docker-compose.yml` for local development (PostgreSQL, Backend, Frontend).
- [ ] Establish GitLab CI/CD pipeline (`.gitlab-ci.yml`: lint, test, build, containerize, push to Artifact Registry).

### Deliverables
- Deployable backend skeleton with Dockerfile
- Deployable frontend skeleton with Dockerfile
- Local development environment (`docker-compose.yml`)
- Automated GitLab CI/CD pipeline (`.gitlab-ci.yml`)
- PostgreSQL connectivity
- GCP environment configuration

---

## 5. Phase 2 — PostgreSQL model and migrations

### Confirmed serving schema (per `TABLE_RELATIONS_AND_MIGRATION_DESIGN.md`)

- [x] **`priceable_items`**: Hierarchical 3-tier item table (`priceable_item_id`, `tenant_code`, `priceable_item_type`, `business_id`, `parent_priceable_item_id`, `root_product_id`).
- [x] **`item_base_prices`**: 1-to-1 baseline ticket prices (`ticket_price`, `suggested_retail_price`, `owned_price`).
- [x] **`price_events`**: PCN promotions and markdown campaigns (`price_change_number`, `event_type`, `start_time`, `end_time`, `sale_value`).
- [x] **`price_schedules`**: Resolved active and scheduled retail prices (`price_retail`, `price_original`, `start_time`, `end_time`, `disabled_flag`).
- [ ] **`ingestion_runs`**: Audit table for extraction runs, status, row metrics, and watermarks.
- [ ] **`ingestion_errors`**: Rejected records, error reasons, and raw payloads.

### Migration & DDL tasks
- [ ] Create Flyway / Liquibase migration scripts for PostgreSQL serving tables.
- [ ] Apply indexes:
  - `priceable_items(tenant_code, priceable_item_type, business_id)`
  - `priceable_items(parent_priceable_item_id)`
  - `priceable_items(root_product_id)`
  - `price_schedules(priceable_item_id, start_time, end_time) WHERE disabled_flag IS FALSE`
  - `price_events(price_change_number)`
- [ ] Add unique constraints for idempotency (`uq_tenant_type_business`, `uq_event_item`).
- [ ] Test migration scripts against local / containerized PostgreSQL instance.

### Exit criteria
PostgreSQL schema is version-controlled, fully indexed for sub-10ms queries, and models the 3-tier hierarchy without data duplication.

---

## 6. Phase 3 — Initial load & pull ingestion pipeline

### Flow

```text
Macy's PRICE Team BigQuery Views
(Product | Colorway | UPC | Pricing | Pricing Rules)
                       |
                       v
Cloud Run Ingestion Service (pull-based query)
                       |
        +--------------+--------------+
        |                             |
        v (Optional Archive)          v
Internal Cloud Storage        Validation & Transformation
(Raw snapshots / replay)      (Mapping, deduplication, rules)
                                      |
                                      v
                              PostgreSQL Staging Tables
                                      |
                                      v
                              Cloud SQL PostgreSQL (Upsert)
```

### Tasks
- [ ] Implement authenticated BigQuery client in Cloud Run using service account.
- [ ] Query PRICE team's approved BigQuery views in chunked/batched fetches.
- [ ] Validate required fields, business keys, and 3-tier relations.
- [ ] Transform source records into the 4 operational entities (`priceable_items`, `item_base_prices`, `price_events`, `price_schedules`).
- [ ] [Optional] Archive raw extracted batches to internal Cloud Storage for replay/audit.
- [ ] Load records into staging tables and execute idempotent upserts.
- [ ] Capture rejected rows and reasons in `ingestion_errors`.
- [ ] Log metrics and execution status in `ingestion_runs`.
- [ ] Support safe retry, restart, and idempotent reruns without duplicate creation.
- [ ] Reconcile source view record counts against PostgreSQL target tables.

### Exit criteria
Initial dataset can be pulled from BigQuery views, validated, transformed, merged into PostgreSQL, and fully reconciled.

---

## 7. Phase 4 — Daily pull-based ingestion & scheduling

### Flow

```text
Cloud Scheduler (Nightly cron trigger)
      |
      v
Cloud Run Ingestion Service
      |
      v
BigQuery Views (Query changed records since last watermark, or snapshot merge)
      |
      v
Validation & Transformation
      |
      v
PostgreSQL Idempotent Merge / Upsert
      |
      v
Commit Successful Watermark / Ingestion Run Log
```

### Tasks
- [ ] Configure Cloud Scheduler to trigger Cloud Run nightly ingestion endpoint.
- [ ] Implement pull query:
  - If `updated_at` / sequence provided: incremental query from last successful watermark.
  - If full snapshot required: safe partitioned batch fetch with staging table merge.
- [ ] Implement deletes / deactivations handling based on source representation.
- [ ] Ensure all writes are idempotent.
- [ ] Advance watermark in `ingestion_watermarks` only upon 100% successful completion.
- [ ] Add bounded retries, error alerting, and Cloud Monitoring dashboards.
- [ ] Define and test failure recovery / replay procedure.

### Optional near-real-time path
- [ ] Pub/Sub is **NOT** required for nightly batch polling.
- [ ] Reserve Pub/Sub only if upstream real-time event streaming becomes available.

### Exit criteria
Nightly Cloud Scheduler job pulls source changes from BigQuery views, updates PostgreSQL idempotently, and logs complete audit metrics.

---

## 8. Phase 5 — Spring Boot 4.2.0 APIs (Java 25)

### Core API endpoints (per `TABLE_RELATIONS_AND_MIGRATION_DESIGN.md`)

- [ ] `GET /api/v1/tenants/{tenant}/products/{productId}/summary`: Availability across tiers and views
- [ ] `GET /api/v1/tenants/{tenant}/products/{productId}`: Product-level price & details
- [ ] `GET /api/v1/tenants/{tenant}/products/{productId}/colorways`: Colorways list with resolved prices
- [ ] `GET /api/v1/tenants/{tenant}/products/{productId}/upcs`: UPCs list with inheritance & attributes
- [ ] `GET /api/v1/tenants/{tenant}/prices/{type}/{businessId}`: Single item effective price by level (`PRODUCT`, `COLORWAY`, `UPC`)
- [ ] `POST /api/v1/tenants/{tenant}/prices/resolve-batch`: Fast batch resolution for checkout/cart/UI UPC lists
- [ ] `GET /api/v1/tenants/{tenant}/products/{productId}/history`: Audit & historical price changes
- [ ] `GET /api/v1/admin/ingestion/status`: Ingestion pipeline monitoring
- [ ] `GET /api/v1/admin/ingestion/runs`: Ingestion run execution logs

### Implementation tasks
- [ ] Define request/response DTOs.
- [ ] Implement repositories and indexes.
- [ ] Implement service layer and pricing status logic.
- [ ] Implement explicit availability states.
- [ ] Add pagination, filtering and sorting.
- [ ] Add validation and consistent error responses.
- [ ] Add OpenAPI documentation.
- [ ] Add unit and integration tests.
- [ ] Confirm APIs do not query BigQuery on normal UI requests.

### Exit criteria
APIs return consistent, documented, paginated pricing data from PostgreSQL.

---

## 9. Phase 6 — Vue.js 3 pricing screens (Atomic UI / PrimeVue)

### Core UI component stack
- **Tabs**: `@atomic-ui/tabs/Tabs` for pricing level and view selection
- **Data Tables**: `@atomic-ui/dataTable/DataTable` with built-in sorting, date handling, and responsive layout
- **Expandable Rows**: `@atomic-ui/accordion/Accordion` for Colorway child UPCs
- **Date Filtering**: `@atomic-ui/date-picker/DatePicker`
- **Feedback & States**: `@atomic-ui/skeleton/Skeleton`, `@atomic-ui/spinner/Spinner`, `@atomic-ui/notification/Notification`

### Shared application shell
- [ ] Header/navigation for XYZ (integrated with CSG branding)
- [ ] Product search/selection using `@atomic-ui/search` and `@atomic-ui/inputText`
- [ ] Product context header
- [ ] Product Pricing, Colorway Pricing, UPC Pricing tabs (`@atomic-ui/tabs`)
- [ ] Default, Current, Upcoming view selector (`@atomic-ui/tabs` segmented mode)
- [ ] Loading skeletons (`@atomic-ui/skeleton`), error alerts, and empty state notifications
- [ ] Responsive layout supporting mobile stack layout (`<= 600px`)

### Product Pricing screen
- [ ] Display product-level price records in `@atomic-ui/dataTable`.
- [ ] Show amount, currency, effective dates (`dataType: 'date'`) and status.
- [ ] Show price source when inheritance applies (`priceSource: PRODUCT`).
- [ ] Handle no-data/not-applicable states with `@atomic-ui/notification`.

### Colorway Pricing screen
- [ ] Display one row per colorway using `@atomic-ui/dataTable`.
- [ ] Show selected-view price, SKU, and UPC count.
- [ ] Expand/collapse child UPCs using `@atomic-ui/accordion`.
- [ ] Search/filter colorways.
- [ ] Show direct/inherited source clearly (`priceSource: COLORWAY`).

### UPC Pricing screen
- [ ] Display individual UPCs in paginated `@atomic-ui/dataTable`.
- [ ] Show colorway and variant attributes (size, fit).
- [ ] Show price, currency, effective dates, and status.
- [ ] Search/filter and paginate via Atomic UI pagination.
- [ ] Show direct/inherited source clearly (`priceSource: UPC`).

### Integration tasks
- [ ] Replace prototype mock data with Spring Boot API calls.
- [ ] Centralize API client and error handling.
- [ ] Keep pricing business rules in backend.
- [ ] Add component tests for core interactions.

### Exit criteria
All three screens work against the APIs using Atomic UI components and correctly represent all availability states.

---

## 10. Phase 7 — End-to-end quality and reconciliation

- [ ] Verify full-load source/target counts.
- [ ] Verify incremental changes appear in the UI within the agreed SLA.
- [ ] Compare sample source records with API and UI values.
- [ ] Test Product, Colorway and UPC records independently.
- [ ] Test records with no pricing at one or more levels.
- [ ] Test effective-date transitions.
- [ ] Test future pricing becoming current.
- [ ] Test expired pricing/history.
- [ ] Test inherited price display after rules are approved.
- [ ] Test large UPC/colorway result sets.
- [ ] Test ingestion failures and replay.
- [ ] Test authorization for user and admin operations.
- [ ] Conduct performance and basic security testing.

---

## 11. Phase 8 — Release readiness & GitLab CI/CD

- [ ] Finalize authentication and role/permission model.
- [ ] Verify GCP service account permissions (least privilege).
- [ ] Verify secrets are stored in GCP Secret Manager / GitLab CI/CD masked variables.
- [ ] Configure GitLab CI/CD pipeline (`.gitlab-ci.yml`):
  - Stage 1: `lint` (ESLint, Checkstyle, Spotless)
  - Stage 2: `test` (JUnit 5, Mockito, Vitest)
  - Stage 3: `security` (SonarQube, Snyk container & dependency scan)
  - Stage 4: `build` (Docker multi-stage builds for Backend & Frontend)
  - Stage 5: `publish` (Push tagged images to GCP Artifact Registry)
  - Stage 6: `deploy` (Deploy to Cloud Run dev/stage/prod)
- [ ] Configure health/readiness checks (`/actuator/health`).
- [ ] Configure Cloud Monitoring dashboards and alerts.
- [ ] Document operational runbook and disaster recovery / replay.
- [ ] Obtain business sign-off on pricing rules and UI.
- [ ] Obtain release approval.

---

## 12. Suggested repository structure

Adapt this to the repository that already exists; do not force a restructure if conventions differ.

```text
xyz-pricing/
├── .gitlab-ci.yml                 # GitLab CI/CD pipeline definition
├── docker-compose.yml             # Local developer stack (Postgres, Backend, Frontend)
├── GEMINI.md                      # Persistent AI assistant project memory
├── IMPLEMENTATION_LOG.md          # Chronological memory journal of implementations
├── PLAN.md                        # Phased implementation roadmap
├── README.md                      # Architecture blueprint & documentation map
├── stars_pricing_api/             # Spring Boot 4.2.0 REST Microservice (Java 25)
│   ├── Dockerfile                 # Multi-stage Java 25 build
│   ├── pom.xml
│   └── src/
│       ├── main/
│       │   ├── java/com/macys/pricing/
│       │   └── resources/
│       │       ├── application.yml
│       │       └── db/migration/  # Flyway PostgreSQL migrations
│       └── test/
├── stars_pricing_ui/              # Vue 3 (Vite) Single-Page Application
│   ├── Dockerfile                 # Multi-stage Nginx container build
│   ├── package.json
│   ├── vite.config.ts
│   └── src/
│       ├── components/            # HeaderNav, ViewSelector, SourceBadge
│       ├── views/                 # ProductPricingView, ColorwayPricingView, UpcPricingView
│       ├── stores/                # Pinia reactive state
│       └── services/              # Axios client for Spring Boot APIs
├── stars_pricing_test/            # Playwright TypeScript E2E Test Suite (Page Object Model)
│   ├── package.json
│   ├── playwright.config.ts
│   └── tests/e2e/
└── stars_pricing_ingestion/       # Cloud Run BigQuery Ingestion Service (Java 25)
    ├── Dockerfile                 # Multi-stage Java 25 build
    ├── pom.xml
    └── src/
```

---

## 13. First development sprint — recommended order

Keep the first sprint focused on one end-to-end read-only vertical slice.

1. [x] Agree product, colorway, and UPC keys and 3-tier hierarchy (`TABLE_RELATIONS_AND_MIGRATION_DESIGN.md`).
2. [x] Confirm inheritance precedence (`UPC_SPECIFIC` > `COLORWAY_INHERITED` > `PRODUCT_INHERITED` > `BASE_TICKET`).
3. [x] Create a small synthetic dataset covering Product, Colorway, and UPC tiers for `MCOM` and `BCOM` (`V2__seed_synthetic_pricing_data.sql`).
4. [x] Create PostgreSQL Flyway migrations for the 4 core serving tables (`V1__init_serving_schema.sql`).
5. [x] Seed synthetic records into local / test PostgreSQL container (`docker compose up`).
6. [x] Implement Spring Boot Summary and Product Pricing REST APIs (`/api/v1/tenants/{tenant}/products/{productId}/...`).
7. [x] Implement Product Pricing screen in Vue 3 (Vite) using `@atomic-ui/tabs` and `@atomic-ui/dataTable`.
8. [x] Add API and UI unit/integration tests (`6/6 passed`).
9. [x] Extend to Colorway screen (`@atomic-ui/accordion` for child UPCs) and UPC screen.

This gives an early demonstrable result without waiting for the entire GCP BigQuery extraction pipeline.

---

## 14. Definition of done

A feature is complete only when:
- Acceptance criteria are met.
- Business logic is implemented in the correct layer.
- Validation and error handling are present.
- Automated tests are added and passing.
- API/UI documentation is updated where needed.
- No unapproved business assumptions are introduced.
- Relevant logs/metrics are available.
- `GEMINI.md` and `PLAN.md` are updated if a project decision or milestone changed.

---

## 15. Decision log

Record confirmed decisions here with date, owner, and rationale.

| Date | Decision | Status | Owner / rationale |
|---|---|---|---|
| Confirmed | BigQuery is the analytical pricing event store (`stars_pricing.pricing_events_ledger`) | Confirmed | Auditability & enterprise event history |
| Confirmed | PostgreSQL is the operational serving database (4 core tables) | Confirmed | Sub-10ms UI REST API latencies |
| Confirmed | Multi-tenancy support for `'MCOM'` and `'BCOM'` | Confirmed | Core table schema & API routes |
| Confirmed | Spring Boot 4.2.0 (Java 25) provides multi-tenant REST APIs | Confirmed | Backend service layer (Spring Framework 7, Jakarta EE 11) |
| Confirmed | Vue.js 3 (Vite) + Atomic UI (`@atomic-ui/*`) / PrimeVue + CSG styling | Confirmed | Standard SPA; Nuxt and macys-cli not required |
| Confirmed | Containerization: Docker (multi-stage builds, docker-compose) | Confirmed | Standardized container artifacts & local dev stack |
| Confirmed | CI/CD: GitLab CI/CD (`.gitlab-ci.yml`) | Confirmed | Automated lint, test, security, build, and GCP Cloud Run deploy |
| Confirmed | Three pricing tiers: Product -> Colorway -> UPC | Confirmed | Self-referencing `priceable_items` table |
| Confirmed | Precedence: UPC > Colorway > Product > Base Ticket | Confirmed | Resolved via SQL `COALESCE` / service layer |
| Confirmed | Three pricing views: Default, Current, Upcoming | Confirmed | Derived from `effective_start`/`effective_end` & base price |
