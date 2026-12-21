---
name: new-opnsense-release
description: Move this repo to a new OPNsense release (major series like 27.1, or a new default) and, when needed, a new FreeBSD marketplace image. Checks the release's FreeBSD base, image availability and Python version, updates the template, wizard and docs consistently, and ends with a real test deployment. Use when asked to update, bump or upgrade OPNsense or FreeBSD, or "use the latest version".
---

# Update to a new OPNsense release

Every constraint below was learned from a failed deployment; skipping a check usually costs a
20-minute failed test. Read "FreeBSD image and OPNsense version constraints" in `CLAUDE.md`
first.

## 1. Research the release

1. Latest series and point release: <https://docs.opnsense.org/releases.html> and the
   release notes on <https://forum.opnsense.org/> (Announcements). Note the codename, the
   date, and **the FreeBSD version it is built on** (stated in the release notes).
2. `OpnVersion` takes the **series** (`26.7`, `27.1`), not a point release: opnsense-bootstrap
   installs the latest point release of that series.
3. Also check the latest WALinuxAgent release (<https://github.com/Azure/WALinuxAgent/releases>)
   for `WALinuxVersion`; only change it on purpose, as it is built from source on the VM.

### Pinned downloads

`scripts/configureopnsense.sh` pins the files it downloads from other projects and checks
their SHA-256 (a mismatch fails the deployment):

- `BOOTSTRAP_COMMIT` / `BOOTSTRAP_SHA256`: `src/bootstrap/opnsense-bootstrap.sh.in` from
  `opnsense/update`. Move the pin when a new series needs a newer bootstrap, or the test
  deployment fails at the bootstrap. Latest commit touching the file:
  `gh api "repos/opnsense/update/commits?path=src/bootstrap/opnsense-bootstrap.sh.in&per_page=1" --jq '.[0].sha'`
- `walinux_sha256()`: one line per WALinuxAgent tag. Add the new version's hash when changing
  `WALinuxVersion` (an unknown version installs with a warning, unverified).

Hash: `curl -fsSL <url> | sha256sum` (bootstrap URL with the commit,
`https://github.com/Azure/WALinuxAgent/archive/refs/tags/v<version>.tar.gz`). Check that the
script's `sed` patches (`set -e`, `reboot`) still match the new bootstrap, then run a test
deployment.

## 2. Pick the FreeBSD image

opnsense-bootstrap only installs a series on the **same FreeBSD major version** it is built on.

- Same major as today (e.g. 27.1 still on FreeBSD 15): keep the image unless a newer minor
  release exists, then prefer the newest minor (old images time out on first-boot
  `freebsd-update`).
- New major (e.g. FreeBSD 16): a new image is required.

Find images (publishers have changed over time: `freebsd` for 15.x, `thefreebsdfoundation`
for 14.x):

```bash
az vm image list-offers -l eastus -p freebsd -o table
az vm image list-offers -l eastus -p thefreebsdfoundation -o table
az vm image list -l eastus -p <publisher> -f <offer> --all -o table   # SKUs and versions
```

Use the `*-release-amd64-gen2-zfs` SKU (the template uses Gen2 + ZFS).

**Python gate.** FreeBSD only supports the Custom Script extension 1.x
(`Microsoft.OSTCExtensions/CustomScriptForLinux`), which imports `imp` and fails on Python
3.12+. Check which Python the image ships (FreeBSD release notes, or the ports default
`lang/python` version for that release). If it is 3.12 or newer the image cannot be used:
stop and tell the user. Don't try to work around it in the template; the extension fails
before running any command. As a last resort a test deployment confirms it in ~15 minutes
(extension error `No module named 'imp'`).

The probe of FreeBSD 15.1 (Dec 2026) found: waagent 2.12 (self-updates to 2.16) on Python 3.11,
`Provisioning.ExecuteCustomData=n`, no cloud-init (`nuageinit` disabled), so custom data is
delivered but never run. There is no in-guest fallback without the extension. If an image
version breaks it, the weekly test opens a `weekly-test-failure` issue; the README section
"Custom Script extension broken" has the manual SSH workaround (tested) and the pinning option.

**Image terms.** A new offer has its own marketplace terms. Accepting them is a legal
agreement: ask the user before accepting in any subscription (the template does it at deploy
time when `AcceptFreeBSDTerms` is true).

## 3. Update the repo (on `dev`)

Make all changes together so the template, wizard and docs never disagree:

| File | What to change |
|---|---|
| `bicep/main.bicep` | `freebsdImage` (publisher/offer/sku); `OpnVersion` default and its description; the constraints comment above `freebsdImage` if a constraint changed |
| `bicep/uiFormDefinition.json` | `OpnVersion` `defaultValue` and tooltip ("Latest: …"); the `AcceptFreeBSDTerms` checkbox label and the infobox text (image name, `az vm image terms accept --urn …`) |
| `README.md` | Intro (FreeBSD and default OPNsense version), Prerequisites (image and both terms commands, CLI and PowerShell), Parameters table (`OpnVersion`), Known limitations (minimum version, Python), the **Changelog** section's "Latest" line |
| `CHANGELOG.md` | The change under `## [Unreleased]` (`### Changed`: new default OPNsense version / FreeBSD image) |
| `CLAUDE.md` | First paragraph (image URN), terms command, version constraints section |
| `metadata.json` | `dateUpdated` |

Never edit `ARM/` by hand: CI compiles it on push to `dev`. Find leftovers of the old version
afterwards:

```bash
grep -rn "<old series>\|<old offer>\|<old FreeBSD x.y>" bicep README.md CLAUDE.md scripts .github
```

`CHANGELOG.md` is supposed to keep old versions; everything else should not.

If the OPNsense configuration format changed (new interface/HA/dashboard settings), the
three templates `scripts/config.xml`, `config-active-active-primary.xml` and
`config-active-active-secondary.xml` must change consistently; check the release notes for
config migrations.

## 4. Build and test

1. `az bicep build --file bicep/main.bicep --stdout > /dev/null` must succeed.
2. Commit and push to `dev` (scripts must be on GitHub for the VM to fetch them).
3. Run the `test-deployment` skill: TwoNics and Active-Active with the new default. Confirm
   the reported versions match the new series and FreeBSD image, the custom password works,
   and HA sync is up.
4. Report what changed, the test results, and anything left for the user (terms in other
   subscriptions, merging `dev` into `master`: the Deploy to Azure button and the weekly test
   use `master`).
