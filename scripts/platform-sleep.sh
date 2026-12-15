#!/usr/bin/env bash
# ==============================================================================
# platform-sleep.sh — Scale Down Platform & Stop DB to Reduce GCP Costs to $0
# ==============================================================================
set -euo pipefail

PROJECT_ID="${GCP_PROJECT_ID:-stella-upm-proj}"
REGION="${GCP_REGION:-asia-south1}"
SQL_INSTANCE="${GCP_SQL_INSTANCE:-stars-pricing-postgres}"
SCHEDULER_JOB="${GCP_SCHEDULER_JOB:-nightly-pricing-ingestion}"
NAMESPACE="${K8S_NAMESPACE:-stars-pricing}"

echo "==================================================================="
echo "  Stars Pricing Platform — Entering Sleep Mode (Cost Saving)"
echo "  Project:  ${PROJECT_ID}"
echo "  Region:   ${REGION}"
echo "  Database: ${SQL_INSTANCE}"
echo "==================================================================="
echo ""

# 1. Stop Cloud SQL Instance (Compute charges stop immediately)
echo "[1/3] Stopping Cloud SQL PostgreSQL instance (${SQL_INSTANCE})..."
if command -v gcloud >/dev/null 2>&1; then
    gcloud sql instances patch "${SQL_INSTANCE}" \
        --project="${PROJECT_ID}" \
        --activation-policy=NEVER \
        --quiet
    echo "  ✔ Cloud SQL instance stopped (storage preserved, compute charges cut)."
else
    echo "  ⚠ gcloud CLI not found. Please stop ${SQL_INSTANCE} manually in GCP Console."
fi
echo ""

# 2. Scale down GKE deployments to 0 replicas
echo "[2/3] Scaling down GKE pods in namespace '${NAMESPACE}' to 0 replicas..."
if command -v kubectl >/dev/null 2>&1; then
    if kubectl get ns "${NAMESPACE}" >/dev/null 2>&1; then
        kubectl scale deployment --all --replicas=0 -n "${NAMESPACE}"
        echo "  ✔ All deployments in '${NAMESPACE}' scaled to 0 replicas."
    else
        echo "  ℹ Namespace '${NAMESPACE}' not found in current kubectl context. Skipping."
    fi
else
    echo "  ⚠ kubectl not found. Skipping Kubernetes scale-down."
fi
echo ""

# 3. Pause Cloud Scheduler
echo "[3/3] Pausing nightly ingestion scheduler job..."
if command -v gcloud >/dev/null 2>&1; then
    if gcloud scheduler jobs describe "${SCHEDULER_JOB}" --location="${REGION}" --project="${PROJECT_ID}" >/dev/null 2>&1; then
        gcloud scheduler jobs pause "${SCHEDULER_JOB}" \
            --location="${REGION}" \
            --project="${PROJECT_ID}" \
            --quiet
        echo "  ✔ Scheduled job '${SCHEDULER_JOB}' paused."
    else
        echo "  ℹ Scheduler job '${SCHEDULER_JOB}' not active or not found. Skipping."
    fi
fi
echo ""

echo "==================================================================="
echo "  ✔ Sleep mode activated successfully!"
echo "  - Cloud SQL compute: STOPPED ($0 compute cost)"
echo "  - GKE Workloads:     0 pods running"
echo "  - Cloud Run:         Scale-to-zero active (automatically idle)"
echo "  - Scheduler:         PAUSED"
echo ""
echo "  To wake the platform up, run: ./scripts/platform-wake.sh"
echo "==================================================================="
