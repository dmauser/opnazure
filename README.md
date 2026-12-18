# OPNsense Firewall on Azure

| CI Name | Actions Workflow | CI Status |
|--------|--------|--------|
| BicepBuild | [bicepBuild.yml](./.github/workflows/bicepBuild.yml) | [![bicepBuildCI](https://github.com/dmauser/opnazure/actions/workflows/bicepBuild.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/bicepBuild.yml) |
| Weekly Deployment Test (all scenarios, `master`) | [weeklyDeploymentTest.yml](./.github/workflows/weeklyDeploymentTest.yml) | [![weeklyDeploymentTestCI](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml) |
| Release Check (monthly, `master`) | [releaseCheck.yml](./.github/workflows/releaseCheck.yml) | [![releaseCheckCI](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml) |
| Deployment Checker - Active Active (`dev`) | [deploymentChecker-active-active.yml](./.github/workflows/deploymentChecker-active-active.yml) | [![deploymentCheckeractiveactiveCI](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-active-active.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-active-active.yml) |
| Deployment Checker - two nics (`dev`) | [deploymentChecker-two-nics.yml](./.github/workflows/deploymentChecker-two-nics.yml) | [![deploymentCheckertwonicsCI](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-two-nics.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-two-nics.yml) |
| Deployment Checker - new vnet Active Active (`dev`) | [deploymentChecker-newvnet-active-active.yml](./.github/workflows/deploymentChecker-newvnet-active-active.yml) | [![deploymentCheckernewvnetactiveactiveCI](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-newvnet-active-active.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-newvnet-active-active.yml) |
| Deployment Checker - new vnet two nics (`dev`) | [deploymentChecker-newvnet-two-nics.yml](./.github/workflows/deploymentChecker-newvnet-two-nics.yml) | [![deploymentCheckernewvnettwonicsCI](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-newvnet-two-nics.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker-newvnet-two-nics.yml) |

**Deployment Wizard**

[![Deploy To Azure](https://raw.githubusercontent.com/Azure/azure-quickstart-templates/master/1-CONTRIBUTION-GUIDE/images/deploytoazure.svg?sanitize=true)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2FARM%2Fmain.json%3F/uiFormDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fbicep%2FuiFormDefinition.json)

This template deploys an OPNsense firewall on Azure. It creates a FreeBSD 15.1 VM from the Azure Marketplace and converts it to OPNsense with a silent, slightly modified run of [opnsense-bootstrap](https://github.com/opnsense/update). The default OPNsense version is **26.7**.

## Contents

- [Scenarios](#scenarios)
- [Prerequisites](#prerequisites)
- [Deploy](#deploy)
- [Parameters](#parameters)
- [After deployment](#after-deployment)
- [Troubleshooting](#troubleshooting)
- [Known limitations](#known-limitations)
- [Testing changes from a branch](#testing-changes-from-a-branch)
- [Automated tests](#automated-tests)
- [Updates](#updates)

## Scenarios

| | TwoNics | Active-Active |
|---|---|---|
| Firewalls | 1 | 2 (Primary and Secondary, OPNsense HA with config sync and pfsync) |
| Load balancers | none | Standard external load balancer (public IP) and internal HA-ports load balancer |
| WebGUI | `https://<public IP>` | Primary `https://<public IP>:50443`, Secondary `https://<public IP>:50444` |
| Next hop for your UDRs | Trusted NIC IP of the firewall | Internal load balancer frontend IP |

Both scenarios:

- Use a new VNet (default `10.0.0.0/16`, with `Untrusted-Subnet` `10.0.0.0/24` and `Trusted-Subnet` `10.0.1.0/24`) or your existing VNet and subnets.
- Give each firewall an untrusted NIC (WAN) and a trusted NIC (LAN), both with IP forwarding.
- Create an NSG named `<VM name>-NSG` on both NICs that allows all traffic. Filtering is done by OPNsense.
- Can add a Windows 11 management VM (`Standard_B4ms`) in its own subnet, with a route table that sends `0.0.0.0/0` to the firewall. It gets its own public IP, and its NSG allows RDP (TCP 3389) from any source: restrict the source to your own IP after deployment.

In Active-Active, OPNsense is preconfigured to answer the load balancer health probes, and the external load balancer's public IP is added as a virtual IP so you can use floating-IP rules for port forwarding. The external load balancer has an example rule for TCP 3389 with floating IP enabled.

| Two NICs | Active-Active |
|--------|--------|
|![TwoNics design](./images/two-nics.png)|![Active-Active design](./images/active-active.png)|
| [Open in draw.io](https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fimages%2Ftwo-nics.drawio) · [source](./images/two-nics.drawio) | [Open in draw.io](https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fimages%2Factive-active.drawio) · [source](./images/active-active.drawio) |

The diagrams are draw.io files with the Azure icon set and the OPNsense logo; *Open in draw.io* opens the editable diagram in the browser.

## Prerequisites

- **Permissions:** Contributor (or Owner) on the target resource group. To let the deployment accept the FreeBSD image terms for you (the default), you also need rights to deploy at the subscription scope, for example Contributor on the subscription.
- **FreeBSD image terms:** the FreeBSD 15.1 Marketplace image (publisher `freebsd`, offer `freebsd-15_1`, plan `15_1-release-amd64-gen2-zfs`) has legal terms that must be accepted once per subscription. The deployment does this for you when `AcceptFreeBSDTerms` is `true` (the default, also a checkbox in the wizard). If you only have resource group access, set it to `false` and have someone with subscription access accept the terms once:

  ```bash
  az vm image terms accept --urn freebsd:freebsd-15_1:15_1-release-amd64-gen2-zfs:15.1.0 -o none
  ```

  ```powershell
  Get-AzMarketplaceTerms -Publisher 'freebsd' -Product 'freebsd-15_1' -Name '15_1-release-amd64-gen2-zfs' -OfferType 'latest' | Set-AzMarketplaceTerms -Accept
  ```

- **vCPU quota:** 2 vCPUs per firewall with the default `Standard_B2s` size (4 for Active-Active), plus 4 for the optional Windows VM (`Standard_B4ms`).

## Deploy

### Azure portal

Use the **Deploy to Azure** button above. The wizard asks for the scenario, the VM settings (including the OPNsense password) and the network.

### Azure CLI

```bash
az group create -n opnsense-rg -l eastus

# TwoNics, new VNet
az deployment group create -g opnsense-rg -f bicep/main.bicep -p bicep/main.parameters.json \
  -p scenarioOption=TwoNics OpnSensePassword='<your password>'

# Active-Active in an existing VNet
az deployment group create -g opnsense-rg -f bicep/main.bicep -p bicep/main.parameters.json \
  -p scenarioOption=Active-Active existingvirtualNetwork=existing virtualNetworkName=<vnet> \
     existingUntrustedSubnetName=<untrusted subnet> existingTrustedSubnetName=<trusted subnet> \
     OpnSensePassword='<your password>'
```

You can also deploy the compiled template `ARM/main.json` with the same parameters.

### How long it takes

The VM is created, then a Custom Script extension downloads [scripts/configureopnsense.sh](scripts/configureopnsense.sh), installs OPNsense and reboots the VM. Expect about 10 minutes for TwoNics and about 20 minutes for Active-Active (the two firewalls are installed one after the other). The deployment finishes when the script is done; the firewall reboots into OPNsense about a minute later.

## Parameters

The most important parameters of [bicep/main.bicep](bicep/main.bicep):

| Parameter | Default | Description |
|---|---|---|
| `scenarioOption` | `TwoNics` | `TwoNics` or `Active-Active` |
| `virtualMachineName` | (required) | Firewall VM name. Active-Active appends `-Primary` and `-Secondary` |
| `virtualMachineSize` | `Standard_B2s` | Must support 2 NICs |
| `OpnSensePassword` | `opnsense` | Root password for the WebGUI and SSH (8-72 characters). In Active-Active it is also the HA sync password |
| `OpnVersion` | `26.7` | OPNsense series to install. Must be 26.7 or later (see [Known limitations](#known-limitations)) |
| `AcceptFreeBSDTerms` | `true` | Accept the FreeBSD image terms during deployment (needs subscription-scope rights) |
| `existingvirtualNetwork` | `new` | `new` or `existing` |
| `virtualNetworkName`, `VNETAddress`, `UntrustedSubnetCIDR`, `TrustedSubnetCIDR` | `OPN-VNET`, `10.0.0.0/16`, `10.0.0.0/24`, `10.0.1.0/24` | New VNet settings |
| `existingUntrustedSubnetName`, `existingTrustedSubnetName` | | Subnet names when using an existing VNet |
| `DeployWindows` | `false` | Deploy the optional Windows 11 management VM |
| `WinUsername`, `WinPassword` | | Windows VM admin credentials (required when `DeployWindows` is `true`) |
| `DeployWindowsSubnet` | `10.0.2.0/24` | Windows VM subnet prefix (new VNet) |
| `existingWindowsSubnet` | | Windows VM subnet name (existing VNet) |
| `OpnScriptURI` | `master` branch `scripts/` URL | Where the VM downloads the setup script and config files. Must end with `/` |
| `WALinuxVersion` | `2.15.0.1` | Azure Linux Agent version installed on OPNsense |

### Outputs

| Output | Description |
|---|---|
| `publicIPAddress` | Public IP of the firewall (TwoNics) or of the external load balancer (Active-Active) |
| `opnSenseWebGuiUrls` | WebGUI URL(s) |
| `trustedNextHopIP` | IP to use as next hop in your route tables |

```bash
az deployment group show -g opnsense-rg -n <deployment name> --query properties.outputs
```

## After deployment

1. Open the WebGUI URL from the outputs and accept the self-signed certificate warning.
2. Sign in as `root` with the password you set in `OpnSensePassword`. If you kept the default `opnsense`, **change it right away**. In Active-Active, change it on both firewalls and under **System > High Availability > Settings** on the Primary.
3. To send traffic through the firewall, create a route table with `0.0.0.0/0` (or your prefixes) and next hop type *Virtual appliance* pointing to `trustedNextHopIP`, and associate it with your workload subnets.
4. Create the firewall rules you need in OPNsense. Only the rules needed for management and the load balancer probes are preconfigured.
5. SSH is not open from the internet. Use a VM in the trusted network (or the optional Windows VM), or add a firewall rule.

If the custom password cannot be applied during installation, the script keeps the default `opnsense` on both the root account and the HA sync settings (so the pair keeps syncing) and logs a warning in the extension output.

## Troubleshooting

**Serial Console / boot log.** Boot diagnostics are enabled on every VM, so you can use [Serial Console](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/windows/serial-console-overview) in the portal or read the boot log:

```bash
az vm boot-diagnostics get-boot-log -g opnsense-rg -n <vm name>
```

**Setup script errors.** The script stops with an error (and fails the deployment) when it cannot download a file, a required argument is missing, a placeholder is left in the configuration, or the OPNsense bootstrap fails. Read its output with:

```bash
az vm get-instance-view -g opnsense-rg -n <vm name> --query "instanceView.extensions[0].statuses[0].message" -o tsv
```

**`OSProvisioningTimedOut`.** On first boot the FreeBSD image installs pending FreeBSD updates before it reports to Azure. If the image is old, there are so many updates that Azure gives up after about 20 minutes. Use a current FreeBSD image (the template already does).

**Image terms errors (for example `MarketplacePurchaseEligibilityFailed`).** The FreeBSD terms are not accepted in the subscription. Keep `AcceptFreeBSDTerms` set to `true` or accept them manually (see [Prerequisites](#prerequisites)).

**Authorization errors on `freebsd-terms-*` deployments.** You do not have subscription-scope rights. Set `AcceptFreeBSDTerms` to `false` and get the terms accepted by someone who has them.

## Known limitations

- **OPNsense 26.7 or later only.** opnsense-bootstrap can only install an OPNsense series on the FreeBSD major version it is built on. OPNsense 26.7 is built on FreeBSD 15, and the template uses the FreeBSD 15.1 image. Older series (26.1 and earlier, built on FreeBSD 14) cannot be deployed with current Azure images.
- **Custom Script extension 1.x.** FreeBSD only supports the legacy `CustomScriptForLinux` 1.x extension, which no longer runs on Python 3.12 or later. FreeBSD 15.1 images ship Python 3.11, so this works today, but a future image with a newer Python will break the deployment until Microsoft updates the extension.
- The script installs the Azure Linux Agent from source (`WALinuxVersion`) because OPNsense does not ship it.

## Testing changes from a branch

The VM downloads its script and configuration files from `OpnScriptURI` (by default the `master` branch on GitHub), not from the template. To test changes on another branch, push them and point `OpnScriptURI` at that branch:

```bash
az deployment group create -g opnsense-test -f bicep/main.bicep -p bicep/main.parameters.json \
  -p OpnScriptURI=https://raw.githubusercontent.com/dmauser/opnazure/<branch>/scripts/
```

The *Deployment Checker* workflows do this automatically for the branch they run on.

## Automated tests

The *Weekly Deployment Test* workflow runs every Tuesday at 23:00 UTC on `master` (and on demand from the Actions tab). It deploys `ARM/main.json` for TwoNics and Active-Active with new and existing VNets, checks that every WebGUI accepts the deployment password and rejects `opnsense`, and deletes its resource groups. It signs in to Azure with GitHub OIDC (no stored password): secrets `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID` of an Entra app with federated credentials for this repo and Contributor on the subscription. The monthly *Release Check* workflow (also on `master`) opens an issue when a newer OPNsense series or FreeBSD image is available.

## Updates

### Dec-2026

- **OPNsense 26.7** is the default version, installed on **FreeBSD 15.1** (publisher `freebsd`). Windows management VM updated to Windows 11 25H2.
- New `OpnSensePassword` parameter sets the root password (and the HA sync password in Active-Active) at deployment time.
- The deployment can accept the FreeBSD image terms itself (`AcceptFreeBSDTerms`, on by default).
- Fixed: script arguments could shift when an optional value was empty, so TwoNics and the Active-Active Secondary always kept the default password.
- Fixed: the Custom Script extension no longer downloads the script itself (that step crashes on newer Python); the command downloads and runs it.
- The setup script now fails the deployment on errors instead of reporting success.
- The temporary provisioning password is random on every deployment.
- Boot diagnostics enabled on all VMs (Serial Console).
- Removed the retired Basic public IP option.
- New outputs: public IP, WebGUI URL(s), next-hop IP.
- Active-Active firewalls get the same WAN/LAN dashboard as TwoNics.

### March-2026

- OPNsense 26.1 as default version.
- Azure Linux Agent updated to 2.15.0.1.
- Fixed issue [#69](https://github.com/dmauser/opnazure/issues/69): Cannot select existing VNet in the deployment wizard.
- Added WAN and LAN interfaces to the dashboard.

### March-2025

- OPNsense 25.1 as default version.
- Azure Linux Agent to 2.12.0.4.

### Aug-2024

- Updated FreeBSD to 14.1.
- Fixed a bug to deploy in an existing VNet.

### July-2024

- Added [Serial Console](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-machines/windows/serial-console-overview#access-serial-console-for-virtual-machines-via-azure-portal) support.
- FRR plugin for OPNsense is now installed by default.

### May-2024

- OPNsense 24.1 as default version.
- Fixed deployment issues.

### Nov-2023

- Added support for OPNsense 23.7 (set as default version).
- Removed the single NIC scenario (due to lack of usage).
- Added a configurable option for the WAAgent version and changed the default to the latest version.
- Updated all Bicep API versions and fixed lint warnings.

### Feb-2023

- Added support for OPNsense 23.1.
- Added support to select versions (22.7, 23.1).

### October-2022

- Updated FreeBSD to 13.1, OPNsense to 22.7 and the Azure Linux Agent to 2.8.0.
- Updated the Python symbolic link to 3.9.

### April-2022

- Updated to FreeBSD 13 and OPNsense 22.1.
- Added support for floating IPs in external load balancer rules, to allow port forwarding without asymmetric routing.
- Enabled session sync between firewalls.
- Added the external load balancer's IP as a virtual IP to support floating rules.
- Added an optional Windows management VM in a management network.
- New simplified deployment wizard, with a Bicep refactor to support it.

### Nov-2021

- Added the Active-Active deployment option (Azure internal and external load balancers and OPNsense HA settings).
- Templates are now auto-generated under the `ARM` folder from the Bicep template using GitHub Actions.

## Feedback

Please use the GitHub [issues tab](https://github.com/dmauser/opnazure/issues) to provide feedback.

## Credits

Thanks for direct feedback and contributions from: Adam Torkar, Brian Wurzbacher, [Victor Santana](https://github.com/welasco) and Brady Sondreal, and many others shown on this repository as contributors.
