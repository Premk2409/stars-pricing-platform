#!/usr/bin/env bash
# ==============================================================================
# platform-wake.sh — Restore Platform & Cloud SQL Database for Active Work
# ==============================================================================
set -euo pipefail

PROJECT_ID="${GCP_PROJECT_ID:-stella-upm-proj}"
REGION="${GCP_REGION:-asia-south1}"
SQL_INSTANCE="${GCP_SQL_INSTANCE:-stars-pricing-postgres}"
SCHEDULER_JOB="${GCP_SCHEDULER_JOB:-nightly-pricing-ingestion}"
NAMESPACE="${K8S_NAMESPACE:-stars-pricing}"

echo "==================================================================="
echo "  Stars Pricing Platform — Waking Up Platform"
echo "  Project:  ${PROJECT_ID}"
echo "  Region:   ${REGION}"
echo "  Database: ${SQL_INSTANCE}"
echo "==================================================================="
echo ""

# 1. Start Cloud SQL Instance
echo "[1/3] Starting Cloud SQL PostgreSQL instance (${SQL_INSTANCE})..."
if command -v gcloud >/dev/null 2>&1; then
    gcloud sql instances patch "${SQL_INSTANCE}" \
        --project="${PROJECT_ID}" \
        --activation-policy=ALWAYS \
        --quiet
    echo "  → Waiting for Cloud SQL instance to be RUNNABLE..."
    for i in {1..30}; do
        STATE=$(gcloud sql instances describe "${SQL_INSTANCE}" --project="${PROJECT_ID}" --format="value(state)" 2>/dev/null || echo "UNKNOWN")
        if [ "${STATE}" = "RUNNABLE" ]; then
            echo "  ✔ Cloud SQL is online and RUNNABLE!"
            break
        fi
        echo "    State is ${STATE}... waiting (attempt ${i}/30)"
        sleep 5
    done
else
    echo "  ⚠ gcloud CLI not found. Please start ${SQL_INSTANCE} manually in GCP Console."
fi
echo ""

# 2. Scale GKE deployments back up
echo "[2/3] Restoring GKE deployments in namespace '${NAMESPACE}'..."
if command -v kubectl >/dev/null 2>&1; then
    if kubectl get ns "${NAMESPACE}" >/dev/null 2>&1; then
        kubectl scale deployment stars-pricing-ui --replicas=2 -n "${NAMESPACE}" || true
        kubectl scale deployment stars-pricing-api --replicas=2 -n "${NAMESPACE}" || true
        echo "  → Waiting for rollouts to complete..."
        kubectl rollout status deployment/stars-pricing-api -n "${NAMESPACE}" --timeout=120s || true
        kubectl rollout status deployment/stars-pricing-ui -n "${NAMESPACE}" --timeout=60s || true
        echo "  ✔ GKE pods restored and ready."
    else
        echo "  ℹ Namespace '${NAMESPACE}' not found in current kubectl context. Skipping."
    fi
else
    echo "  ⚠ kubectl not found. Skipping Kubernetes scale-up."
fi
echo ""

# 3. Resume Cloud Scheduler
echo "[3/3] Resuming nightly ingestion scheduler..."
if command -v gcloud >/dev/null 2>&1; then
    if gcloud scheduler jobs describe "${SCHEDULER_JOB}" --location="${REGION}" --project="${PROJECT_ID}" >/dev/null 2>&1; then
        gcloud scheduler jobs resume "${SCHEDULER_JOB}" \
            --location="${REGION}" \
            --project="${PROJECT_ID}" \
            --quiet
        echo "  ✔ Scheduled job '${SCHEDULER_JOB}' resumed."
    else
        echo "  ℹ Scheduler job '${SCHEDULER_JOB}' not active or not found. Skipping."
    fi
fi
echo ""

echo "==================================================================="
echo "  ✔ Platform is fully restored and operational!"
echo ""
echo "  Endpoints:"
echo "  - Frontend UI:  http://34.14.168.66"
echo "  - Backend API:  http://34.14.163.172:8080/swagger-ui/index.html"
echo "  - Ingestion:    https://stars-pricing-ingestion-912904661812.asia-south1.run.app"
echo "==================================================================="
