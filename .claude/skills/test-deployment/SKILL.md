---
name: test-deployment
description: Deploy this repo's OPNsense template to Azure for real and verify it end to end (deployment state, WebGUI login with a custom password, default password rejected, OPNsense/FreeBSD version, HA sync), then delete everything. Use when asked to test, verify or try a deployment of a branch, an OpnVersion or a template change, or before merging dev into master.
---

# Test an OPNsense deployment in Azure

Bicep compilation proves little here: the real failures (image provisioning timeouts, the
Custom Script extension, opnsense-bootstrap, config placeholders, password hashing) only
show up in a real deployment. This skill runs one and checks the result.

## 1. Agree on the scope

Confirm with the user, or use these defaults:
- **Subscription:** ask; never assume. `az account list -o table` lists them.
- **Scenarios:** TwoNics and Active-Active, new VNet. Add `existing` VNet when the change
  touches VNet/subnet logic (create the VNet and `Untrusted-Subnet`/`Trusted-Subnet` first,
  see `.github/workflows/weeklyDeploymentTest.yml`).
- **OpnVersion:** the template default unless the change is about versions.
- **Region:** `eastus`.

## 2. Preconditions

1. **The scripts come from GitHub, not from your checkout.** The VM fetches
   `configureopnsense.sh` and the config XMLs from `OpnScriptURI`. Changes under `scripts/`
   must be committed and pushed, and `OpnScriptURI` must point at that branch:
   `https://raw.githubusercontent.com/dmauser/opnazure/<branch>/scripts/`. Check
   `git status` and `git log origin/<branch>..HEAD`; if scripts are unpushed, ask before pushing.
   The Bicep is taken from the local checkout.
2. **Snapshot the template.** Copy `bicep/` to a new folder in the scratchpad (e.g.
   `bicep-<label>`) and deploy from there, so later local edits don't change runs in flight.
3. **vCPU quota.** Each firewall uses 2 B-series vCPUs (TwoNics 2, Active-Active 4).
   `az vm list-usage -l eastus --subscription <sub> --query "[?contains(name.value,'standardBSFamily')]" -o table`.
4. **Image terms are a legal agreement.** `AcceptFreeBSDTerms=true` (default) accepts them for
   the whole subscription. Check first:
   `az vm image terms show --publisher <publisher> --offer <offer> --plan <plan> --subscription <sub> --query accepted -o tsv`
   (image values: `freebsdImage` in `bicep/main.bicep`).
   If not accepted, ask the user for explicit approval for that image in that subscription
   before deploying; if they decline, deploy with `AcceptFreeBSDTerms=false` and expect a
   marketplace error.
5. **Password.** Generate a random test password into a scratchpad file (never echo it):
   `python -c "import secrets;print('T'+secrets.token_urlsafe(14)+'!')" > <scratchpad>/opnpw.txt`.

## 3. Deploy

Create one resource group per scenario, tagged so leftovers are easy to find, and start the
deployments in the background (they take 9–20 minutes):

```bash
SUB=<subscription id>; S=<scratchpad>; URI=https://raw.githubusercontent.com/dmauser/opnazure/<branch>/scripts/
for sc in twonics aa; do opt=TwoNics; [ $sc = aa ] && opt=Active-Active
  az group create --subscription $SUB -n opnazure-<label>-$sc -l eastus --tags purpose=opnazure-dev-test -o none
  nohup az deployment group create --subscription $SUB -g opnazure-<label>-$sc -n <label>-$sc \
    -f $S/bicep-<label>/main.bicep -p $S/bicep-<label>/main.parameters.json \
    -p scenarioOption=$opt OpnScriptURI=$URI OpnSensePassword="$(cat $S/opnpw.txt)" \
    --query properties.provisioningState -o tsv > $S/<label>-$sc.log 2>&1 &
done
```

Add `OpnVersion=<x.y>` / `AcceptFreeBSDTerms=<bool>` when testing those. Then watch with a
Monitor (not a sleep loop) that polls `az deployment group show ... --query
"[properties.provisioningState, properties.duration]"` every 60 s and, on `Failed`, prints for
each VM:
`az vm get-instance-view -g <rg> -n <vm> --query "[instanceView.statuses[?starts_with(code,'ProvisioningState')].displayStatus | [0], instanceView.extensions[0].statuses[0].message]" -o tsv`.

Typical durations: TwoNics ~9 min, Active-Active ~19 min (Secondary, then Primary).

## 4. Diagnose failures

| Symptom | Cause |
|---|---|
| `OSProvisioningTimedOut` | Old/EOL FreeBSD image: first-boot `freebsd-update` takes longer than Azure's limit. Use a current minor release. |
| Extension: `No module named 'imp'` | Image Python ≥ 3.12; CustomScriptForLinux 1.x can't run. Image can't be used. |
| Extension: `invalid mode: 'rU'` | `fileUris` set on the extension; the command must fetch the script itself. |
| Script: `Cannot bootstrap a FreeBSD N release` / "OPNsense bootstrap failed" | OpnVersion is not built on the image's FreeBSD major version. |
| Script: download / placeholder / argument errors | See the message; arguments are positional (see CLAUDE.md). |
| `MarketplacePurchaseEligibilityFailed` | Image terms not accepted. |

Boot log (serial console): `az vm boot-diagnostics get-boot-log -g <rg> -n <vm> > log.json`, then
decode the JSON string and strip ANSI escapes before grepping (`opnsense`, `error`, `fail`,
`freebsd-update`).

## 5. Verify a successful deployment

The deployment ends when the script finishes; the VM reboots into OPNsense about a minute
later, and the WebGUI may answer briefly before that reboot. Retry for up to ~15 minutes and
treat a login as final only after the reboot (two successes a couple of minutes apart).

Use `opnlogin.py` from this skill's folder. On Git Bash: `export MSYS_NO_PATHCONV=1` and pass
the script and password file as `C:/...` paths.

| Check | Command | Expect |
|---|---|---|
| Login with the custom password | `python opnlogin.py <url> <pwfile>` | `LOGIN_OK` |
| Default password rejected | `python opnlogin.py <url> <pwfile> opnsense` | `LOGIN_FAILED` |
| Versions | `python opnlogin.py <url> <pwfile> "" /api/diagnostics/system/system_information` | `OPNsense <OpnVersion>.x`, expected FreeBSD |
| HA sync (Active-Active, Primary) | `python opnlogin.py https://<pip>:50443 <pwfile> "" /api/core/hasync_status/version` | JSON with the Secondary's firmware version |

URLs: TwoNics `https://<pip>`; Active-Active Primary `https://<pip>:50443`, Secondary
`https://<pip>:50444`.

**GatewayLoadBalancer** (same URLs as Active-Active): with `DeployGLBTestApp=true` (default),
`curl` the `glbTestAppUrl` output: HTTP 200 proves the data path and the preconfigured rules.
Outbound from the test VM (the test LB's outbound rule, through the GLB and in on glbint):
`az vm run-command invoke -g <rg> -n <vm>-GLB-TestApp-VM --command-id RunShellScript --scripts "curl -s -m 20 ifconfig.io"`
must print the test app's public IP (run-command works on the Ubuntu VM; on the NVAs it hangs, use the OPNsense API).
Output `glbTestAppLogin` must say the VM got the OPNsense password when `OpnSensePassword` has 3 of
lowercase/uppercase/digit/special (a random one otherwise, e.g. with the default `opnsense`).
With `DeployGLBTestApp=false`, check the firewalls have no `GLB test app` rules, then chain a
consumer Standard LB to output `gatewayLoadBalancerFrontendId` (Ubuntu + nginx, e.g. dmauser/azure-gateway-lb
`bicep/consumer-vm.bicep`), confirm `curl` times out (default deny), add rules on the Primary
with `POST /api/firewall/filter/add_rule` (interface `opt2` = glbext TCP 80, `opt1` = glbint any)
+ `/api/firewall/filter/apply`, sync with `POST /api/core/hasync_status/restart_all`, then expect
10/10 HTTP 200. Packet capture through the API (or `tcpdump` with `az vm run-command` when deployed with `EnableRunCommand`):
`/api/diagnostics/packet_capture/set` with `{"packetcapture":{"settings":{"interface":"vxlan1,vxlan0",...}}}`,
then `start/<uuid>`, `stop/<uuid>`, `view/<uuid>`: a SYN shows on vxlan1, then vxlan0. The public IP is in the deployment outputs (`publicIPAddress`) or
`az network public-ip show -g <rg> -n OPNsense-PublicIP`.

## 6. Clean up and report

Always delete the test resource groups, also after failures:
`az group delete --subscription $SUB -n <rg> -y --no-wait`, then confirm nothing tagged is left:
`az group list --subscription $SUB --tag purpose=opnazure-dev-test -o table`.
Delete the scratchpad password file.

Report a table per scenario: deployment result and duration, login with custom password,
default rejected, versions, HA sync, plus the root cause of any failure.
