#!/usr/bin/env bash
# Opt-in Helm installation; does not create ScaledObjects or change workloads.
set -euo pipefail
dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
chart_version=2.21.1
namespace=keda
release=keda
: "${KUBE_CONTEXT:?Set KUBE_CONTEXT to the intended Kubernetes context}"
k=(kubectl --context "$KUBE_CONTEXT")
h=(helm --kube-context "$KUBE_CONTEXT")
command -v kubectl >/dev/null
command -v helm >/dev/null
"${k[@]}" wait --for=condition=Ready node/master --timeout=15s
# Avoid replacing an external metrics API served by another release.
api_service=$("${k[@]}" get apiservice v1beta1.external.metrics.k8s.io --ignore-not-found -o jsonpath='{.spec.service.namespace}/{.spec.service.name}')
if [[ -n "$api_service" && "$api_service" != "keda/keda-operator-metrics-apiserver" ]]; then
  echo "External metrics API already owned by $api_service; aborting." >&2
  exit 1
fi
"${h[@]}" repo add kedacore https://kedacore.github.io/charts
"${h[@]}" repo update kedacore
"${h[@]}" template "$release" kedacore/keda --version "$chart_version" --namespace "$namespace" -f "$dir/values.yaml" >/dev/null
"${h[@]}" upgrade --install "$release" kedacore/keda --version "$chart_version" \
  --namespace "$namespace" --create-namespace -f "$dir/values.yaml" --atomic --timeout 5m
"${k[@]}" wait --for=condition=Available apiservice/v1beta1.external.metrics.k8s.io --timeout=120s
"${k[@]}" -n "$namespace" get pods -o wide
"${k[@]}" get --raw /apis/external.metrics.k8s.io/v1beta1
