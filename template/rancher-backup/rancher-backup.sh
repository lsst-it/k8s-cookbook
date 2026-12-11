#!/bin/bash
#
# Install rancher-backup (CRDs and operator) on a new local cluster, before restoring a backup.
#
# Run it from rke2/rancher.<site>/rancher-backup/ with the site's branch checked out. It installs
# the chart version Fleet deploys from that branch (fleet/lib/rancher-backup*/fleet.yaml), so the
# operator matches the Rancher version the site's backups were taken on.

set -euo pipefail

fail() {
  echo "Refusing: $*" >&2
  exit 1
}

[[ -f externalsecret-rancher-bkp.yaml && -f values.yaml ]] ||
  fail "run this from rke2/rancher.<site>/rancher-backup/ (needs externalsecret-rancher-bkp.yaml and values.yaml)."

# The repository this script lives in, also when it is called through a site's symlink.
root=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)

chart_version() {
  sed -n 's/^  version:[[:space:]]*//p' "$root/fleet/lib/$1/fleet.yaml"
}

version=$(chart_version rancher-backup)
crd_version=$(chart_version rancher-backup-crd)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+\+up[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
  fail "no chart version like 109.0.11+up10.0.12 in fleet/lib/rancher-backup/fleet.yaml (found '$version')."
[[ $crd_version == "$version" ]] ||
  fail "fleet/lib/rancher-backup ($version) and fleet/lib/rancher-backup-crd ($crd_version) differ."

echo "rancher-backup $version, from branch $(git -C "$root" rev-parse --abbrev-ref HEAD)"
set -x

kubectl create namespace cattle-resources-system || true

kubectl apply -f externalsecret-rancher-bkp.yaml

helm upgrade --install rancher-backup-crd oci://registry.suse.com/rancher/catalog/rancher-backup-crd \
  --namespace cattle-resources-system \
  --create-namespace \
  --version "$version" \
  --wait --timeout 60s \
  --atomic

helm upgrade --install rancher-backup oci://registry.suse.com/rancher/catalog/rancher-backup \
  --namespace cattle-resources-system \
  --create-namespace \
  --version "$version" \
  --wait --timeout 60s \
  --atomic \
  -f values.yaml
