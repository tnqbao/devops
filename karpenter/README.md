# Karpenter for Proxmox

## Design

- Community Proxmox provider v0.17.1, Helm chart 0.7.2.
- One controller on the fixed control-plane node, with a dedicated toleration.
- TLS verification enabled using a locally supplied Proxmox CA.
- Dedicated Proxmox service user and privilege-separated API token; VM writes are restricted to the dynamic worker pool. The template has clone-only access; ISO upload/deletion is restricted to a dedicated storage. Existing VMs and backup storage must never receive write permissions.
- Unmanaged Debian 12 Cloud-init template. Worker bootstrap installs Tailscale and K3s agent and requests a provider ID derived from VM metadata.
- The isolated test pool admits only test workloads and is limited to one node, two vCPUs and four GiB RAM. No autoscaling pool is enabled by Helm by default.

## Controller

Supply the Proxmox API endpoint and token in the Kubernetes Secret `karpenter-provider-proxmox-config` (key `config.yaml`), and the CA in ConfigMap `karpenter-proxmox-ca` (key `ca.crt`). Create both out of band; do not commit them.

```bash
helm upgrade --install karpenter-provider-proxmox \
  oci://ghcr.io/sergelogvinov/charts/karpenter-provider-proxmox \
  --version 0.7.2 -n kube-system -f karpenter/values.yaml
kubectl -n kube-system rollout status deploy/karpenter-provider-proxmox
```

## Isolated scale-up test (opt-in, not applied automatically)

Prerequisites: a ready K3s control plane, working Proxmox API and template, sufficient spare physical capacity, and an authorized Tailscale auth key. Restrict the key using a worker tag and tailnet ACLs. For this single-worker test, use a short-lived ephemeral key. The worker must be allowed to reach the control-plane K3s endpoint and communicate over the existing Flannel network. Use a private terminal and never paste credentials into Git, logs, or chat.

```bash
K3S_SSH_TARGET='<user>@<control-plane>' \
K3S_SERVER_URL='https://<control-plane-tailnet-ip>:6443' \
bash karpenter/prepare-bootstrap.sh

kubectl apply --dry-run=server -f karpenter/test/worker-test.yaml
kubectl apply -f karpenter/test/worker-test.yaml
kubectl get proxmoxnodeclass,proxmoxunmanagedtemplate,nodepool
kubectl apply -f karpenter/test/smoke-pod.yaml
kubectl get nodeclaims,nodes -w
```

Verify the new node is Ready, its provider ID is `proxmox://<region>/<vmid>`, the test Pod is Running on it, and its VM belongs to the dedicated worker pool. Do not promote this configuration until the provider ID and end-to-end network behavior are verified. The existing K3s cloud controller may require further compatibility work; no control-plane reconfiguration is performed by this runbook.

To test scale-to-zero, delete the smoke Pod and observe empty-node consolidation. Confirm both the NodeClaim and the matching VM are gone, and that the fixed control plane remains Ready. Keep production workloads out of this pool. Retain backups and migrate local-path PVCs to persistent storage before enabling production workloads on ephemeral nodes.

The two-hour K3s join token is suitable only for a controlled test. A production system needs a secure token rotation mechanism and a sustainable worker enrollment strategy. Cloud-init ISO content may retain bootstrap credentials on Proxmox; restrict access and revoke/expire credentials after testing.

## Validation status

### Live end-to-end test — 2026-12-14

PASS on Proxmox VE 8.4 and K3s v1.34.6+k3s1:

- Controller Ready, TLS-authenticated Proxmox API access, isolated VM pool and dedicated cloud-init ISO storage.
- Pending smoke Pod generated one NodeClaim and automatically cloned and started a Debian 12 worker (1 vCPU, 2 GiB RAM).
- Cloud-init installed Tailscale and K3s; the worker registered with the correct Proxmox Provider ID. NodeClaim Launched, Registered, Initialized and Ready were all True.
- Smoke Pod became Running in approximately 3m20s from creation. Cluster DNS resolved the Kubernetes service and HTTPS to its ClusterIP returned HTTP 401 for an anonymous request, confirming network reachability.
- Cloud-init ISO was detached after registration.
- Deleting the smoke Pod triggered empty-node consolidation without manual VM deletion. The VM, local disk, Kubernetes Node and NodeClaim were all removed. The test NodePool returned to zero nodes, and the control plane remained Ready.

The observed VM disk was 33 GiB despite the 12 GiB NodeClass setting: the provider selects the greater of the NodeClass size and the instance type's default ephemeral storage capacity (30 GiB). Tune custom instance types before production if lower disk allocation is required.

The validated configuration is an isolated smoke-test pool, not an unrestricted production pool. The supplied Tailscale enrollment key and two-hour K3s bootstrap token require a renewal strategy before subsequent automatic provisioning. Do not assume they remain valid indefinitely. Existing local-path persistent volumes must be migrated before running stateful workloads on disposable workers.
