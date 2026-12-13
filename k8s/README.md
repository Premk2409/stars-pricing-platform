# Google Kubernetes Engine (GKE) Deployment Guide

This directory contains production-ready Kubernetes manifests to run the Stars Pricing Platform on **Google Kubernetes Engine (GKE)** in `stella-upm-proj`.

## Architecture Overview
* **Namespace:** `stars-pricing`
* **GKE Workload Identity:** Connects Kubernetes Service Accounts (`ksa-pricing-api`, `ksa-pricing-ingestion`) to GCP IAM Service Accounts without keys.
* **Microservices:**
  - `stars-pricing-api`: 2 replicas, port 8080 (serves Spring Boot REST APIs)
  - `stars-pricing-ingestion`: 1 replica, port 8081 (pull-based BigQuery ingestion)
  - `stars-pricing-ui`: 2 replicas, port 80 (Vue 3 Nginx frontend)
* **Ingress:** GCE Ingress routing `/api/*` to `stars-pricing-api` and `/*` to `stars-pricing-ui`.

## Quick Deploy Steps

### 1. Connect kubectl to your GKE Cluster
```bash
gcloud container clusters get-credentials <CLUSTER_NAME> --region asia-south1 --project stella-upm-proj
```

### 2. Configure Secret for Database Password
```bash
kubectl create namespace stars-pricing --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic stars-pricing-secret \
  --namespace=stars-pricing \
  --from-literal=db-password="<YOUR_DB_PASSWORD>"
```

### 3. Bind GKE Workload Identity (One-Time Cluster IAM)
Allow GKE service accounts to impersonate GCP IAM service accounts:
```bash
# API Service Account:
gcloud iam service-accounts add-iam-policy-binding sa-stars-pricing-api@stella-upm-proj.iam.gserviceaccount.com \
  --role roles/iam.workloadIdentityUser \
  --member "serviceAccount:stella-upm-proj.svc.id.goog[stars-pricing/ksa-pricing-api]"

# Ingestion Service Account:
gcloud iam service-accounts add-iam-policy-binding sa-stars-pricing-pilot@stella-upm-proj.iam.gserviceaccount.com \
  --role roles/iam.workloadIdentityUser \
  --member "serviceAccount:stella-upm-proj.svc.id.goog[stars-pricing/ksa-pricing-ingestion]"
```

### 4. Apply All Manifests
```bash
kubectl apply -f k8s/
```

### 5. Check Rollout Status
```bash
kubectl get pods,svc,ingress -n stars-pricing
```
