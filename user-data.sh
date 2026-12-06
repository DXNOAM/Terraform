#!/bin/bash
set -euo pipefail

K3S_VERSION='v1.36.7+k3s1'
HELM_VERSION='v4.3.2'
ARGO_CD_CHART_VERSION='10.20.4'

case "$(uname -m)" in
  x86_64)
    helm_arch=amd64
    helm_sha256=d1c0278d46beab79582d7e50f5b3dc206944ba8e577cde618513fd07daa53983
    ;;
  aarch64)
    helm_arch=arm64
    helm_sha256=df31cb61680ef728f82c770e5280dd565617bee6b039d37e85c677288be4bbb0
    ;;
  *)
    echo 'K3s setup requires an x86_64 or aarch64 Ubuntu host.' >&2
    exit 1
    ;;
esac

# Wait for cloud-init to finish, allowing recoverable initialization warnings.
cloud-init status --wait || { code=$?; [ "$code" -eq 2 ] || exit "$code"; }

work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT

# Give the bundled Traefik controller an internal service for SSH forwarding.
(
  umask 077
  mkdir -p /var/lib/rancher/k3s/server/manifests
  cat > /var/lib/rancher/k3s/server/manifests/gitops-traefik-config.yaml <<'TRAEFIK_CONFIG'
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: traefik
  namespace: kube-system
spec:
  valuesContent: |-
    service:
      spec:
        type: ClusterIP
TRAEFIK_CONFIG
)

# Install K3s with its bundled containerd runtime and wait for the node.
echo "Installing K3s ${K3S_VERSION}"

curl \
  --fail \
  --silent \
  --show-error \
  --location \
  --retry 3 \
  --connect-timeout 10 \
  --output "$work_dir/install-k3s.sh" \
  https://get.k3s.io

INSTALL_K3S_VERSION="$K3S_VERSION" sh "$work_dir/install-k3s.sh" server \
  --node-name builder \
  --disable=servicelb

systemctl is-active --quiet k3s
k3s kubectl wait \
  --for=create \
  --for=condition=Ready \
  node/builder \
  --timeout=5m
k3s kubectl -n kube-system wait \
  --for=create \
  --for=condition=Available \
  deployment/traefik \
  --timeout=5m

# Verify the Helm archive against the checksum published with its release.
echo "Installing Helm ${HELM_VERSION}"
helm_archive="$work_dir/helm.tar.gz"

curl \
  --fail \
  --silent \
  --show-error \
  --location \
  --retry 3 \
  --connect-timeout 10 \
  --output "$helm_archive" \
  "https://get.helm.sh/helm-${HELM_VERSION}-linux-${helm_arch}.tar.gz"

printf '%s  %s\n' "$helm_sha256" "$helm_archive" |
  sha256sum --check
tar -xzf "$helm_archive" \
  -C "$work_dir" \
  "linux-${helm_arch}/helm"
install -m 0755 \
  "$work_dir/linux-${helm_arch}/helm" \
  /usr/local/bin/helm
helm version --short

# Traefik handles HTTPS and forwards HTTP to the internal Argo CD service.
echo "Installing Argo CD chart ${ARGO_CD_CHART_VERSION}"
helm upgrade --install argocd oci://ghcr.io/argoproj/argo-helm/argo-cd \
  --kubeconfig /etc/rancher/k3s/k3s.yaml \
  --version "$ARGO_CD_CHART_VERSION" \
  --namespace argocd --create-namespace \
  --values - --wait=watcher --timeout 10m <<'ARGO_CD_VALUES'
fullnameOverride: argocd
configs:
  cm:
    url: https://localhost:8443
  params:
    server.insecure: true
server:
  service:
    type: ClusterIP
  ingress:
    enabled: true
    ingressClassName: traefik
    hostname: localhost
    annotations:
      traefik.ingress.kubernetes.io/router.entrypoints: websecure
      traefik.ingress.kubernetes.io/router.tls: "true"
ARGO_CD_VALUES
k3s kubectl -n argocd rollout status deployment/argocd-server --timeout=2m
k3s kubectl -n argocd get pods,ingress
