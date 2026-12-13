# Stars Pricing Platform: GCP Deployment & Keyless CI/CD Architecture Guide

> **Document Version:** 1.0.0  
> **Last Updated:** December 13, 2026  
> **Target Audience:** DevOps Engineers, Backend Developers, Enterprise Architects  
> **Purpose:** Comprehensive, persistent reference guide documenting the complete end-to-end cloud infrastructure, multi-repository GitHub setup, keyless Workload Identity Federation (WIF) authentication, Artifact Registry, and Cloud Run deployments for the **Stars Pricing Management Platform**.

---

## 1. Environment & Architecture Metadata

| Attribute | Configured Value | Notes / Description |
|---|---|---|
| **Application GCP Project ID** | `stella-upm-proj` | Hosts Cloud Run, Artifact Registry, Cloud SQL, Secret Manager |
| **GCP Project Number** | `912904661812` | Mandatory numeric ID required for Workload Identity Federation |
| **Deployment Region** | `asia-south1` (Mumbai) | Region of the active Artifact Registry repository and Cloud Run |
| **Upstream BigQuery Project** | `upm-common-proj` | Houses source datasets (`pricing_mart.sku_pricing_daily_snapshot`) |
| **GitHub Account** | `Premk2409` (B Prem Kumar) | Owner of all 5 individual microservice repositories |
| **Artifact Registry** | `asia-south1-docker.pkg.dev/stella-upm-proj/stars-pricing-repo` | Docker repository for container images |
| **Authentication Standard** | OIDC Workload Identity Federation | **Keyless:** No downloadable JSON service account keys |

---

## 2. Multi-Repository Architecture (GitHub)

The platform is structured into 5 independent repositories under user **`Premk2409`**:

```text
                                  ┌──────────────────────────────────────────────┐
                                  │ Premk2409/stars-pricing-platform (Root Docs) │
                                  │ - Architecture, Docker Compose, DevOps Guide │
                                  └──────────────────────┬───────────────────────┘
                                                         │
             ┌───────────────────────────┬───────────────┴───────────────┬───────────────────────────┐
             ▼                           ▼                               ▼                           ▼
┌─────────────────────────┐ ┌─────────────────────────┐ ┌─────────────────────────┐ ┌─────────────────────────┐
│    stars-pricing-api    │ │    stars-pricing-ui     │ │ stars-pricing-ingestion │ │   stars-pricing-test    │
│  Spring Boot 4 / Java 21│ │   Vue 3 / Vite / TS     │ │  Spring Boot 4 / BQ SDK │ │ Playwright / TypeScript │
│  Cloud SQL PostgreSQL   │ │  PrimeVue + CSG Tokens  │ │ Pull-based BQ Ingestion │ │  End-to-End Test Suite  │
└─────────────────────────┘ └─────────────────────────┘ └─────────────────────────┘ └─────────────────────────┘
```

### Repository Details
1. **`Premk2409/stars-pricing-api`**
   - **URL:** [https://github.com/Premk2409/stars-pricing-api](https://github.com/Premk2409/stars-pricing-api)
   - **Tech:** Java 21 LTS, Spring Boot 3.4.3, Spring Data JPA, Flyway PostgreSQL migrations, Virtual Threads.
   - **Role:** Operational price serving REST API, 3-tier precedence resolver, and centralized ingestion controller.
2. **`Premk2409/stars-pricing-ui`**
   - **URL:** [https://github.com/Premk2409/stars-pricing-ui](https://github.com/Premk2409/stars-pricing-ui)
   - **Tech:** Vue 3.5 (Composition API), Vite 6, TypeScript 5.6, PrimeVue 4, Pinia 2.3.
   - **Role:** Frontend user interface for Product, Colorway, and UPC pricing with Default/Current/Upcoming views.
3. **`Premk2409/stars-pricing-ingestion`**
   - **URL:** [https://github.com/Premk2409/stars-pricing-ingestion](https://github.com/Premk2409/stars-pricing-ingestion)
   - **Tech:** Spring Boot 3.4.3, Google Cloud BigQuery SDK (`2.45.0`), PostgreSQL Driver.
   - **Role:** Pull-based ingestion from BigQuery views with offline synthetic fallback and idempotent upserts.
4. **`Premk2409/stars-pricing-test`**
   - **URL:** [https://github.com/Premk2409/stars-pricing-test](https://github.com/Premk2409/stars-pricing-test)
   - **Tech:** Playwright Test (TypeScript), Page Object Model (POM).
   - **Role:** Automated E2E verification across tenant switching, tab navigation, and price precedence.
5. **`Premk2409/stars-pricing-platform`**
   - **URL:** [https://github.com/Premk2409/stars-pricing-platform](https://github.com/Premk2409/stars-pricing-platform)
   - **Tech:** Docker Compose, Markdown architecture documentation, Pilot specifications.

---

## 3. Workload Identity Federation (WIF): Complete Configuration

Because enterprise GCP policies (`constraints/iam.disableServiceAccountKeyCreation`) prohibit downloading service account JSON keys, all CI/CD pipelines use **Google Cloud Workload Identity Federation (WIF)**.

```text
┌───────────────────────────┐           1. OIDC Token (Signed by GitHub)          ┌───────────────────────────┐
│       GitHub Actions      ├────────────────────────────────────────────────────►│ Google Cloud Security     │
│   (Premk2409 Repository)  │                                                     │ Token Service (STS)       │
└─────────────┬─────────────┘                                                     └─────────────┬─────────────┘
              │                                                                                 │
              │ 3. Returns Federated GCP Access Token                                           │ 2. Validates Claims &
              │    (Temporary 1-hour credentials)                                               │    Condition
              ▼                                                                                 ▼
┌───────────────────────────┐                                                     ┌───────────────────────────┐
│  Build & Push Container   ├────────────────────────────────────────────────────►│  Artifact Registry /      │
│  Deploy Microservice      │                                                     │  Cloud Run Service        │
└───────────────────────────┘                                                     └───────────────────────────┘
```

### 3.1 Workload Identity Pool Specifications
* **Pool Name:** `github-pool`
* **Location:** `global`
* **Resource Path:** `projects/912904661812/locations/global/workloadIdentityPools/github-pool`

### 3.2 OIDC Provider Specifications
* **Provider Name:** `github-provider`
* **Issuer URL:** `https://token.actions.githubusercontent.com`
* **Full Provider Resource Name:**
  ```text
  projects/912904661812/locations/global/workloadIdentityPools/github-pool/providers/github-provider
  ```
* **Attribute Mappings:**
  ```text
  google.subject           = assertion.sub
  attribute.repository     = assertion.repository
  attribute.repository_owner = assertion.repository_owner
  ```
* **Attribute Condition (CEL Security Guardrail):**
  ```cel
  assertion.repository_owner == 'Premk2409'
  ```
  *(Guarantees that only GitHub Actions workflows originating from repositories owned by `Premk2409` can authenticate against this pool).*

### 3.3 CI/CD Deployment Service Account
* **Service Account Email:** `sa-github-actions@stella-upm-proj.iam.gserviceaccount.com`
* **Project-Level IAM Roles:**
  * `Artifact Registry Writer` (`roles/artifactregistry.writer`)
  * `Cloud Run Developer` (`roles/run.developer` or `roles/run.admin`)
  * `Service Account User` (`roles/iam.serviceAccountUser`)
* **Workload Identity Binding:**
  * **Role:** `roles/iam.workloadIdentityUser`
  * **Member Principal:**
    ```text
    principalSet://iam.googleapis.com/projects/912904661812/locations/global/workloadIdentityPools/github-pool/attribute.repository_owner/Premk2409
    ```

---

## 4. GitHub Actions CI/CD Pipeline Reference

Each microservice repository contains `.github/workflows/ci-cd.yml` utilizing the official `google-github-actions/auth@v2` action without needing secret configuration:

```yaml
name: CI/CD - Stars Pricing API

on:
  push:
    branches: [ main ]
  workflow_dispatch:

permissions:
  contents: read
  id-token: write # Mandatory for GitHub Actions OIDC minting

env:
  GCP_PROJECT_ID: stella-upm-proj
  GCP_REGION: asia-south1
  ARTIFACT_REGISTRY: asia-south1-docker.pkg.dev/stella-upm-proj/stars-pricing-repo
  SERVICE_NAME: stars-pricing-api
  IMAGE_NAME: asia-south1-docker.pkg.dev/stella-upm-proj/stars-pricing-repo/stars-pricing-api
  WIF_PROVIDER: projects/912904661812/locations/global/workloadIdentityPools/github-pool/providers/github-provider
  WIF_SERVICE_ACCOUNT: sa-github-actions@stella-upm-proj.iam.gserviceaccount.com

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Set up JDK 21
        uses: actions/setup-java@v4
        with:
          java-version: '21'
          distribution: 'temurin'
          cache: maven
      - name: Run Maven Tests
        run: mvn -s settings.xml clean test

  build-and-deploy:
    needs: test
    if: github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      # 1. Keyless Auth via WIF
      - name: Authenticate to Google Cloud (Workload Identity)
        uses: google-github-actions/auth@v2
        with:
          workload_identity_provider: ${{ env.WIF_PROVIDER }}
          service_account: ${{ env.WIF_SERVICE_ACCOUNT }}

      # 2. Set up Cloud SDK & Docker
      - name: Set up Cloud SDK
        uses: google-github-actions/setup-gcloud@v2

      - name: Configure Docker for Artifact Registry
        run: gcloud auth configure-docker asia-south1-docker.pkg.dev --quiet

      # 3. Build & Push Image
      - name: Build and Push Docker Image
        run: |
          docker build -t ${IMAGE_NAME}:${{ github.sha }} -t ${IMAGE_NAME}:latest .
          docker push ${IMAGE_NAME}:${{ github.sha }}
          docker push ${IMAGE_NAME}:latest

      # 4. Deploy to Cloud Run
      - name: Deploy to Cloud Run
        run: |
          gcloud run deploy ${SERVICE_NAME} \
            --image ${IMAGE_NAME}:${{ github.sha }} \
            --region ${GCP_REGION} \
            --platform managed \
            --allow-unauthenticated \
            --service-account sa-stars-pricing-api@${GCP_PROJECT_ID}.iam.gserviceaccount.com \
            --set-env-vars SPRING_PROFILES_ACTIVE=gcp,SPRING_DATASOURCE_URL="jdbc:postgresql:///stars_pricing?cloudSqlInstance=stella-upm-proj:${GCP_REGION}:stars-pricing-db-pilot&socketFactory=com.google.cloud.sql.postgres.SocketFactory",SPRING_DATASOURCE_USERNAME=stars_app_user,INGESTION_SERVICE_URL="http://stars-pricing-ingestion:8081" \
            --set-secrets SPRING_DATASOURCE_PASSWORD=stars-db-password:latest \
            --add-cloudsql-instances stella-upm-proj:${GCP_REGION}:stars-pricing-db-pilot \
            --quiet
```

---

## 5. Centralized Ingestion Architecture (`stars_pricing_api`)

To prevent exposing internal batch endpoints directly to external consumers, **`stars_pricing_api`** serves as the unified gateway:

* **Triggering Ingestion**:
  ```http
  POST /api/v1/admin/ingestion/trigger?type=PILOT&limit=500
  ```
  * Handled by `AdminIngestionController.java`.
  * Proxies request via Spring `RestClient` to `stars-pricing-ingestion:8081`.
* **Real-Time Monitoring**:
  ```http
  GET /api/v1/admin/ingestion/status
  GET /api/v1/admin/ingestion/runs
  GET /api/v1/admin/ingestion/runs/{runId}
  ```
  * Directly queries Cloud SQL PostgreSQL tables (`ingestion_watermarks`, `ingestion_runs`, `ingestion_errors`) for instant status reporting.
* **Frontend Integration**:
  * Methods `pricingApi.getIngestionStatus()` and `pricingApi.triggerIngestion()` built into `stars_pricing_ui/src/services/pricingApi.ts`.

---

## 6. Enterprise Gotchas & Troubleshooting Solutions

This ledger documents the exact solutions to errors encountered during setup:

| Issue Encountered | Root Cause | Exact Solution |
|---|---|---|
| **JSON Key Download Blocked** | Enterprise org policy `constraints/iam.disableServiceAccountKeyCreation` is enforced. | Adopted **Workload Identity Federation (WIF)** for keyless OIDC token exchange. |
| **Cloud Shell Line-Wrap Failure** | Terminal width wraps long flags (>140 chars) and automatically sends premature `<Enter>` (`\n`). | Defined parameters in short shell variables (e.g. `MEMBER="principalSet://..."`) before executing `gcloud`. |
| **`Identity Pool does not exist (projects/stella-upm-proj/...)`** | GCP IAM policies require the **numeric Project Number**, not the text project ID. | Used `projects/912904661812/...` in all principal strings. |
| **`Attribute condition must reference provider's claims`** | In GCP CEL conditions, claims must reference the raw token using `assertion.<claim>`. | Condition set strictly as `assertion.repository_owner == 'Premk2409'`. |
| **`Repository "stars-pricing-repo" not found`** | Workflow was targeting `us-central1`, but the repository was pre-created in `asia-south1`. | Updated workflows to target `asia-south1-docker.pkg.dev`. |
| **`Permission iam.serviceAccounts.getAccessToken denied`** | Service account lacked `roles/iam.workloadIdentityUser` binding to the pool principal. | Added `add-iam-policy-binding` with role `roles/iam.workloadIdentityUser`. |
| **`Cloud Run Admin API disabled`** | `run.googleapis.com` API must be enabled on the project before deploying services. | Executed `gcloud services enable run.googleapis.com`. |

---

## 7. Step-by-Step Runbook: Taking Cloud Run Live

To complete the rollout and deploy the services:

### Step 1: Enable Cloud Run API in `stella-upm-proj`
In Cloud Shell:
```bash
gcloud services enable run.googleapis.com
```

### Step 2: Trigger GitHub Actions Deployment
Any commit pushed to `main` automatically triggers deployment. You can also manually trigger via GitHub Web UI (**Actions > Select Workflow > Run workflow**).

### Step 3: Verify Live Deployment
Once the pipeline finishes:
1. Copy the Service URL generated by Cloud Run (e.g., `https://stars-pricing-api-912904661812.asia-south1.run.app`).
2. Open Swagger UI:
   ```text
   https://<SERVICE_URL>/swagger-ui.html
   ```
3. Test Health Endpoint:
   ```bash
   curl https://<SERVICE_URL>/actuator/health
   ```
4. Verify Ingestion Trigger:
   ```bash
   curl -X POST "https://<SERVICE_URL>/api/v1/admin/ingestion/trigger?type=PILOT"
   ```
