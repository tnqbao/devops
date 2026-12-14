# KEDA

Independent Helm-managed autoscaling for the existing K3s cluster. No ArgoCD Application, additional ArgoCD instance, or production ScaledObject is included.

- Pin Helm chart 2.21.1 (KEDA 2.21 supports Kubernetes 1.34–1.36).
- Run operator, metrics API server, and admission webhooks on the fixed master; one replica per component.
- Starting requests: 300m CPU and 300Mi RAM total. Memory limits total 896Mi; measure actual usage and tune. No changes to the existing resource metrics-server.
- KEDA manages replicas; Karpenter provisions nodes when workloads cannot be scheduled.

## Install

First confirm the target context, master capacity, any existing KEDA installation and external metrics provider. Stop if another external metrics adapter is already in use.

```bash
kubectl config current-context
kubectl get nodes
kubectl top nodes
helm list -A
kubectl get apiservice v1beta1.external.metrics.k8s.io --ignore-not-found

KUBE_CONTEXT="$(kubectl config current-context)" bash keda/install.sh
kubectl -n keda get pods -o wide
kubectl get apiservice v1beta1.external.metrics.k8s.io
```

All three KEDA components should be Ready on master, and the external metrics APIService must be Available. The install script does not apply any workload autoscaling rules.

## Isolated smoke test

The sample uses a cron activation window, avoiding credentials and production queues. Edit the two UTC cron expressions in a temporary copy of `test/smoke.yaml` so the start is a few minutes ahead and the end is five minutes later. Apply outside the window; this is an opt-in test, not a recurring production workload.

```bash
kubectl apply -f keda/test/smoke.yaml
kubectl -n keda-smoke get scaledobject,hpa,deploy,pods -w
```

Verify 0 replicas before the window, 1 Ready replica during it, and 0 after the window ends and the cooldown has elapsed. This tests KEDA alone on the fixed master. Clean up only the test namespace once complete:

```bash
kubectl delete namespace keda-smoke
```

For a separate KEDA → Karpenter test, use a fresh valid bootstrap enrollment and the existing isolated `worker-test` NodePool. Change the smoke Deployment's pod placement to select `workload-tier: karpenter-test` and tolerate `karpenter-test=true:NoSchedule` (remove the master selector and toleration). Allow a sufficiently long activation window for VM boot and registration. Verify scale 0 → 1 → 0 and subsequent VM deletion. Do not activate this test until the Karpenter bootstrap prerequisites in its README are met.

## Production integration

For RabbitMQ consumers, add a workload-specific ScaledObject using queue length and a TriggerAuthentication referencing a namespace-local Secret. Verify the actual queue, vhost, credentials, consumer acknowledgements, graceful shutdown, resource requests, and max replicas before applying. Never autoscale the broker or database to zero. Do not create ScaledObjects for existing HPA-managed deployments without resolving ownership. If ArgoCD owns a target Deployment, configure it to respect KEDA's replica changes. Keep credentials out of Git.

## Validation

Live validation on the Gauas K3s v1.34.6+k3s1 cluster (2026-12-14): Helm chart 2.21.1 rendered and installed successfully. Operator, metrics API server, and admission webhooks all Ready on master. External metrics APIService Available; existing resource metrics API remains Available. Isolated cron smoke test passed: deployment scaled from 0 to 1 Ready replica, external metric returned 1, then scaled back to 0 after moving the activation window outside the current time. Test namespace removed. No production ScaledObjects or ScaledJobs created. End-to-end Karpenter VM provisioning has not been tested with KEDA.

References: https://keda.sh/docs/2.21/deploy/ and https://keda.sh/docs/2.21/scalers/cron/.
