# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

Azure IaC (Bicep) that deploys an OPNsense firewall by creating a FreeBSD 15.1 marketplace VM (`freebsd:freebsd-15_1:15_1-release-amd64-gen2-zfs`) and converting it in place with `opnsense-bootstrap` via a Custom Script Extension. End users deploy through the README's "Deploy to Azure" button, which loads `ARM/main.json` plus the portal wizard `bicep/uiFormDefinition.json` from the `master` branch on GitHub.

Three scenarios, selected by `scenarioOption`:
- **TwoNics** – one OPNsense VM, untrusted NIC (with public IP) + trusted NIC.
- **Active-Active** – Primary + Secondary VMs behind a Standard external LB (floating-IP rule, outbound SNAT rule, inbound NAT 50443→443 Primary / 50444→443 Secondary for WebGUI) and an internal HA-ports LB in the trusted subnet. OPNsense CARP/pfsync/XMLRPC sync is preconfigured between the two.
- **GatewayLoadBalancer** – the same Primary/Secondary pair and external LB (NAT 50443/50444 + outbound SNAT, no LB rule), but the trusted NICs are in a **Gateway SKU** LB (`<vm>-Gateway-LB`) instead of the ILB: static frontend at `cidrHost(trusted,3)` (.4), NVAs at `cidrHost(trusted,4/5)` (.5 Primary / .6 Secondary, static NIC IPs, computed in `modules/vnet/glb-addresses.bicep` so a new VNet exists first). Tunnel interfaces Internal VNI 800/UDP 10800 and External VNI 801/UDP 10801. On the NVA: `vxlan0`=glbint (800), `vxlan1`=glbext (801), bridged in `bridge0`; pf filters on the bridge members, default deny. NICs MTU 4000, vxlan/bridge 1500 (boot hook `25-glb-vxlan`). Consumers chain their LB frontend to output `gatewayLoadBalancerFrontendId`. `DeployGLBTestApp` (default `true`) deploys `modules/glb/testapp.bicep`: its own VNet `GLBTestAppVnetAddress` (default 10.100.0.0/16; subnet = first /24, or the whole VNet when ≤ /24, normalized with `parseCidr`), Ubuntu 24.04 `Standard_B1s` serving TCP 80 with `python3 -m http.server` from cloud-init (no packages at deployment), a Standard public LB chained to the GLB with an outbound rule on the same frontend (VM internet access goes through the GLB, in on glbint; the `http` rule keeps `disableOutboundSnat`), output `glbTestAppUrl`; its `azureuser` password is `OpnSensePassword` when that passes the Azure Linux rules (3 of 4 character classes, checked in Bicep with `filter`), else the random `TempPassword` (output `glbTestAppLogin` says which); and the script keeps the XMLs' `GLB-TESTAPP-RULES-BEGIN/END` block (pass TCP 80 in on opt2/glbext, any in on opt1/glbint), which it deletes otherwise. `DeployWindows` is ignored. Ported from dmauser/azure-gateway-lb.

Both support new or existing VNet (`existingvirtualNetwork` = `new`|`existing`) and an optional Windows 11 management VM in its own subnet. Its route table `<vm>-WinVM-RouteTable` (`0.0.0.0/0` to the trusted NIC (TwoNics) or ILB frontend IP (Active-Active)) is always created but attached only with `WindowsVMRouteThroughFirewall=true`; by default (`false`) the VM is an out-of-band jump box with its own internet access. With the option on: new VNet, the route table is part of the Windows subnet definition; existing VNet, `modules/vnet/subnet-routetable.bicep` PUTs the subnet back with its current properties plus the route table (a subnet that already has one keeps it); with `ManagementSourceIP` set, a `management` route (next hop Internet) keeps RDP to the VM's public IP working from it.

## Commands

There is no local build/test suite; validation is Bicep compilation and real Azure deployments.

```powershell
# Compile/lint Bicep (CI does this into ARM/)
az bicep build --file bicep/main.bicep --outdir ARM

# Validate / deploy (see scripts/deployment_reference_v2.azcli for all scenario variants)
az deployment group validate -g <rg> -f bicep/main.bicep -p bicep/main.parameters.json -p scenarioOption=Active-Active -p existingvirtualNetwork=new
az deployment group create   -g <rg> -f bicep/main.bicep -p bicep/main.parameters.json -p scenarioOption=TwoNics -p OpnScriptURI=https://raw.githubusercontent.com/dmauser/opnazure/<branch>/scripts/
```

The template accepts the FreeBSD marketplace terms itself when `AcceptFreeBSDTerms` is true (default): `modules/marketplace/terms-read.bicep` reads the agreement at subscription scope and `terms-accept.bicep` PUTs it back (including its `signature`) with `accepted: true`, the same way `az vm image terms accept` does. The image is defined once in `main.bicep` (`freebsdImage`) and passed to the VM module. Manual equivalent:
`az vm image terms accept --urn freebsd:freebsd-15_1:15_1-release-amd64-gen2-zfs:15.1.0`

CI (`.github/workflows/`):
- `bicepBuild.yml` – on push to `dev` touching `bicep/*`, compiles `bicep/*.bicep` into `ARM/`, copies parameters + `uiFormDefinition.json` into `ARM/`, and auto-commits ("Adding auto compiled bicep json"). Its push fails when dev moved during the run (two merges close together); then run it by hand (`gh workflow run bicepBuild.yml --ref dev`): a rerun replays the old commit and fails the same way. **Never hand-edit `ARM/main.json`**; edit Bicep and let CI regenerate.
- `weeklyDeploymentTest.yml` – **runs on `master` only**: the schedule fires only from the default branch, and every job has `if: github.ref == 'refs/heads/master'`, so a manual run on another branch skips them. The file is kept on `dev` too, so a `dev` → `master` merge never deletes it. Every Tuesday 23:00 UTC: every Tuesday 23:00 UTC, matrix TwoNics/Active-Active/GatewayLoadBalancer × new/existing VNet (max 4 jobs in parallel for the vCPU quota), each a `deployment-test.yml` run of `ARM/main.json` with the template's default `OpnScriptURI` (master; RG tag `purpose=opnazure-weekly-test`). On failure opens or comments on a `weekly-test-failure` issue, titled as an extension break when the output has `No module named 'imp'`.
- `deploymentChecker.yml` – manual (`workflow_dispatch`, inputs `scenario` all|TwoNics|Active-Active|GatewayLoadBalancer, `vnet` both|new|existing and `run-command` true|false), runs on any branch that can sign in (master, dev, pull requests): deploys `bicep/main.bicep` with `OpnScriptURI` pointed at that branch.
- `deployment-test.yml` – reusable (`workflow_call`) single test used by the checker and the weekly test: RG `<prefix>-<run id>-<scenario>-<vnet>`, random password, existing VNet when asked, deploy, image version in the summary, extension output + `failure-<scenario>-<vnet>` artifact on failure, `.github/scripts/check_webgui.py --reject-default` (two logins 2 min apart per URL, then `opnsense` must be rejected), VM agent and Run Command check (every firewall VM (`OPNsense*` except the GLB test app) Succeeded with agent Ready within 10 min, then with input `enable-run-command` (default true, passed as `EnableRunCommand`) `az vm run-command invoke … opnsense-version` must return `OPNsense <OpnVersion>`; skipped for templates without `EnableRunCommand`), Gateway LB check, GLB test app HTTP 200 (when `glbTestAppUrl` is set), RG delete. Change test logic here, not in the callers. It pins `UseSpotInstances=false`: the test subscription can't create Spot VMs, so Spot is untested (real deployment refused with `SkuNotAvailable` / Capacity Restrictions).

- `releaseCheck.yml` – runs on `master` only, guarded and kept on `dev` like the weekly test: monthly, compares `dev`'s `OpnVersion`/`freebsdImage` with the latest OPNsense release tags and Azure FreeBSD offers, opens a `release-check` issue per new release.
- Azure login in all workflows is GitHub OIDC (`azure/login@v2`, `id-token: write`) with secrets `AZURE_CLIENT_ID` / `AZURE_TENANT_ID` / `AZURE_SUBSCRIPTION_ID`: Entra app `opnazure-github-ci`, Contributor on the test subscription, federated credentials for `master`, `dev` and `pull_request` (other branches can't log in). (The old `AZURE_CREDENTIALS` service principal secret was removed: its tenant's Conditional Access blocks GitHub runners.)

Branch flow: work on `dev`, PR into `master`.

`CHANGELOG.md` follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) with `YYYY.MM` release names (no semver, no tags): add user-visible changes under `## [Unreleased]` in Added / Changed / Deprecated / Removed / Fixed / Security; when `dev` is merged into `master`, rename it to `## [YYYY.MM] - <merge date>` (or add to the current month's release) and update the README's Changelog "Latest" line.

## Project skills

- `.claude/skills/test-deployment` – real Azure deployment of a branch, WebGUI/password/HA checks (`opnlogin.py`), cleanup.
- `.claude/skills/new-opnsense-release` – checklist for moving to a new OPNsense series / FreeBSD image.

## FreeBSD image and OPNsense version constraints

These were found by test deployments (Dec 2026); check them before changing the image or `OpnVersion`:
- `opnsense-bootstrap` only installs an OPNsense series built on the VM's FreeBSD **major** version ("Cannot bootstrap a FreeBSD N release"). OPNsense 26.7 is built on FreeBSD 15, so `OpnVersion` must be 26.7+ with the FreeBSD 15.1 image; 26.1 and older cannot be deployed.
- The image version is `latest` (`bicep/modules/VM/opnsense.bicep`), so a new image version applies to deployments immediately. Custom data is not a fallback: the FreeBSD image's waagent has `Provisioning.ExecuteCustomData=n` and no cloud-init. The manual fallback (`TempPassword` + SSH + run the script by hand) is in the README.
- The image must be a **current** minor release. On first boot it runs `freebsd-update` before the Azure agent reports ready; an EOL image (e.g. 14.3: 2,222 patches) exceeds Azure's ~20 min limit → `OSProvisioningTimedOut`.
- FreeBSD only supports **CustomScriptForLinux 1.x** (`Microsoft.OSTCExtensions`, v2 is Linux-only). It imports `imp` (removed in Python 3.12 → FreeBSD 14.5 image fails at extension install) and opens downloaded files with mode `'rU'` (removed in Python 3.11). So: no `fileUris` (the command `fetch`es the script itself), and the image's Python must be < 3.12 (FreeBSD 15.1 ships 3.11).
- The extension runs `commandToExecute` via `shlex.split` without a shell: shell syntax needs the `/bin/sh -c '...'` wrapper, and every script argument is double-quoted so empty values keep their position.

Debugging a failed deployment: `az vm boot-diagnostics get-boot-log -g <rg> -n <vm>` (JSON string with escape codes) and `az vm get-instance-view -g <rg> -n <vm> --query "instanceView.extensions[0].statuses[0].message"`. The VM reboots ~1 min after the extension finishes; the WebGUI may answer briefly before that reboot.

## Architecture: how a deployment flows

1. `bicep/main.bicep` creates NSG, VNet (if new), public IP, LBs (Active-Active only), then calls `modules/VM/opnsense.bicep` once (TwoNics) or twice (Secondary first, so its trusted NIC IP can be passed to Primary as the HA sync peer).
2. `modules/VM/opnsense.bicep` builds the CustomScript `commandToExecute` (in `protectedSettings`; it fetches `${OpnScriptURI}${ShellScriptName}` and runs it) from `ShellScriptObj`. It resolves subnet prefixes itself by looking up the subnets as `existing` resources (handles both `addressPrefix` and `addressPrefixes`). Positional args passed to the script:
   `<OpnScriptURI> <OpnVersion> <WALinuxVersion> <Primary|Secondary|TwoNics|GLB-Primary|GLB-Secondary> <TrustedGatewayIP> <WindowsSubnetPrefix|1.1.1.1/32> <ELB public IP> <Secondary trusted IP> <base64 password> [<local trusted IP> <GLB frontend IP> <test app rules 1|0>] [<config URI>] [<Run Command 1|0>] [<inbound DNAT target IP>]`
   Arguments 10–15 are built in the module's `extraScriptArgs`. 10–12 are the GLB ones (`ShellScriptObj.LocalIP`/`GLBIP`/`GLBTestApp` = `1`|`0`). 13 is `OpnConfigURI` (base URI for the config XMLs; empty or missing = `OpnScriptURI`). 14 (`ShellScriptObj.RunCommand`, from `EnableRunCommand`) is passed only when it is `0`; the script defaults it to `1`. 15 (`ShellScriptObj.InboundDNATTarget`, from `InboundDNATTargetIP`, Active-Active only) is passed when set, with 14 as its value. Each argument is passed only when it or a later one is needed, with empty values before it, so the default command line of every scenario is unchanged.
   The trusted gateway is computed in Bicep with `cidrHost(prefix, 0)`; the script still accepts a subnet prefix there (older templates) and derives the gateway itself.
   Changing argument order requires updating both this module and `scripts/configureopnsense.sh`.
3. On the VM, `scripts/configureopnsense.sh` fetches its other assets **from `OpnScriptURI` over HTTP**, not from the template package. That URI defaults to the `master` branch on GitHub, so script/config changes only take effect once on `master` or when `OpnScriptURI` is pointed at another branch (the deployment-checker workflows rewrite `master` → the PR head branch or the branch the workflow was run on).
4. The script exits non-zero (failing the extension and the deployment) on a failed download, a SHA-256 mismatch of a pinned upstream file (`opnsense-bootstrap.sh.in` at `BOOTSTRAP_COMMIT`, the WALinuxAgent tarball per `walinux_sha256()`; updating them is in the new-opnsense-release skill), a missing role argument, a placeholder left unreplaced, or when `opnsense-version` is missing after the bootstrap. It picks a config template, `sed`-replaces placeholders, copies it to `/usr/local/etc/config.xml`, then runs a patched `opnsense-bootstrap.sh` (`set -e` disabled, `reboot` → `shutdown -r +1`), installs WALinuxAgent from source, `bash` and `os-frr`, and adds Azure-specific fixes.

### Config XML templates (`scripts/`)
`config.xml` (TwoNics), `config-active-active-primary.xml`, `config-active-active-secondary.xml`, `glb-config-active-active-primary.xml`, `glb-config-active-active-secondary.xml` are full OPNsense configs with placeholders:
- `yyy.yyy.yyy.yyy` – trusted subnet gateway (Azure's first host, `.1` for a /24)
- `zzz.zzz.zzz.zzz` – Windows VM subnet (alias content)
- `www.www.www.www` – external LB public IP (VIP for floating rules)
- `xxx.xxx.xxx.xxx` – Secondary's trusted IP (Primary only: `synchronizetoip`, `pfsyncpeerip`)
- `lll.lll.lll.lll` / `rrr.rrr.rrr.rrr` – GLB configs only: VXLAN local (own trusted IP) and remote (GLB frontend) endpoints
- `ddd.ddd.ddd.ddd` – Active-Active configs only: inbound DNAT target (`InboundDNATTargetIP`), inside the `INBOUND-DNAT-EXAMPLE-BEGIN/END` blocks, which the script deletes when no target is given
- root password hash `$2b$10$YRVo...` (= `opnsense`) and the Primary's HA sync `<password>opnsense</password>` – replaced when a custom `OpnSensePassword` is given.

Changes to firewall rules, interfaces, or HA settings usually need to be made consistently in the three non-GLB XML files (and the two GLB ones where relevant).

Firewall rules are in the MVC model only (`<OPNsense><Firewall><Filter version="1.0.6">`: `rules` = filter rules, `snatrules` = outbound NAT), so they are editable in Firewall > Rules; the legacy `<filter>` and `<nat><outbound>` sections hold no rules (outbound `<mode>` stays there). Field names and order follow what OPNsense's own migration (Firewall > Rules > Migration) writes; UUIDs are fixed. A port in an outbound NAT rule needs protocol `tcp`/`udp`, or OPNsense drops it. The GLB test app rules sit between the `GLB-TESTAPP-RULES-BEGIN/END` comments inside `<rules>`. CI (`check_webgui.py --no-legacy-rules`) fails if a deployed firewall still has legacy rules. HA sync already covers MVC rules (`synchronizerules`, `synchronizenat`). Destination NAT (port forwards) is the MVC `DNat` model, mounted at `<nat><rule uuid=…>` (fields as in core's `models/OPNsense/Firewall/DNat.xml`), not counted by the migration check. The Active-Active example inbound DNAT (`rdr pass`, tag `INBOUND_DNAT`) sits in an `INBOUND-DNAT-EXAMPLE` block in `<nat>`; its LAN SNAT (`tagged INBOUND_DNAT`, any protocol/destination, target `lanip`) is always in `<snatrules>`, so any port forward with that tag is symmetric; a second block holds for a `<staticroutes>` /32 route to the target via `LAN_GW` (without it the forwarded traffic leaves through the WAN NIC, the default route, and the LAN SNAT never matches): only DNATed traffic is SNATed, so internal-LB flows keep their source IP.

In all five XMLs, `LAN_GW` is defined in the `<OPNsense><Gateways>` model (not the legacy `<gateways>` section) with the fixed UUID `5b142ae1-9ba0-4bfb-965b-297850755fa0`, which the base64 `<dashboard>` Gateways widget references. A legacy entry is migrated with a random UUID and the widget then only shows `WAN_DHCP`. Architecture diagrams are `images/*.drawio` (uncompressed draw.io XML) with PNG exports next to them; the README links each to app.diagrams.net.

### Azure-specific OPNsense quirks (in configureopnsense.sh)
- Active-Active XMLs: the ELB public IP VIP (`ipalias`) is on `lo0`, not `wan`: on hn0 it could become the first address (boot order), and pf's `(hn0:0)` outbound NAT then translated to the public IP, which Azure drops. Floating-IP and `rdr` traffic only need the address to be local.
- Static ARP entry for `168.63.129.16` and a boot hook deleting its host route – required for LB health probes and waagent/platform reachability.
- `actions_waagent.conf` registers waagent with OPNsense `configctl`.
- The VM agent must survive the switch to OPNsense (the bootstrap's `pkg delete -fa` removes the image's agent): the script installs `py3xx-setuptools` (for `setup.py`) and `dmidecode` (without it the agent sees a new VM ID after the reboot, clears its state and re-runs the Custom Script extension, which fails on Python 3.13 and leaves the VM *Updating*, so run-command and extension operations hang), moves `/etc/waagent.conf` to `/usr/local/etc/waagent.conf` (where the agent reads it on FreeBSD), sets `waagent_enable=YES` (OPNsense's `rc.freebsd` starts `/etc/rc.d/waagent`), and links `python` to the interpreter, not `python3.x-config`.
- Run Command (argument 14 = `1`, `EnableRunCommand`): RunCommandLinux is a Linux ELF, so `linux_enable=YES` (linux64 module, ELF fallback brand, linprocfs). Its bash shim uses GNU `date --utc --iso-8601=seconds` and `readlink -f` on a not-yet-existing file: wrappers in `/usr/local/libexec/waagent-compat`, first in the agent's PATH via `waagent_env`. OPNsense's repo has no coreutils.
- One-time boot hook renews the WebGUI self-signed cert.
- MANA (Microsoft Azure Network Adapter, Intel v6 sizes; other sizes may land on MANA hosts): FreeBSD 15.1's `if_mana` panics in `mana_sysctl_tx_stat_agg_u64` (NULL `tx_qp`) when OPNsense's boot reads every sysctl (`system_sysctl_configure` → `configd '!system sysctl gather'`) before the ports are up, so the VM boot-loops while the deployment reports Succeeded. The script sets `devmatch_blocklist+=" if_mana"`; traffic stays on `hn` (synthetic). Unfixed in FreeBSD `main` (Dec 2026); remove the blocklist once fixed. AMD v5/v6 sizes landed on Mellanox in tests, which is why CI never hit it.
- Default login after deploy: `root` / `opnsense` unless `OpnSensePassword` is set.

### Management lockdown
`ManagementSourceIP` (default `*` = no change) adds NSG rules on the firewall NICs: allow TCP 22/443 from it (100), allow `AzureLoadBalancer` on 443 for the probes (105), deny TCP 22/443 from `Internet` (110); the Windows VM NSG allows RDP only from it.

Zones and Spot (`UseAvailabilityZones`, `UseSpotInstances`, both default `false`): `modules/VM/opnsense.bicep` takes `zone` (Primary/TwoNics `1`, Secondary `2`) and `useSpot` (priority Spot, eviction Deallocate, maxPrice -1); the OPNsense public IP gets zones 1-3 when zoned. Spot can't use B-series, so `firewallVmSize` swaps a B-series `virtualMachineSize` for `Standard_D2as_v5` (output `firewallVmSize`). The Windows VM and GLB test app are never zonal or Spot. The wizard's size picker excludes ARM64 and Gen1-only sizes (`excludedSizes`, generated from `az vm list-skus`); regenerate it when Azure adds sizes.

Bicep: reference a conditional module's outputs with `module!.outputs.x`, never `any(module).outputs.x`, which compiles without `.value` (this broke `DeployWindows=true`).

### Portal wizard
`bicep/uiFormDefinition.json` steps: `basics` (scope, `scenario` section, `marketplace`), `firewall` (`vm`, `availability`, `opnsense` sections), `addons` (`glbTestApp`, `windows`), `networking` (`vnet`, `publicAccess`), `advanced` (`scripts`), `tagsStep`. Controls in sections are referenced as `steps('firewall').vm.vmSize`. Add-ons comes before Networking because the VNet selectors depend on `DeployWindows`. There are separate VNet selector controls for each scenario × Windows combination (`vnetActiveActiveWindows`, `vnetTwoNicsnoWindows`, …) and two public IP combos (`publicIpTwoNics` with *None*, `publicIpHA` without); the `outputs` section maps them back to template parameters with nested `if()` expressions. New template parameters must be added to the wizard's `outputs` to be settable from the portal. Don't use `Microsoft.Solutions.ArmApiControl` (or other controls that call ARM): the portal then asks every user "Do you trust the authors code?" before showing the form, and "No" falls back to the plain parameter form. A conditional InfoBox goes in its own step-level Section with an empty label: a hidden InfoBox still takes space, and Sections can't be nested. DropDown `defaultValue` is the option's label, not its value. The Create UI Definition sandbox doesn't accept the Form format: preview with `https://portal.azure.com/#create/Microsoft.Template/uri/<encoded ARM URL>/uiFormDefinitionUri/<encoded raw URL at a commit SHA>` (raw branch URLs are cached for minutes).

`PublicIPOption=setupOnly` (TwoNics): the public IP is created and attached as for `new`; after the VM module (whose extension runs the setup) `detachSetupPublicIP` redeploys the untrusted NIC through `modules/vnet/nic.bicep` without it, with the same settings as in `modules/VM/opnsense.bicep` (keep them in step) and its private IP pinned. ARM can't delete the IP, so output `setupPublicIPDeleteCommand` gives the command. With `none`/`setupOnly` the WebGUI needs a jump box in the VNet.

Unsupported parameter combinations (for example `PublicIPOption=none` with an HA pair) fail at validation through `modules/checks/fail.bicep`: a module whose only parameter can never take the value it is given, so Azure shows the message.

Accelerated networking (`EnableAcceleratedNetworking`) is set on both NICs, so it needs a 4+ vCPU size: Azure allows it on only one NIC of a 2 vCPU size (`Standard_D2as_v5` failed with "restricted to have only one network interface with accelerated networking enabled").

Names: every resource name starts with `virtualMachineName` (`<vm>-External-LB`, `<vm>-Internal-LB`, `<vm>-Gateway-LB`, `<vm>-WinVM`, `<vm>-WinVM-RouteTable`, `<vm>-GLB-TestApp-*`), so several deployments can share a resource group; only the VNet (`virtualNetworkName`) and its subnets are fixed. The Windows and test app computer names are fixed (`win11-mgmt`, `glb-testapp-vm`) because the Azure names can exceed the 15/64 character hostname limits. Tests and docs find the Gateway LB by SKU, not by name. Changing a name is a breaking change for redeployments over an existing deployment (Azure creates a second resource, and a public IP can't move to a second load balancer): changelog it.

Tags: `deployedBy: opnazure` and `scenario: <scenarioOption>` (`defaultTags`) on every resource, then `Tags` plus `TagsByResource` (portal) become `tagsByType` in `main.bicep`; modules take `tags` (one type) or `tagsByType`.

### Custom password flow
`OpnSensePassword` (secure param) → base64, passed to `modules/VM/opnsense.bicep` as its own `@secure()` param `OpnSensePasswordB64` (never inside `ShellScriptObj`: a plain object param is recorded in the deployment's inputs) → `protectedSettings` → decoded by the script → bcrypt `$2b$10$` hash via Python `crypt`, or libc `crypt(3)` through ctypes when `crypt` is absent (Python ≥ 3.13). Functions captured with `$(...)` must print only their result on stdout; log to stderr. If hashing fails the script reverts to `opnsense` for both the root hash and the Primary's HA sync password, which must always match the Secondary's root password.

Testing script logic: the script uses BSD `sed -i ""` and `b64decode`; when testing pieces on Linux/WSL, shim those (GNU `sed -i`, `base64 -d`).

## Compiled output
`bicep/main.json` is gitignored (local `az bicep build` output); the authoritative compiled template is `ARM/main.json`.
