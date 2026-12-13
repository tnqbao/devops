#!/usr/bin/env bash
# Prepare a short-lived, single-worker bootstrap test. Does not activate a NodePool.
set -euo pipefail
umask 077
: "${K3S_SERVER_URL:?Set K3S_SERVER_URL to the HTTPS K3s endpoint}"
: "${K3S_SSH_TARGET:?Set K3S_SSH_TARGET to the control-plane SSH target}"
case "$K3S_SERVER_URL" in https://*) ;; *) echo "Use an HTTPS endpoint" >&2; exit 1 ;; esac
dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
kubectl get node master >/dev/null
kubectl -n kube-system get deployment karpenter-provider-proxmox >/dev/null
for name in karpenter-worker-bootstrap-values; do
  if kubectl -n kube-system get secret "$name" >/dev/null 2>&1; then
    echo "$name already exists; review and rotate it explicitly." >&2
    exit 1
  fi
done
if ! kubectl -n kube-system get secret karpenter-worker-bootstrap-templates >/dev/null 2>&1; then
  kubectl -n kube-system create secret generic karpenter-worker-bootstrap-templates \
    --from-file=user-data="$dir/cloud-init/user-data.yaml"
fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"; unset tskey token' EXIT
read -r -s -p 'Tailscale auth key (not echoed): ' tskey
printf '\n'
case "$tskey" in tskey-auth-*) ;; *) echo "Expected a Tailscale auth key" >&2; exit 1 ;; esac
token=$(ssh -o BatchMode=yes "$K3S_SSH_TARGET" 'sudo -n k3s token create --ttl 2h --description karpenter-worker-smoke-test')
test -n "$token"
printf '%s' "$tskey" | base64 -w0 > "$tmp/TailscaleAuthKeyB64"
printf '%s' "$K3S_SERVER_URL" | base64 -w0 > "$tmp/K3sServerURLB64"
printf '%s' "$token" | base64 -w0 > "$tmp/K3sTokenB64"
kubectl -n kube-system create secret generic karpenter-worker-bootstrap-values \
  --from-file=TailscaleAuthKeyB64="$tmp/TailscaleAuthKeyB64" \
  --from-file=K3sServerURLB64="$tmp/K3sServerURLB64" \
  --from-file=K3sTokenB64="$tmp/K3sTokenB64"
echo 'Bootstrap secrets prepared; no NodePool activated.'
