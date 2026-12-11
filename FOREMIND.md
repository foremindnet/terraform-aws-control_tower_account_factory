# Foremind patch

This fork adds one Foremind patch to an upstream AFT release. Foremind publishes each patched commit as an immutable GitHub release. The release name is `foremind-<upstream version>-<n>`, for example `foremind-1.21.1-1`. The branch `foremind/<upstream version>` holds the patched commits for that upstream version.

## What the patch changes

The patch makes the AFT pipelines verify each Terraform download before they use it.

- `sources/scripts/install-terraform.sh` installs one Terraform release for `linux_amd64`. Before the script extracts the zip, it does these checks:
  - The signature on `terraform_<version>_SHA256SUMS` is valid and unexpired. The signature is from the HashiCorp key in `sources/scripts/hashicorp-pgp-key.asc`, primary fingerprint `C874 011F 0AB4 0511 0D02 1055 3436 5D94 72D7 468F`.
  - The zip agrees with its line in the signed file.
  - The zip agrees with the SHA-256 for that version in `sources/scripts/terraform-sha256-pins.txt`.
- If a check fails, or the version has no pin, the script stops with a non-zero exit code. It does not extract the zip.
- The script also stops if `gpg`, `curl`, `unzip` or `sha256sum` is not installed.
- These five buildspecs install Terraform only through the script:
  - `modules/aft-code-repositories/buildspecs/ct-aft-account-request.yml`
  - `modules/aft-code-repositories/buildspecs/ct-aft-account-provisioning-customizations.yml`
  - `modules/aft-customizations/buildspecs/aft-create-pipeline.yml`
  - `modules/aft-customizations/buildspecs/aft-global-customizations-terraform.yml`
  - `modules/aft-customizations/buildspecs/aft-account-customizations-terraform.yml`
- In `modules/aft-ssm-parameters/ssm.tf`, a precondition on `aws_ssm_parameter.tf_version` stops the plan if `terraform_version` is not in the form `x.y.z`. The precondition also stops the plan if the pin file does not have exactly one `<version> <sha256>` line for that version. The precondition reads the pin file with the same pattern as the script.
- The precondition applies to every `terraform_distribution`, because `aft-create-pipeline` installs Terraform under every distribution.
- The default `terraform_version` of the module, `1.6.1`, has no pin. A caller that uses the default fails the plan. The patch also refuses a version with a `v` prefix or a pre-release suffix, though the upstream validation of `terraform_version` accepts both.

The patch does not verify the `pip` installs of the buildspecs. These installs pin packages by version at most, never by hash. `pip install -U pip` has no pin.

The buildspecs come from the module source at plan time. The script comes from the clone of `aft_framework_repo_git_ref` at run time. Thus the caller must move the module source and the framework ref to the same release in one change.

## Add a pin for a new Terraform version

Add the pin before the caller changes `terraform_version`. Without the pin, the plan of the caller fails.

1. Download the zip, `SHA256SUMS` and `SHA256SUMS.sig` for the new version from `https://releases.hashicorp.com/terraform/<version>/`.
2. Import the bundled key into an empty keyring:

   ```bash
   export GNUPGHOME="$(mktemp -d)"
   gpg --import sources/scripts/hashicorp-pgp-key.asc
   ```

3. Verify the signature:

   ```bash
   gpg --verify terraform_<version>_SHA256SUMS.sig terraform_<version>_SHA256SUMS
   ```

4. Make sure that the output shows `Good signature` and the primary fingerprint above.
5. Make sure that the SHA-256 of the zip agrees with its line in `SHA256SUMS`.
6. Add the line `<version> <sha256>` to `sources/scripts/terraform-sha256-pins.txt`.
7. Merge the change and publish the next release, for example `foremind-1.21.1-2`.
8. In the caller, change the module source, the framework ref and `terraform_version` in one change.

## Apply the patch again at an AFT upgrade

1. Sync the `main` branch of the fork with upstream.
2. Make the branch `foremind/<new version>` at the commit of the upstream tag.
3. List the patch commits with `git log <old upstream tag>..foremind/<old version>`.
4. Cherry-pick the patch commits onto the new branch.
5. Search the new release for `releases.hashicorp.com`. If a new buildspec downloads Terraform, change it to call the script.
6. Publish the immutable release `foremind-<new version>-1` at the new commit.
7. Make sure that the tag reads back with `immutable: true` and the same commit.
8. In the caller, change the module source `?ref=` to the commit and `aft_framework_repo_git_ref` to the release name. Do both in one change.

## Refresh the HashiCorp key

The primary key and its signing subkey `C820C6D5CD27AB87` expire on 1 March 2030. After that date, the signature check fails, and every AFT build stops.

Before that date, do these steps:

1. Download the key from `https://www.hashicorp.com/.well-known/pgp-key.txt`.
2. Make sure that the primary fingerprint is `C874 011F 0AB4 0511 0D02 1055 3436 5D94 72D7 468F`.
3. Read the new expiry date with `gpg --show-keys`.
4. Replace `sources/scripts/hashicorp-pgp-key.asc` with the new key.
5. Change the signing subkey ID and the expiry date in this section.
6. Publish the next release.

If HashiCorp changes the primary fingerprint, change `expected_fingerprint` in the script. Get the new fingerprint from `https://www.hashicorp.com/en/trust/security`.

## Branch names

Do not make a branch with the name `foremind-*`. `git clone -b` uses a branch before a tag with the same name. A ruleset in the fork blocks these branch names.
