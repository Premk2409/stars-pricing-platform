# Project-Pricing: Beta Version Implementation Log & Memory Journal

> **Purpose:** Persistent, chronological ledger of all engineering decisions, file creations, schema changes, and deployment steps for the **XYZ Pricing Management Platform Beta Version**.
> **Objective:** Deliver a working, end-to-end Beta application to **GCP Cloud QA** (PostgreSQL $\rightarrow$ Spring Boot 4 $\rightarrow$ Vue 3 + Atomic UI) ahead of final BigQuery view delivery from the PRICE team.

---

## 1. System Architecture Baseline

* **Database:** Cloud SQL for PostgreSQL 16 (4 core serving tables + 3 ingestion audit tables).
* **Backend:** Spring Boot 4 (Java 21 LTS, Spring Framework 7, Jakarta EE 11 / JPA 3.2).
* **Frontend:** Vue.js 3 + Vite SPA + Atomic UI (`@atomic-ui/*`) / PrimeVue + CSG tokens.
* **Upstream Ingestion:** Pull-based BigQuery Ingestion (Cloud Scheduler $\rightarrow$ Cloud Run Ingestion Service $\rightarrow$ Cloud SQL).
* **Containerization:** Multi-stage Dockerfiles + `docker-compose.yml` for unified local execution.
* **CI/CD:** GitLab CI/CD (`.gitlab-ci.yml`) targeting GCP Artifact Registry and Cloud Run.

---

## 2. Chronological Implementation Ledger

### Entry 001: 2026-12-01 — Schema Migrations & Synthetic Seed Data (Step 1)
* **Author:** Gemini CLI Agent
* **Scope:** Database Layer Foundation (PostgreSQL)
* **Files Created:**
  1. `backend/src/main/resources/db/migration/V1__init_serving_schema.sql`
  2. `backend/src/main/resources/db/migration/V2__seed_synthetic_pricing_data.sql`
* **Details of V1 (Schema DDL):**
  - **`priceable_items`**: 3-tier hierarchical registry (`PRODUCT`, `COLORWAY`, `UPC`).
    - Composite unique constraint: `uq_tenant_type_business (tenant_code, priceable_item_type, business_id)`.
    - Indexed `root_product_id` for single-query full hierarchy rollups.
    - Self-referencing `parent_priceable_item_id`.
  - **`item_base_prices`**: 1-to-1 baseline standing prices (`ticket_price`, `suggested_retail_price`, `owned_price`).
  - **`price_events`**: Promotional campaigns and PCNs (`event_type`, `start_time`, `end_time`, `sale_value`).
  - **`price_schedules`**: Active and future customer-facing retail prices (`price_retail`, `price_original`, `start_time`, `end_time`, `disabled_flag`).
    - Partial index on active schedules: `idx_schedules_item_active WHERE disabled_flag IS FALSE`.
    - Composite unique constraint: `uq_event_item (price_event_id, priceable_item_id)`.
  - **Audit Tables**: `ingestion_runs`, `ingestion_watermarks`, `ingestion_errors`.
* **Details of V2 (Synthetic Seed Data):**
  - Multi-tenant test fixtures for **`MCOM`** and **`BCOM`**.
  - **Product 10001 (MCOM - Men's Polo)**:
    - Colorway 1001 (Black) $\rightarrow$ UPCs 100101 (S), 100102 (M), 100103 (L).
    - Colorway 1002 (Navy) $\rightarrow$ UPCs 100201 (S), 100202 (M), 100203 (L).
  - **Product 20001 (BCOM - Cashmere Sweater)**:
    - Colorway 2001 (Ivory) $\rightarrow$ UPCs 200101 (XS), 200102 (S).
    - Colorway 2002 (Camel) $\rightarrow$ UPCs 200201 (S), 200202 (M).
  - **Pricing Scenarios Validated**:
    1. *Default View*: Standing base ticket price ($49.50 polo, $198.00 sweater).
    2. *Inherited Current Promo*: Fall Event ($34.99) defined at Product level, inherited by all child colorways and UPCs.
    3. *Colorway Specific Override*: Colorway 1002 (Navy) marked down to $29.99, overriding product promo and inherited by all Navy UPCs.
    4. *UPC Specific Clearance Override*: UPC 100101 (Black / S) marked down to $19.99 clearance, overriding parent promo while sibling UPCs remain at $34.99.
    5. *Upcoming Holiday Event*: Scheduled promotion starting in 30 days.
* **Verification / Status:** Ready for Flyway execution and JPA entity mapping.

---

### Entry 002: 2026-12-01 — Local Docker Compose & Spring Boot Microservice (Step 2)
* **Author:** Gemini CLI Agent
* **Scope:** Backend Serving Microservice & Local Containerization
* **Files Created / Modified:**
  1. `docker-compose.yml`: Local multi-container stack for PostgreSQL 16, Spring Boot API, and Vue 3 frontend.
  2. `backend/pom.xml`: Spring Boot 4 / Java 21, Spring Data JPA, PostgreSQL Driver, Flyway, Actuator, OpenAPI Swagger UI, and Testing.
  3. `backend/settings.xml`: Explicit Maven mirror configuration to prevent local enterprise proxy timeouts.
  4. `backend/src/main/resources/application.yml`: Configured datasource, Hikari pool, virtual threads (`spring.threads.virtual.enabled: true`), Flyway, and Swagger paths.
  5. `backend/src/main/java/com/macys/pricing/PricingApplication.java`: Main application entrypoint.
  6. Domain Enums: `PriceableItemType`, `PriceSource`, `PricingView`, `PricingStatus`, `PricingAvailability`.
  7. JPA Entities: `PriceableItem`, `ItemBasePrice`, `PriceEvent`, `PriceSchedule`.
  8. Repositories: `PriceableItemRepository`, `ItemBasePriceRepository`, `PriceScheduleRepository`.
  9. Core Services:
     - `PriceResolutionService.java`: 3-Tier Precedence Resolver implementing `UPC_SPECIFIC > COLORWAY_INHERITED > PRODUCT_INHERITED > BASE_TICKET`.
     - `ProductPricingService.java`: Assembles Product Summary availability matrix, Colorway pricing tree with nested UPCs, and batch lookups.
  10. REST Controllers:
     - `ProductPricingController.java`: Endpoints for `/summary`, `/{productId}`, `/colorways`, `/upcs`.
     - `PriceResolutionController.java`: Endpoints for single-item lookups and `/resolve-batch`.
  11. `WebConfig.java` & `GlobalExceptionHandler.java`: Global CORS mappings and REST error handling.
  12. `backend/Dockerfile`: Multi-stage build (Maven compile $\rightarrow$ Eclipse Temurin Java 21 JRE non-root user).
  13. Unit & Controller Tests:
     - `PriceResolutionServiceTest.java`: 4 unit tests verifying inheritance, override, and fallback precedence.
     - `ProductPricingControllerTest.java`: WebMvcTest verifying JSON contracts and availability matrix.
* **Verification & Test Results:**
  - `mvn compile`: SUCCESS (26 source files compiled on Java 21).
  - `mvn test`: SUCCESS (`Tests run: 6, Failures: 0, Errors: 0, Skipped: 0`).
  - `mvn package`: SUCCESS (Executable `pricing-service-1.0.0-SNAPSHOT.jar` generated).

---

### Entry 003: 2026-12-01 — Project Renames, stars_pricing_ui (Vue 3 + Vite), & GitLab CI/CD (Step 3 & 4)
* **Author:** Gemini CLI Agent
* **Scope:** Project Renaming, Frontend Architecture, and Enterprise CI/CD Pipeline
* **Actions Taken & Files Created / Modified:**
  1. **Standardized Directory & Artifact Renaming**:
     - Renamed `backend/` $\rightarrow$ `stars_pricing_api/`.
     - Updated `pom.xml`: `<artifactId>stars-pricing-api</artifactId>`, `<name>stars_pricing_api</name>`.
     - Updated `docker-compose.yml` to target `./stars_pricing_api` and `./stars_pricing_ui`.
  2. **Vue 3 (Vite) Frontend Application (`stars_pricing_ui/`)**:
     - `package.json`: Vue 3.5, PrimeVue 4, Pinia 2.3, Axios, Vite 6, TypeScript 5.6.
     - `vite.config.ts` & `tsconfig.json`: Configured bundler resolution, path aliases (`@/*`), and API proxying to `http://localhost:8080`.
     - `src/types/pricing.ts`: TypeScript contracts for `TenantCode`, `PriceDetail`, `ColorwayPricing`, `UpcPricing`, `ProductPricingSummary`.
     - `src/services/pricingApi.ts`: REST client connecting to `stars_pricing_api`.
     - `src/stores/pricingStore.ts`: Central Pinia reactive state managing selected tenant, product ID, active tab, and pricing view.
     - `src/components/HeaderNav.vue`: Top navigation bar with Macy's star branding, tenant toggle (`MCOM` vs `BCOM`), and product lookup.
     - `src/components/ViewSelector.vue`: Segmented selector for `DEFAULT`, `CURRENT`, and `UPCOMING` views.
     - `src/components/SourceBadge.vue`: Semantic visual pills for `UPC_SPECIFIC`, `COLORWAY_INHERITED`, `PRODUCT_INHERITED`, and `BASE_TICKET`.
     - `src/views/ProductPricingView.vue`: Screen 1 with large retail price display, ticket base, discount savings, and promo schedule metadata.
     - `src/views/ColorwayPricingView.vue`: Screen 2 with tabular colorway listing and accordion-style expandable child UPC rows.
     - `src/views/UpcPricingView.vue`: Screen 3 with searchable, colorway-filterable flat UPC list.
     - `src/App.vue`: Top-level application shell with product context header cards and availability tab badges.
     - `nginx.conf` & `stars_pricing_ui/Dockerfile`: Multi-stage build (Node 20 $\rightarrow$ Nginx Alpine reverse proxy).
  3. **GitLab CI/CD Pipeline (`.gitlab-ci.yml`)**:
     - Configured 5 pipeline stages: `lint`, `test`, `security`, `build`, `deploy`.
     - Automated unit tests (`mvn test`) and JUnit surefire report publishing.
     - Docker image build and push to GCP Artifact Registry (`us-central1-docker.pkg.dev`).
     - Cloud Run deployment jobs (`deploy:qa_backend` and `deploy:qa_frontend`) targeting GCP Cloud QA environment.
* **Verification & Test Results:**
  - `stars_pricing_api`: All unit tests passed (`6/6`), JAR packaged.
  - `stars_pricing_ui`: `npm run build` SUCCEEDED with full TypeScript check (`vue-tsc -b`) and asset bundling in 829ms.
* **Status**: Complete Beta Version ready for local execution via `docker compose up` and deployment to GCP Cloud Run QA.

---

### Entry 004: 2026-12-01 — Added and Renamed Playwright E2E Project (stars_pricing_test)
* **Author:** Gemini CLI Agent
* **Scope:** End-to-End Automated Testing & Quality Assurance
* **Actions Taken:**
  1. Created standalone Playwright TypeScript project utilizing Page Object Model (POM) pattern.
  2. Standardized directory and project name to **`stars_pricing_test`**.
  3. Created `NavigationPage.ts` and `ProductPricingPage.ts` for clean, decoupled UI selectors.
  4. Created test spec (`tests/e2e/pricing.spec.ts`) asserting 3-tier precedence and tenant context switching.
  5. Added `test:e2e` stage to `.gitlab-ci.yml` pipeline utilizing official Microsoft Playwright container.
  6. Updated `GEMINI.md`, `README.md`, and `PLAN.md`.
* **Verification:** `npx tsc --noEmit` compiled with 0 errors.

---

### Entry 005: 2026-12-01 — Scaffolded BigQuery Ingestion Service (stars_pricing_ingestion)
* **Author:** Gemini CLI Agent
* **Scope:** Upstream Ingestion Layer (Pull-Based BigQuery Pipeline on Cloud Run)
* **Actions Taken & Files Created / Modified:**
  1. **Microservice Structure (`stars_pricing_ingestion/`)**:
     - `pom.xml`: Java 21, Spring Boot 4/3.4.3, Google Cloud BigQuery SDK (`google-cloud-bigquery:2.45.0`), Spring Data JPA, PostgreSQL Driver, Lombok.
     - `application.yml`: Configured BigQuery views, batch size (500), and mock mode fallback.
     - `model/RawPriceRecord.java`: DTO representing rows from BigQuery views (`tenant_code`, `priceable_item_type`, `business_id`, `ticket_price`, `price_retail`, `price_change_number`, `source_updated_at`).
     - `model/IngestionResult.java`: Metrics DTO capturing extracted, inserted, updated, and rejected counts.
     - `config/BigQueryConfig.java`: Configures GCP BigQuery client with automated fallback to synthetic mode for offline local development.
     - `client/PriceBigQueryClient.java`: Executes parameterized SQL queries against BigQuery views with watermark filters (`WHERE source_updated_at > :watermark`).
     - `service/DataValidationService.java`: Validates business IDs, valid tenants (`MCOM`/`BCOM`), non-negative prices, and logical date ranges.
     - `service/DataTransformationService.java`: Executes idempotent PostgreSQL upserts (`ON CONFLICT ... DO UPDATE`) across `priceable_items`, `item_base_prices`, `price_events`, and `price_schedules`.
     - `service/IngestionOrchestratorService.java`: Implements the 8-step pull pipeline, updates `ingestion_runs` status, and advances `ingestion_watermarks`.
     - `controller/IngestionTriggerController.java`: HTTP endpoint for Cloud Scheduler (`POST /api/v1/ingestion/run?type=INCREMENTAL`) and status inspection (`GET /api/v1/ingestion/status`).
     - `Dockerfile`: Multi-stage Java 21 container build for Cloud Run.
  2. **Multi-Container Orchestration (`docker-compose.yml`)**:
     - Added `stars_pricing_ingestion` on port `8081` linked to PostgreSQL.
  3. **GitLab CI/CD Integration (`.gitlab-ci.yml`)**:
     - Added `test:ingestion`, `build:ingestion_docker`, and `deploy:qa_ingestion` stages.
  4. **Documentation Updates**:
     - Updated `README.md`, `PLAN.md`, and `IMPLEMENTATION_LOG.md`.
* **Verification & Test Results:**
  - `DataValidationServiceTest`: Verified valid record passing and rejection of negative prices / inverted date ranges.
  - `mvn compile & test`: BUILD SUCCESS (`9/9 classes compiled on Java 21`).
  - `mvn package`: Executable JAR `stars-pricing-ingestion-1.0.0-SNAPSHOT.jar` packaged successfully.

---

### Entry 006: 2026-12-13 — PIM Pricing BQ Pilot DevOps Setup & GCP Project Alignment
* **Author:** Gemini CLI Agent
* **Scope:** Cloud Infrastructure Planning & Project Environment Alignment
* **Actions Taken & Files Created / Modified:**
  1. **Created `DEVOPS_PILOT_INFRASTRUCTURE.md`**:
     - Documented step-by-step GCP manual setup commands with explicit `gcloud` CLI syntax.
     - Configured our project `stella-upm-proj` as the host for Cloud SQL, Cloud Run, Secret Manager, Artifact Registry, and Cloud Scheduler.
     - Configured upstream BigQuery project `upm-common-proj` with cross-project IAM requirements (`roles/bigquery.dataViewer` for `sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com`).
     - Included 1-to-1 Terraform mapping matrix for future IaC migration.
  2. **Updated Application Configuration**:
     - `stars_pricing_ingestion/src/main/resources/application.yml`: Set default `gcp-project-id` to `upm-common-proj` and dataset to `pricing_mart`.
     - `BigQueryConfig.java` & `PriceBigQueryClient.java`: Updated default `@Value` annotations to `upm-common-proj` and `pricing_mart`.
     - `.gitlab-ci.yml`: Updated `GCP_PROJECT_ID` variable to `stella-upm-proj`.
* **Verification & Test Results:**
  - `mvn test` in `stars_pricing_ingestion`: BUILD SUCCESS (all unit tests passing).

---

