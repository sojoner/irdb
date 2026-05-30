#!/usr/bin/env bash
# Install kube-prometheus-stack + CloudNativePG Grafana dashboard 20417.
# Idempotent — re-runs are safe.
#
# After install:
#   kubectl port-forward -n monitoring svc/kps-grafana 3000:80
#   open http://localhost:3000      (admin / prom-operator)
#   → Dashboards → CloudNativePG (auto-imported)

set -euo pipefail

NS=monitoring
RELEASE=kps
DASHBOARD_ID=20417   # CloudNativePG dashboard on grafana.com
DASHBOARD_REV=1

# ─── 1. Helm repo ────────────────────────────────────────────────────────────
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update >/dev/null

# ─── 2. Install / upgrade kube-prometheus-stack ──────────────────────────────
# Keep it small for a kind cluster: low retention, no AlertManager UI, sidecar enabled.
helm upgrade --install "$RELEASE" prometheus-community/kube-prometheus-stack \
  --namespace "$NS" --create-namespace \
  --set prometheus.prometheusSpec.retention=2h \
  --set prometheus.prometheusSpec.resources.requests.memory=400Mi \
  --set prometheus.prometheusSpec.podMonitorSelectorNilUsesHelmValues=false \
  --set prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues=false \
  --set grafana.adminPassword=prom-operator \
  --set grafana.sidecar.dashboards.enabled=true \
  --set grafana.sidecar.dashboards.searchNamespace=ALL \
  --set grafana.sidecar.dashboards.label=grafana_dashboard \
  --set alertmanager.enabled=false \
  --wait --timeout 5m

# ─── 3. Download + ship CNPG dashboard 20417 as a sidecar-discovered CM ──────
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
curl -fsSL \
  "https://grafana.com/api/dashboards/${DASHBOARD_ID}/revisions/${DASHBOARD_REV}/download" \
  -o "$TMP/cnpg.json"

# The dashboard JSON references a datasource variable — leave it for Grafana to bind.
kubectl create configmap cnpg-dashboard \
  --namespace "$NS" \
  --from-file=cnpg.json="$TMP/cnpg.json" \
  --dry-run=client -o yaml |
  kubectl label -f - --local -o yaml \
    grafana_dashboard=1 |
  kubectl apply -f -

# ─── 4. Tell the user how to open Grafana ────────────────────────────────────
cat <<EOF

  ✓ kube-prometheus-stack installed in namespace '$NS'
  ✓ CloudNativePG dashboard (id $DASHBOARD_ID) loaded as ConfigMap 'cnpg-dashboard'

  Open Grafana:
    kubectl port-forward -n $NS svc/${RELEASE}-grafana 3000:80
    open http://localhost:3000        # admin / prom-operator

  Verify CNPG scrape target:
    kubectl get podmonitor -A

EOF
