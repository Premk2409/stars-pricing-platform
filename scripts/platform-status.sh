#!/usr/bin/env bash
# ==============================================================================
# platform-status.sh — Quick Inspection of Platform Status & Cloud Costs
# ==============================================================================
set -euo pipefail

PROJECT_ID="${GCP_PROJECT_ID:-stella-upm-proj}"
REGION="${GCP_REGION:-asia-south1}"
SQL_INSTANCE="${GCP_SQL_INSTANCE:-stars-pricing-postgres}"
NAMESPACE="${K8S_NAMESPACE:-stars-pricing}"

echo "==================================================================="
echo "  Stars Pricing Platform — Status Report"
echo "  Project:  ${PROJECT_ID}"
echo "  Region:   ${REGION}"
echo "==================================================================="
echo ""

# 1. Cloud SQL Status
echo "[1] Cloud SQL PostgreSQL (${SQL_INSTANCE}):"
if command -v gcloud >/dev/null 2>&1; then
    POLICY=$(gcloud sql instances describe "${SQL_INSTANCE}" --project="${PROJECT_ID}" --format="value(settings.activationPolicy)" 2>/dev/null || echo "UNKNOWN")
    STATE=$(gcloud sql instances describe "${SQL_INSTANCE}" --project="${PROJECT_ID}" --format="value(state)" 2>/dev/null || echo "UNKNOWN")
    IP=$(gcloud sql instances describe "${SQL_INSTANCE}" --project="${PROJECT_ID}" --format="value(ipAddresses[0].ipAddress)" 2>/dev/null || echo "UNKNOWN")
    echo "    Activation Policy: ${POLICY}"
    echo "    State:             ${STATE}"
    echo "    IP:                ${IP}"
    if [ "${POLICY}" = "NEVER" ]; then
        echo "    Cost Status:       💤 SLEEPING ($0 compute charge)"
    else
        echo "    Cost Status:       ⚡ ACTIVE (Compute charges active)"
    fi
else
    echo "    gcloud not available"
fi
echo ""

# 2. Kubernetes Pods
echo "[2] GKE Pods (Namespace: ${NAMESPACE}):"
if command -v kubectl >/dev/null 2>&1; then
    if kubectl get ns "${NAMESPACE}" >/dev/null 2>&1; then
        kubectl get pods -n "${NAMESPACE}" -o wide 2>/dev/null || echo "    No pods found."
    else
        echo "    Namespace '${NAMESPACE}' not found in current kubectl context."
    fi
else
    echo "    kubectl not available"
fi
echo ""

# 3. Live Endpoints Check
echo "[3] Live Public Endpoints:"
curl -s -o /dev/null -w "    Frontend UI (34.14.168.66):               HTTP %{http_code}\n" --connect-timeout 3 http://34.14.168.66 || echo "    Frontend UI: Unreachable"
curl -s -o /dev/null -w "    Backend API Actuator (34.14.163.172:8080): HTTP %{http_code}\n" --connect-timeout 3 http://34.14.163.172:8080/actuator/health || echo "    Backend API: Unreachable"
curl -s -o /dev/null -w "    Cloud Run Ingestion Actuator:             HTTP %{http_code}\n" --connect-timeout 3 https://stars-pricing-ingestion-912904661812.asia-south1.run.app/actuator/health || echo "    Cloud Run Ingestion: Unreachable"
echo ""
echo "==================================================================="
