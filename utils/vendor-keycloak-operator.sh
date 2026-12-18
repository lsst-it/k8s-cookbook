#!/bin/bash
#
# Vendor the Keycloak operator release pinned in VERSION into fleet/lib.
#
# Renovate bumps VERSION in a PR; run this script on that branch and commit the result. The
# "vendored keycloak operator" workflow fails while the committed files do not match VERSION.

set -euo pipefail

# renovate: datasource=github-tags depName=keycloak/keycloak-k8s-resources
VERSION=26.8.3

# shortcut: the operator lives in the ruka-only keycloak-test bundle for now; after the in-place
# switch set these to fleet/lib/keycloak-operator and keycloak
OPERATOR_DIR=fleet/lib/keycloak-test
OPERATOR_NS=keycloak-test

CRD_DIR=fleet/lib/keycloak-operator-crds
SRC="https://raw.githubusercontent.com/keycloak/keycloak-k8s-resources/${VERSION}/kubernetes"

cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# take the file list from upstream's kustomization, so a CRD added upstream is not missed
curl -fsSL "${SRC}/kustomization.yml" > "${tmp}/kustomization.yml"
files=()
while IFS= read -r f; do files+=("$f"); done < <(sed -n 's/^  - \(.*\.yml\)$/\1/p' "${tmp}/kustomization.yml")
[[ " ${files[*]} " == *" kubernetes.yml "* ]] || { echo "kubernetes.yml not in upstream kustomization" >&2; exit 1; }

# download everything before touching the repo, so a failed download changes nothing
for f in "${files[@]}"; do
  { echo '# yamllint disable-file'; curl -fsSL "${SRC}/$f"; } > "${tmp}/$f"
done

rm -f "${CRD_DIR}"/*.k8s.keycloak.org-v1.yml
for f in "${files[@]}"; do
  if [[ $f == kubernetes.yml ]]; then
    mv "${tmp}/$f" "${OPERATOR_DIR}/$f"
  else
    mv "${tmp}/$f" "${CRD_DIR}/$f"
  fi
done

# upstream binds its ClusterRole to a service account in namespace "keycloak"; point it at ours
sed -i.bak "s/^    namespace: keycloak\$/    namespace: ${OPERATOR_NS}/" "${OPERATOR_DIR}/kubernetes.yml"
rm -f "${OPERATOR_DIR}/kubernetes.yml.bak"
n=$(grep -c "^    namespace: ${OPERATOR_NS}\$" "${OPERATOR_DIR}/kubernetes.yml" || true)
[[ $n == 1 ]] || { echo "expected 1 ClusterRoleBinding namespace line, found ${n}; upstream layout changed" >&2; exit 1; }

echo "vendored Keycloak operator ${VERSION}: ${#files[@]} files"
