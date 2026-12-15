# XYZ Pricing Management Platform

> End-to-end pricing management and serving platform for **MCOM** and **BCOM**.
> Designed for high-concurrency, low-latency UI queries and 3-tier pricing visibility (**Product -> Colorway -> UPC**).

---

## 1. System Architecture Overview

Our architecture uses a **Pull-Based BigQuery Ingestion Pipeline**. The upstream Macy's **PRICE Team will expose BigQuery Views** (`Product`, `Colorway`, `UPC`, `Pricing`, `Pricing Rules`) directly; they will **not push files** into Cloud Storage buckets.

```text
+-----------------------------------------------------------------------------------+
|                           MACY'S PRICE TEAM (UPSTREAM)                            |
|                               Google BigQuery Views                               |
|               (Product | Colorway | UPC | Pricing | Pricing Rules)                |
+-----------------------------------------------------------------------------------+
                                          |
                         Direct Authenticated Query (Pull)
                                          |
                                          v
+-----------------------------------------------------------------------------------+
|                        PULL-BASED INGESTION PIPELINE                              |
|                                                                                   |
|  [Cloud Scheduler]  ---> Triggers nightly cron run                                |
|          |                                                                        |
|          v                                                                        |
|  [Cloud Run Service] ---> Authenticate via Service Account                        |
|                          ---> Query BigQuery Views in Batches                     |
|                          ---> Validate, Transform, & Deduplicate                  |
|          |                                                                        |
|          +------------> [Internal Cloud Storage (Optional Archive)]               |
|          |              (Raw snapshots, audit trail, replay)                      |
|          v                                                                        |
|  [Staging & Upsert] ---> Idempotent merge into Cloud SQL PostgreSQL               |
+-----------------------------------------------------------------------------------+
                                          |
                                          v
+-----------------------------------------------------------------------------------+
|                        OPERATIONAL SERVING DATABASE                               |
|                         (Cloud SQL for PostgreSQL)                                |
|  - priceable_items (3-tier hierarchy)      - item_base_prices (baseline ticket)   |
|  - price_events (promotions / PCNs)        - price_schedules (resolved retail)    |
|  - ingestion_runs (audit & metrics)        - ingestion_errors (rejection logs)    |
+-----------------------------------------------------------------------------------+
                                          |
                                    < 10ms Latency
                                          v
+-----------------------------------------------------------------------------------+
|                            API / BUSINESS LAYER                                   |
|                      (Spring Boot 4.2.0 REST API - Java 25)                          |
|  - Multi-tenant routing (/api/v1/tenants/{tenant}/...)                            |
|  - 3-Tier Precedence Resolver (UPC > Colorway > Product > Base)                   |
|  - Batch Price Resolution (/prices/resolve-batch)                                 |
+-----------------------------------------------------------------------------------+
                                          |
                                    REST / JSON
                                          v
+-----------------------------------------------------------------------------------+
|                              FRONTEND CLIENT                                      |
|                       (Vue.js 3 + Vite SPA + Atomic UI)                           |
|  - Core Components: Tabs, DataTable, Accordion, DatePicker, Skeleton              |
|  - Screens: Product Pricing | Colorway Pricing | UPC Pricing                      |
|  - Views: Default Pricing   | Current Pricing  | Upcoming Pricing                 |
+-----------------------------------------------------------------------------------+
```

---

## 2. Core Architectural Memory & Specifications

### 2.1 Ingestion Architecture (Pull from BigQuery Views)
* **Source Views**: Queried directly from the PRICE team's dataset.
* **Extraction Strategy**:
  - Prefer incremental extraction based on `updated_at` timestamp or change sequence with periodic reconciliation.
  - If no reliable timestamp is available, execute a safe partitioned full-snapshot fetch with staging table merge.
* **Internal Cloud Storage**: Serves as our private landing zone and raw snapshot archive for audit, backup, and historical replay (PRICE team does not push files here).
* **Pub/Sub**: Not required for nightly batch polling; reserved for future real-time streaming if supported.
* **Dependencies from PRICE Team**:
  1. BigQuery project, dataset, and view names.
  2. IAM read permissions for our Cloud Run service account.
  3. Product, Colorway, and UPC identifier mappings.
  4. Pricing effective-from/to date boundaries and timezone rules.
  5. Updated timestamp or change sequence field.
  6. Deletions / discontinuations representation.
  7. Expected data volume and query frequency limits.
  8. View refresh schedule and freshness SLA.
  9. Schema change notification process.

---

### 2.2 Database Layer (PostgreSQL Serving DB)
Consolidates the legacy 9-table model into **4 core operational tables** indexed for sub-10ms queries:

1. **`priceable_items`**: Hierarchical 3-tier registry (`PRODUCT`, `COLORWAY`, `UPC`).
   - Self-referencing via `parent_priceable_item_id`.
   - `root_product_id` indexed for single-query hierarchy rollups.
   - Unique key: `(tenant_code, priceable_item_type, business_id)`.
2. **`item_base_prices`**: 1-to-1 baseline standing prices (`ticket_price`, `suggested_retail_price`, `owned_price`).
3. **`price_events`**: Promotional campaigns and PCNs (`event_type`, `start_time`, `end_time`, `sale_value`).
4. **`price_schedules`**: Resolved active and future customer-facing retail prices (`price_retail`, `price_original`, `disabled_flag`).
   - Composite index on `(priceable_item_id, start_time, end_time) WHERE disabled_flag IS FALSE`.

---

### 2.3 Backend Layer (Spring Boot 4.2.0 Microservice - Java 25)
* **Framework**: **Spring Boot 4.2.0** with **Spring Framework 7**, **Jakarta EE 11**, and **JPA 3.2**. Runs on **Java 25** (leveraging virtual threads for high concurrency).
* **Multi-Tenancy**: Built-in tenant isolation supporting `'MCOM'` and `'BCOM'`.
* **Resolution Precedence**:
  $$\text{UPC Specific} > \text{Colorway Inherited} > \text{Product Inherited} > \text{Base Ticket Price}$$
* **Price Sources**: Explicitly identifies whether a price is:
  - `UPC_SPECIFIC`
  - `COLORWAY_INHERITED`
  - `PRODUCT_INHERITED`
  - `BASE_TICKET`
* **Core REST Endpoints**:
  - `GET /api/v1/tenants/{tenant}/products/{productId}/summary`
  - `GET /api/v1/tenants/{tenant}/products/{productId}?view=CURRENT`
  - `GET /api/v1/tenants/{tenant}/products/{productId}/colorways?view=CURRENT`
  - `GET /api/v1/tenants/{tenant}/products/{productId}/upcs?view=CURRENT`
  - `GET /api/v1/tenants/{tenant}/prices/{type}/{businessId}`
  - `POST /api/v1/tenants/{tenant}/prices/resolve-batch` (for cart, checkout, or batch lookups)

---

### 2.4 Frontend Layer (Vue.js 3 + Vite + Atomic UI)
* **Architecture**: Lightweight single-page application built with standard **Vue 3** and **Vite** (Nuxt and macys-cli not required).
* **Enterprise Design System**: Integrated with **Atomic UI** (`@atomic-ui/*`), **PrimeVue**, and **CSG (Common Style Guide)** tokens.
* **Component Mapping**:
  - **`@atomic-ui/tabs/Tabs`**: Switching between Product, Colorway, and UPC screens, and toggling Default, Current, and Upcoming segmented views.
  - **`@atomic-ui/dataTable/DataTable`**: Tabular presentation with column sorting, date formatting (`dataType: 'date'`), and mobile stack layout (`<= 600px`).
  - **`@atomic-ui/accordion/Accordion`**: Inline expand/collapse of child UPCs under each Colorway row.
  - **`@atomic-ui/date-picker/DatePicker`**: Point-in-time pricing lookups and date range filtering.
  - **`@atomic-ui/skeleton/Skeleton` & `@atomic-ui/notification/Notification`**: Loading skeletons and explicit empty states (`AVAILABLE`, `NO_DATA`, `NOT_APPLICABLE`).

---

### 2.5 DevOps, Containerization & CI/CD
* **Docker Containerization**:
  - Multi-stage Dockerfile for **Spring Boot 4.2.0** (Eclipse Temurin Java 25 JRE, non-root user).
  - Multi-stage Dockerfile for **Vue 3** (Node 20 build stage $\rightarrow$ unprivileged Nginx serving stage).
  - `docker-compose.yml` for unified local developer environment (PostgreSQL 16, Spring Boot API, Vue 3 SPA).
* **GitLab CI/CD (`.gitlab-ci.yml`)**:
  - Stages: `lint` $\rightarrow$ `test` $\rightarrow$ `security` (SonarQube/Snyk) $\rightarrow$ `build` $\rightarrow$ `publish` (GCP Artifact Registry) $\rightarrow$ `deploy` (GCP Cloud Run).
  - Secrets managed through GCP Secret Manager and masked GitLab CI/CD variables.

---

## 3. Repository Documentation Map

| Document / Project | Purpose |
|---|---|
| **`README.md`** | High-level system architecture, core domain memory, and directory roadmap (this file). |
| **`IMPLEMENTATION_LOG.md`** | Chronological implementation memory journal, schema changes, and engineering step log. |
| **`GEMINI.md`** | Operational AI assistant memory, coding rules, engineering standards, and confirmed decisions. |
| **`PLAN.md`** | Phased delivery plan, sprint checklist, workstream dependencies, and decision log. |
| **`TABLE_RELATIONS_AND_MIGRATION_DESIGN.md`** | Exhaustive data model, Oracle-to-PostgreSQL/BigQuery mapping, DDL, and REST migration blueprints. |
| **`stars_pricing_api/`** | Spring Boot 4.2.0 REST API service (Java 25). |
| **`stars_pricing_ui/`** | Vue 3 + Vite SPA frontend. |
| **`stars_pricing_test/`** | Playwright TypeScript End-to-End (E2E) testing suite with POM. |
| **`stars_pricing_ingestion/`** | Pull-based BigQuery Ingestion service (Java 25, Spring Boot 4.2.0, Cloud Run). |
| **`GCP Pricing Data Platform Architecture-3.png`** | GCP cloud data platform architecture diagram. |
