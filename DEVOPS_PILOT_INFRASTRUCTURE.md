# PIM Pricing BQ Pilot: GCP DevOps & Infrastructure Guide

This document outlines the step-by-step manual infrastructure setup required for the PIM Pricing BigQuery Integration Pilot on Google Cloud Platform (GCP).

All resources and project IDs are specifically mapped for our environment:
* **Our Application Project ID:** `stella-upm-proj` (Hosts Cloud SQL, Cloud Run services, Secret Manager, Artifact Registry, Cloud Scheduler).
* **Upstream BigQuery Project ID:** `upm-common-proj` (Hosts the `sku_pricing_daily_snapshot` dataset & views).
* **Target Region:** `us-central1`

It is structured to clearly define the resources, exact `gcloud` commands, and their relationships, making it straightforward to execute manually now and translate directly into Infrastructure as Code (Terraform) later.

---

## 1. Prerequisites & Project Setup

### 1.1 Set Active Project
```bash
gcloud config set project stella-upm-proj
```

### 1.2 Enable Required GCP APIs
Enable the required APIs on `stella-upm-proj`:
```bash
gcloud services enable \
  compute.googleapis.com \
  sqladmin.googleapis.com \
  run.googleapis.com \
  artifactregistry.googleapis.com \
  secretmanager.googleapis.com \
  cloudscheduler.googleapis.com \
  bigquery.googleapis.com
```

> **Note on BigQuery API:** `bigquery.googleapis.com` must be enabled on `stella-upm-proj` because queries are executed via jobs created in `stella-upm-proj` while referencing tables located in `upm-common-proj`.

---

## 2. Identity and Access Management (IAM) & Service Accounts

We define two least-privilege service accounts in `stella-upm-proj`.

### 2.1 Pilot Ingestion Service Account (`sa-stars-pricing-pilot`)
This account runs the `stars_pricing_ingestion` Cloud Run service. It queries BigQuery in `upm-common-proj` and writes results into Cloud SQL in `stella-upm-proj`.

1. **Create Service Account in `stella-upm-proj`:**
   ```bash
   gcloud iam service-accounts create sa-stars-pricing-pilot \
     --description="Stars Price Service Pilot Ingestion SA" \
     --display-name="sa-stars-pricing-pilot"
   ```

2. **Assign In-Project Roles (`stella-upm-proj`):**
   ```bash
   # Allows creating query jobs in stella-upm-proj
   gcloud projects add-iam-policy-binding stella-upm-proj \
     --member="serviceAccount:sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/bigquery.jobUser"

   # Allows connecting to Cloud SQL in stella-upm-proj
   gcloud projects add-iam-policy-binding stella-upm-proj \
     --member="serviceAccount:sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/cloudsql.client"

   # Allows accessing DB passwords in Secret Manager
   gcloud projects add-iam-policy-binding stella-upm-proj \
     --member="serviceAccount:sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/secretmanager.secretAccessor"
   ```

3. **Cross-Project Access Request (to PRICE / Data Team for `upm-common-proj`):**
   Request the `upm-common-proj` administrator to grant `roles/bigquery.dataViewer` on the pricing dataset:
   ```bash
   # Executed by admin of upm-common-proj:
   # Option A: Project-level read
   gcloud projects add-iam-policy-binding upm-common-proj \
     --member="serviceAccount:sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/bigquery.dataViewer"

   # Option B: Dataset-level read (Least privilege)
   bq add-iam-policy-binding upm-common-proj:pricing_mart \
     --member="serviceAccount:sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/bigquery.dataViewer"
   ```

---

### 2.2 Pilot Backend API Service Account (`sa-stars-pricing-api`)
This account runs the `stars_pricing_api` Cloud Run service to serve REST requests to PIM UI from Cloud SQL.

1. **Create Service Account:**
   ```bash
   gcloud iam service-accounts create sa-stars-pricing-api \
     --description="Stars Price Service Backend API SA" \
     --display-name="sa-stars-pricing-api"
   ```

2. **Assign In-Project Roles (`stella-upm-proj`):**
   ```bash
   gcloud projects add-iam-policy-binding stella-upm-proj \
     --member="serviceAccount:sa-stars-pricing-api@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/cloudsql.client"

   gcloud projects add-iam-policy-binding stella-upm-proj \
     --member="serviceAccount:sa-stars-pricing-api@stella-upm-proj.iam.gserviceaccount.com" \
     --role="roles/secretmanager.secretAccessor"
   ```

---

## 3. Database: Cloud SQL (PostgreSQL 16)

Provision the operational Cloud SQL instance in `stella-upm-proj`.

### 3.1 Instance Specifications
* **Instance ID:** `stars-pricing-db-pilot`
* **Region:** `us-central1`
* **Engine:** `POSTGRES_16`
* **Tier:** `db-custom-2-8192` (2 vCPU, 8 GB RAM)
* **Storage:** 50 GB SSD (Auto-grow enabled)
* **Connection Name:** `stella-upm-proj:us-central1:stars-pricing-db-pilot`

### 3.2 Provision Instance via gcloud
```bash
gcloud sql instances create stars-pricing-db-pilot \
  --database-version=POSTGRES_16 \
  --tier=db-custom-2-8192 \
  --region=us-central1 \
  --storage-type=SSD \
  --storage-size=50GB \
  --storage-auto-increase \
  --backup \
  --retained-backups-count=7
```

### 3.3 Create Database and User
```bash
# Create operational serving database
gcloud sql databases create stars_pricing \
  --instance=stars-pricing-db-pilot

# Create application user
gcloud sql users create stars_app_user \
  --instance=stars-pricing-db-pilot \
  --password="CHANGE_ME_SECURE_PASSWORD"
```

---

## 4. Secret Manager Setup

Store database credentials securely in `stella-upm-proj`.

```bash
# 1. Create DB password secret
echo -n "CHANGE_ME_SECURE_PASSWORD" | gcloud secrets create stars-db-password \
  --data-file=- \
  --replication-policy="automatic"

# 2. Grant access to both Service Accounts
gcloud secrets add-iam-policy-binding stars-db-password \
  --member="serviceAccount:sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com" \
  --role="roles/secretmanager.secretAccessor"

gcloud secrets add-iam-policy-binding stars-db-password \
  --member="serviceAccount:sa-stars-pricing-api@stella-upm-proj.iam.gserviceaccount.com" \
  --role="roles/secretmanager.secretAccessor"
```

---

## 5. Artifact Registry Setup

Create the Docker image repository in `stella-upm-proj`.

```bash
gcloud artifacts repositories create stars-pricing-repo \
  --repository-format=docker \
  --location=us-central1 \
  --description="Docker repository for Stars Pricing microservices"
```

* **Full Registry Path:** `us-central1-docker.pkg.dev/stella-upm-proj/stars-pricing-repo`

---

## 6. Cloud Run Microservices Configuration

The services will be built and pushed by CI/CD (`.gitlab-ci.yml`) to Artifact Registry.

### 6.1 Ingestion Service (`stars-pricing-ingestion`)
* **Service Name:** `stars-pricing-ingestion`
* **Service Account:** `sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com`
* **Cloud SQL Connection:** `stella-upm-proj:us-central1:stars-pricing-db-pilot`
* **Environment Variables:**
  * `SPRING_PROFILES_ACTIVE`: `gcp`
  * `BIGQUERY_PROJECT_ID`: `upm-common-proj`
  * `BIGQUERY_DATASET`: `pricing_mart`
  * `BIGQUERY_MOCK_MODE`: `false`
  * `SPRING_DATASOURCE_URL`: `jdbc:postgresql:///stars_pricing?cloudSqlInstance=stella-upm-proj:us-central1:stars-pricing-db-pilot&socketFactory=com.google.cloud.sql.postgres.SocketFactory`
  * `SPRING_DATASOURCE_USERNAME`: `stars_app_user`
* **Secrets:**
  * `SPRING_DATASOURCE_PASSWORD`: Secret `stars-db-password:latest`

### 6.2 Backend API Service (`stars-pricing-api`)
* **Service Name:** `stars-pricing-api`
* **Service Account:** `sa-stars-pricing-api@stella-upm-proj.iam.gserviceaccount.com`
* **Cloud SQL Connection:** `stella-upm-proj:us-central1:stars-pricing-db-pilot`
* **Environment Variables:**
  * `SPRING_PROFILES_ACTIVE`: `gcp`
  * `SPRING_DATASOURCE_URL`: `jdbc:postgresql:///stars_pricing?cloudSqlInstance=stella-upm-proj:us-central1:stars-pricing-db-pilot&socketFactory=com.google.cloud.sql.postgres.SocketFactory`
  * `SPRING_DATASOURCE_USERNAME`: `stars_app_user`
* **Secrets:**
  * `SPRING_DATASOURCE_PASSWORD`: Secret `stars-db-password:latest`

### 6.3 Frontend UI (`stars-pricing-ui`)
* **Service Name:** `stars-pricing-ui`
* **Allow Unauthenticated:** Yes (`--allow-unauthenticated`)
* **Environment Variables:**
  * `VITE_API_BASE_URL`: `https://stars-pricing-api-<HASH>-uc.a.run.app`

---

## 7. Cloud Scheduler Setup (Daily Snapshot Pull)

Automate the daily ingestion trigger for the 30-day BigQuery snapshot.

```bash
# 1. Create dedicated invoker service account
gcloud iam service-accounts create sa-scheduler-invoker \
  --description="Cloud Scheduler invoker for pricing ingestion" \
  --display-name="sa-scheduler-invoker"

# 2. Grant Cloud Run Invoker permission on stars-pricing-ingestion
gcloud run services add-iam-policy-binding stars-pricing-ingestion \
  --region=us-central1 \
  --member="serviceAccount:sa-scheduler-invoker@stella-upm-proj.iam.gserviceaccount.com" \
  --role="roles/run.invoker"

# 3. Create Daily Cloud Scheduler Job (Runs daily at 02:00 AM EST / 07:00 UTC)
gcloud scheduler jobs create http trigger-pilot-ingestion \
  --location=us-central1 \
  --schedule="0 2 * * *" \
  --time-zone="America/New_York" \
  --uri="https://stars-pricing-ingestion-<HASH>-uc.a.run.app/api/v1/ingestion/run?type=PILOT" \
  --http-method=POST \
  --oidc-service-account-email="sa-scheduler-invoker@stella-upm-proj.iam.gserviceaccount.com"
```

---

## 8. Terraform Mapping Reference (For Future IaC Migration)

When translating these manual steps into Terraform scripts, use the following resource mappings:

| Manual Component | Terraform Resource Type | Key Attributes |
|---|---|---|
| Enabled Services | `google_project_service` | `project = "stella-upm-proj"`, `service = "run.googleapis.com"` |
| Service Accounts | `google_service_account` | `account_id = "sa-stars-pricing-pilot"` |
| IAM Role Binding | `google_project_iam_member` | `project = "stella-upm-proj"`, `role = "roles/bigquery.jobUser"` |
| Cross-Project IAM | `google_bigquery_dataset_iam_member` | `project = "upm-common-proj"`, `dataset_id = "pricing_mart"`, `role = "roles/bigquery.dataViewer"` |
| Cloud SQL Instance | `google_sql_database_instance` | `database_version = "POSTGRES_16"`, `tier = "db-custom-2-8192"` |
| Cloud SQL Database | `google_sql_database` | `name = "stars_pricing"`, `instance = google_sql_database_instance.pilot.name` |
| Cloud SQL User | `google_sql_user` | `name = "stars_app_user"` |
| Secret Manager | `google_secret_manager_secret` & `_version` | `secret_id = "stars-db-password"` |
| Artifact Registry | `google_artifact_registry_repository` | `repository_id = "stars-pricing-repo"`, `format = "DOCKER"` |
| Cloud Run Services | `google_cloud_run_v2_service` | `template.service_account`, `template.volumes.cloud_sql_instance` |
| Cloud Scheduler | `google_cloud_scheduler_job` | `schedule = "0 2 * * *"`, `http_target.oidc_token` |
