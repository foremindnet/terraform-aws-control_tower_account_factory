#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
#
# Foremind patch, see FOREMIND.md. Installs one Terraform release for linux_amd64 only after these
# checks pass: a valid HashiCorp signature on SHA256SUMS from the key bundled beside this script,
# and a zip that matches both its signed line and the SHA-256 pinned in terraform-sha256-pins.txt.
# Any failure exits non-zero before the zip is extracted.
#
# Usage: install-terraform.sh <version> <destination directory>
set -euo pipefail

version="${1:-}"
destination="${2:-}"

# The primary key of HashiCorp Security, as published at https://www.hashicorp.com/en/trust/security.
expected_fingerprint="C874011F0AB405110D02105534365D9472D7468F"

fail() {
  echo "install-terraform: $*" >&2
  exit 1
}

if [[ ! "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  fail "expected a release such as 1.16.4, got '${version}'"
fi
if [[ -z "${destination}" ]]; then
  fail "no destination directory given"
fi
for tool in gpg curl unzip sha256sum; do
  command -v "${tool}" >/dev/null 2>&1 || fail "${tool} is not installed, so the download cannot be verified"
done

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
key_file="${script_dir}/hashicorp-pgp-key.asc"
pins_file="${script_dir}/terraform-sha256-pins.txt"

zip_name="terraform_${version}_linux_amd64.zip"
sums_name="terraform_${version}_SHA256SUMS"
release_url="https://releases.hashicorp.com/terraform/${version}"

pin_lines="$(grep -E "^${version//./\\.} [0-9a-f]{64}$" "${pins_file}" || true)"
if [[ -z "${pin_lines}" ]]; then
  fail "no SHA-256 is pinned for Terraform ${version} in ${pins_file}"
fi
if [[ "$(wc -l <<<"${pin_lines}")" -ne 1 ]]; then
  fail "more than one SHA-256 is pinned for Terraform ${version} in ${pins_file}"
fi
pinned_sha256="${pin_lines##* }"

work_dir="$(mktemp -d)"
GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
trap 'rm -rf "${work_dir}" "${GNUPGHOME}"' EXIT

# A keyring that holds only the bundled key, so no other key can satisfy the signature check.
gpg --batch --quiet --import "${key_file}"

for file_name in "${zip_name}" "${sums_name}" "${sums_name}.sig"; do
  curl --silent --show-error --fail --location --proto '=https' --tlsv1.2 \
    -o "${work_dir}/${file_name}" "${release_url}/${file_name}"
done

# GOODSIG is absent for a bad, expired or revoked key or signature; VALIDSIG ends with the primary
# key fingerprint, whichever subkey made the signature.
status="$(gpg --batch --status-fd 1 --verify "${work_dir}/${sums_name}.sig" "${work_dir}/${sums_name}" 2>/dev/null || true)"
signer="$(awk '$2 == "VALIDSIG" { print $NF }' <<<"${status}")"
if ! grep -q '^\[GNUPG:\] GOODSIG ' <<<"${status}" || [[ "${signer}" != "${expected_fingerprint}" ]]; then
  fail "${sums_name} carries no valid, unexpired signature from ${expected_fingerprint}"
fi

signed_lines="$(grep -E "^[0-9a-f]{64}  ${zip_name//./\\.}$" "${work_dir}/${sums_name}" || true)"
if [[ -z "${signed_lines}" || "$(wc -l <<<"${signed_lines}")" -ne 1 ]]; then
  fail "${sums_name} does not list ${zip_name} exactly once"
fi
if [[ "${signed_lines%% *}" != "${pinned_sha256}" ]]; then
  fail "the signed SHA-256 of ${zip_name} is ${signed_lines%% *}, not the pinned ${pinned_sha256}"
fi
actual_sha256="$(sha256sum "${work_dir}/${zip_name}" | awk '{ print $1 }')"
if [[ "${actual_sha256}" != "${pinned_sha256}" ]]; then
  fail "${zip_name} has SHA-256 ${actual_sha256}, not the signed and pinned ${pinned_sha256}"
fi

unzip -q -o "${work_dir}/${zip_name}" terraform -d "${work_dir}/bin"
mkdir -p "${destination}"
install -m 0755 "${work_dir}/bin/terraform" "${destination}/terraform"
echo "install-terraform: Terraform ${version} verified (signature ${expected_fingerprint}, SHA-256 ${pinned_sha256} signed and pinned) and installed to ${destination}"
