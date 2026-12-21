<div align="center">

# OPNsense Firewall on Azure

**Deploy an OPNsense firewall, or an active-active HA pair, into your Azure VNet in one click.**

[![OPNsense](https://img.shields.io/badge/OPNsense-26.7-E44A20?logo=opnsense&logoColor=white)](https://docs.opnsense.org/releases.html)
[![FreeBSD](https://img.shields.io/badge/FreeBSD-15.1-AB2B28?logo=freebsd&logoColor=white)](https://www.freebsd.org/releases/)
[![Bicep](https://img.shields.io/badge/IaC-Bicep-0078D4?logo=microsoftazure&logoColor=white)](bicep/main.bicep)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
<br>
[![BicepBuild](https://github.com/dmauser/opnazure/actions/workflows/bicepBuild.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/bicepBuild.yml)
[![Weekly Deployment Test](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml)
[![Release Check](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml)

[![Deploy To Azure](https://raw.githubusercontent.com/Azure/azure-quickstart-templates/master/1-CONTRIBUTION-GUIDE/images/deploytoazure.svg?sanitize=true)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2FARM%2Fmain.json%3F/uiFormDefinitionUri/https%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fbicep%2FuiFormDefinition.json)

[Quick start](#quick-start) · [Architecture](#architecture) · [Parameters](#parameters) · [After deployment](#after-deployment) · [Troubleshooting](#troubleshooting) · [Development](#development) · [Changelog](#changelog)

</div>

---

## Overview

This template creates a FreeBSD 15.1 VM from the Azure Marketplace and converts it in place to **OPNsense 26.7** with a silent, slightly modified run of [opnsense-bootstrap](https://github.com/opnsense/update). The firewall comes up preconfigured for Azure: interfaces, gateway, load balancer health probes, the Azure Linux Agent and, for the HA pair, CARP, state sync and configuration sync.

**Highlights**

- 🔥 **Three scenarios:** a single firewall (*TwoNics*), an *Active-Active* pair behind Azure Standard load balancers with OPNsense HA preconfigured, or an HA pair behind an Azure **Gateway Load Balancer** (*GatewayLoadBalancer*, VXLAN bump-in-the-wire).
- 🌐 **New or existing VNet**, with an optional Windows 11 management VM.
- 🔑 **Your own root password** at deployment time, hashed with bcrypt on the VM. It is also the HA sync password.
- 📜 **Marketplace terms handled for you:** the deployment accepts the FreeBSD image terms in your subscription (opt-out available).
- 🩺 **Fails loudly:** a download, configuration or bootstrap error fails the deployment instead of leaving a half-configured VM. Boot diagnostics and Serial Console are enabled.
- ✅ **Tested every week:** every scenario is deployed and logged in to by an automated test.

## Quick start

### Azure portal

1. Click **Deploy to Azure** above.
2. **Basics:** pick the region and the scenario (*Two NICs*, *Active-Active* or *Gateway Load Balancer*); each shows what it deploys.
3. **Firewall:** VM name, [size, disk type, accelerated networking](#sizing-zones-and-spot), availability zones or Spot, and the **OPNsense root password**.
4. **Add-ons:** the Gateway LB [test application](#glb-test-app) (on by default) or the Windows management VM.
5. **Networking:** a new or existing VNet and subnets, the public IP (new, existing, or none for TwoNics: then a [jump box](#no-public-ip) is needed for the WebGUI), and your **management source IP**.
6. **Advanced** (script URL, agent version: leave the defaults) and **Tags**, then create.
7. After about 10 minutes (TwoNics) or 20 minutes (Active-Active, GatewayLoadBalancer), open the WebGUI URL from the deployment outputs and sign in as `root`. With the GatewayLoadBalancer test app, also open `glbTestAppUrl`.

### Azure CLI

```bash
az group create -n opnsense-rg -l eastus

# TwoNics, new VNet
az deployment group create -g opnsense-rg -f bicep/main.bicep -p bicep/main.parameters.json \
  -p scenarioOption=TwoNics OpnSensePassword='<your password>' ManagementSourceIP=<your public IP>/32

# Active-Active in an existing VNet
az deployment group create -g opnsense-rg -f bicep/main.bicep -p bicep/main.parameters.json \
  -p scenarioOption=Active-Active existingvirtualNetwork=existing virtualNetworkName=<vnet> \
     existingUntrustedSubnetName=<untrusted subnet> existingTrustedSubnetName=<trusted subnet> \
     OpnSensePassword='<your password>'

# Gateway Load Balancer pair, new VNet, with the test app (add DeployGLBTestApp=false to skip it)
az deployment group create -g opnsense-rg -f bicep/main.bicep -p bicep/main.parameters.json \
  -p scenarioOption=GatewayLoadBalancer OpnSensePassword='<your password>'

# WebGUI URL(s) and the next-hop IP for your route tables
# (GatewayLoadBalancer: gatewayLoadBalancerFrontendId to chain your load balancer to, glbTestAppUrl)
az deployment group show -g opnsense-rg -n main --query properties.outputs
```

The compiled template [`ARM/main.json`](ARM/main.json) takes the same parameters.

## Prerequisites

| Requirement | Details |
|---|---|
| **Permissions** | Contributor on the target resource group. To let the deployment accept the FreeBSD image terms (the default), also the right to deploy at subscription scope, for example Contributor on the subscription. |
| **FreeBSD image terms** | The image (publisher `freebsd`, offer `freebsd-15_1`, plan `15_1-release-amd64-gen2-zfs`) has terms that must be accepted once per subscription. `AcceptFreeBSDTerms=true` (default) does it for you; see below to do it manually. |
| **vCPU quota** | 2 vCPUs per firewall with the default `Standard_B2s` (4 for Active-Active and GatewayLoadBalancer), plus 4 for the optional Windows VM (`Standard_B4ms`) or 1 for the GatewayLoadBalancer test app (`Standard_B1s`). |

<details>
<summary><b>Accept the FreeBSD image terms manually</b> (when you only have resource group access)</summary>

Set `AcceptFreeBSDTerms` to `false` and have someone with subscription access run one of:

```bash
az vm image terms accept --urn freebsd:freebsd-15_1:15_1-release-amd64-gen2-zfs:15.1.0 -o none
```

```powershell
Get-AzMarketplaceTerms -Publisher 'freebsd' -Product 'freebsd-15_1' -Name '15_1-release-amd64-gen2-zfs' -OfferType 'latest' | Set-AzMarketplaceTerms -Accept
```

</details>

## Architecture

| | TwoNics | Active-Active | GatewayLoadBalancer |
|---|---|---|---|
| **Firewalls** | 1 | 2 (Primary and Secondary) with CARP, pfsync and XMLRPC config sync | 2 (Primary and Secondary) with XMLRPC config sync |
| **Load balancers** | none | Standard external load balancer (public IP) and internal HA-ports load balancer | Standard external load balancer (management NAT and outbound SNAT only) and a Gateway load balancer in the trusted subnet |
| **WebGUI** | `https://<public IP>` | Primary `https://<public IP>:50443`, Secondary `https://<public IP>:50444` | Same as Active-Active |
| **Next hop for your UDRs** | Trusted NIC of the firewall | Internal load balancer frontend IP | none: chain your Standard load balancer frontend (or VM public IP) to `gatewayLoadBalancerFrontendId` |

<table>
<tr>
<th width="50%">TwoNics</th>
<th width="50%">Active-Active</th>
</tr>
<tr>
<td><img src="images/two-nics.png" alt="TwoNics architecture: one OPNsense VM with an untrusted NIC behind a public IP and a trusted NIC that is the next hop for workloads"></td>
<td><img src="images/active-active.png" alt="Active-Active architecture: two OPNsense VMs behind an external Standard load balancer and an internal HA-ports load balancer, with HA sync between them"></td>
</tr>
<tr>
<td align="center"><a href="https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fimages%2Ftwo-nics.drawio">Open in draw.io</a> · <a href="images/two-nics.drawio">source</a></td>
<td align="center"><a href="https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fimages%2Factive-active.drawio">Open in draw.io</a> · <a href="images/active-active.drawio">source</a></td>
</tr>
<tr>
<th colspan="2">GatewayLoadBalancer</th>
</tr>
<tr>
<td colspan="2"><img src="images/gateway-lb.png" alt="GatewayLoadBalancer architecture: your application's public load balancer is chained to an Azure Gateway Load Balancer, which sends every packet in VXLAN through one of two OPNsense VMs; an external load balancer provides management access and outbound SNAT"></td>
</tr>
<tr>
<td colspan="2" align="center"><a href="https://app.diagrams.net/#Uhttps%3A%2F%2Fraw.githubusercontent.com%2Fdmauser%2Fopnazure%2Fmaster%2Fimages%2Fgateway-lb.drawio">Open in draw.io</a> · <a href="images/gateway-lb.drawio">source</a></td>
</tr>
</table>

**All scenarios**

- Use a new VNet (default `10.0.0.0/16`, with `Untrusted-Subnet` `10.0.0.0/24` and `Trusted-Subnet` `10.0.1.0/24`) or your existing VNet and subnets.
- Give each firewall an untrusted NIC (WAN) and a trusted NIC (LAN), both with IP forwarding.
- Attach an NSG named `<VM name>-NSG` to every NIC. It allows all traffic (filtering is done by OPNsense), except that with `ManagementSourceIP` set, the WebGUI (TCP 443) and SSH (TCP 22) only accept that source from the internet.
- Can add a Windows 11 management VM in its own subnet, with a route table that sends `0.0.0.0/0` to the firewall (TwoNics and Active-Active only).

> [!WARNING]
> With the default `ManagementSourceIP` of `*`, the WebGUI and the optional Windows VM's RDP (TCP 3389, on its own public IP) are reachable from **any** source. Set `ManagementSourceIP` to your public IP (for example `203.0.113.10/32`) to restrict them.

**Active-Active details:** OPNsense answers the load balancers' health probes (TCP 443), the external load balancer's public IP is configured as a virtual IP for floating-IP rules, and the external load balancer has an example floating-IP rule for TCP 3389 plus an outbound SNAT rule for both firewalls.

**GatewayLoadBalancer details:** the [Gateway Load Balancer](https://learn.microsoft.com/azure/load-balancer/gateway-overview) sends every packet for a chained frontend through one of the firewalls in VXLAN, and the firewall sends it back to the Gateway LB, which delivers it. Inbound and return traffic of a flow use the same firewall.

- Fixed addresses in the trusted subnet: Gateway LB frontend at the 4th address (`10.0.1.4` in a `/24`), Primary at the 5th (`.5`), Secondary at the 6th (`.6`). In an existing subnet these must be free.
- Gateway LB backend pool with two tunnel interfaces: *Internal* VNI 800 / UDP 10800 and *External* VNI 801 / UDP 10801, an HA-ports rule and a TCP 443 health probe.
- On each firewall: `vxlan0` (VNI 800, interface **glbint**) and `vxlan1` (VNI 801, **glbext**) from its trusted NIC IP to the Gateway LB frontend, bridged in `bridge0`. Both NICs run at MTU 4000 so the 1550-byte VXLAN packets of full 1500-byte frames fit; the VXLAN and bridge interfaces stay at 1500. A boot hook (`/usr/local/etc/rc.syshook.d/start/25-glb-vxlan`) re-asserts this at every boot.
- **Firewall rules.** OPNsense filters on the bridge members: traffic from the internet to your service enters on **glbext**, the replies from your backend on **glbint**. Without the test app nothing passes until you add rules; with it, the two rules below let TCP 80 through. For your own service, add rules the same way, for example for a web server: pass TCP 80 in on *glbext*, pass any in on *glbint*. Make the changes on the Primary and sync them (*System › High Availability › Status › Synchronize*).
- To put your own application behind the firewalls, chain its Standard load balancer frontend (or a VM's Standard public IP) after deployment, from the consumer side (another resource group or subscription is fine):

  ```bash
  GLB=$(az deployment group show -g opnsense-rg -n main --query properties.outputs.gatewayLoadBalancerFrontendId.value -o tsv)
  az network lb frontend-ip update -g <consumer rg> --lb-name <consumer Standard LB> -n <frontend> --gateway-lb "$GLB"
  ```

<a id="glb-test-app"></a>**GatewayLoadBalancer test app** (`DeployGLBTestApp`, on by default; the portal checkbox *Deploy a test application chained to the Gateway Load Balancer*): a ready-made consumer that shows traffic passing through the firewalls.

- **What it deploys**, in the same resource group: VNet `GLB-TestApp-VNET` (address space `GLBTestAppVnetAddress`, default `10.100.0.0/16`; the app subnet is its first /24, or the whole VNet when it is a /24 or smaller. It is not peered, so it can't clash with your networks), an NSG that allows only TCP 80 from the internet, Ubuntu 24.04 VM `GLB-TestApp-VM` (`Standard_B1s`, no public IP, no SSH exposed) running a small web page, and Standard public load balancer `GLB-TestApp-LoadBalance` whose frontend is **chained to the Gateway LB**.
- **Firewall rules it adds** on both firewalls: *GLB test app: allow HTTP from the internet (glbext)* (pass TCP 80 in on glbext) and *GLB test app: allow traffic from the application side (glbint)* (pass any in on glbint). Without the test app they are not created, and the firewalls start with default deny.
- **Try it:** open the `glbTestAppUrl` output (`http://<test app public IP>/`). The page says which VM served it; each request went through one of the firewalls in VXLAN. To see the packets, run *Interfaces › Diagnostics › Packet Capture* on `vxlan1` and `vxlan0`: each request shows up on vxlan1 (glbext), then vxlan0 (glbint).
- **Remove it later:** delete the two rules on the Primary and synchronize (the firewalls go back to default deny), then delete the `GLB-TestApp-*` resources. Deleting the test app's load balancer first is the clean way: it removes the chain.
- **Sign in to the test VM:** user `azureuser`, password = your `OpnSensePassword` when Azure accepts it as a Linux password (at least 3 of: lowercase, uppercase, digit, special character). With the default `opnsense`, or another password that doesn't qualify, the VM gets a random password instead and the deployment still succeeds; the `glbTestAppLogin` output says which one it got. The VM has no public IP and its NSG allows only TCP 80, so sign in through:
  - **Serial Console** (no extra resources): portal › `GLB-TestApp-VM` › *Help* › *Serial console*, or `az serial-console connect -g <rg> -n GLB-TestApp-VM` (needs the `serial-console` CLI extension). Boot diagnostics is already enabled.
  - **Azure Bastion**: add an `AzureBastionSubnet` (/26 or larger) to `GLB-TestApp-VNET` and deploy Bastion there; with a VNet of /24 or smaller there is no room, so pick a larger `GLBTestAppVnetAddress`.
  - **Run Command**, to run a command without signing in: `az vm run-command invoke -g <rg> -n GLB-TestApp-VM --command-id RunShellScript --scripts "systemctl status testapp"`.
  - To set or reset the password: `az vm user update -g <rg> -n GLB-TestApp-VM -u azureuser -p <new password>`.
  
  The VM has no outbound internet access (the test VNet has no NAT), so `apt` doesn't work from it.
- **Its address space:** set *Test application VNet address space* in the portal (shown under the checkbox), or pass `GLBTestAppVnetAddress=<CIDR>` (/8 to /29). The firewall rules don't depend on it.
- **Opt out:** uncheck the box in the portal, or pass `DeployGLBTestApp=false`. The firewall pair is deployed alone, with no rules, ready for your own application.

<a id="no-public-ip"></a>

### Firewall without a public IP (TwoNics)

The setup downloads OPNsense and its packages from the internet, so the firewall needs outbound internet access while it is installed. Two options leave it without a public IP afterwards:

| `PublicIPOption` | During setup | After deployment |
|---|---|---|
| `setupOnly` (wizard: *None* + *Temporary public IP*, recommended) | A public IP (`<virtualMachineName>-SetupPublicIP`) on the untrusted NIC | Detached from the firewall. It stays in the resource group, and is billed, until you delete it: run the command in the `setupPublicIPDeleteCommand` output |
| `none` (wizard: *None* + *I provide outbound access*) | No public IP: the untrusted subnet must already reach the internet (a NAT gateway, or a route to a firewall that allows it), or the setup cannot download OPNsense and the deployment fails | No public IP |

> [!IMPORTANT]
> **You need a jump box.** Without a public IP the WebGUI and SSH are reachable only from inside the VNet (or a peered one), at the untrusted NIC's private IP: the deployment output `opnSenseWebGuiAccess` (portal: the deployment's **Outputs**) gives the address to open. Use a VM there, reached through [Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-overview), a VPN or its own public IP. The Windows management VM add-on (`DeployWindows`) works as one: RDP to its public IP, then open the address from `opnSenseWebGuiAccess`.

After the setup the firewall still needs outbound internet access for OPNsense updates. With `setupOnly` in a VNet the template creates, it gets Azure's implicit [default outbound access](https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access) (tested: the firmware update check works). Microsoft is retiring that access for new VNets, and existing VNets may have private subnets, so for production give the untrusted subnet an explicit outbound method such as a [NAT gateway](https://learn.microsoft.com/azure/nat-gateway/nat-overview).

Active-Active and GatewayLoadBalancer always need a public IP, for the external load balancer.

<a id="sizing-zones-and-spot"></a>**Sizing, zones and Spot:**

- **VM size** (`virtualMachineSize`, portal *Virtual machine size*): any x64 size that supports Generation 2 VMs works; the portal lists the recommended ones first and hides ARM64 and Generation 1-only sizes, which the FreeBSD image can't run on. The default `Standard_B2s` is the cheapest for labs. B-series v1 retires in 2028: `Standard_B2s_v2` or `Standard_B2as_v2` are the newer burstable sizes, and D-series sizes (`Standard_D2as_v5`, `Standard_D4as_v5`, …) give steady throughput for production. Check your vCPU quota for the size family.
- **Availability zones** (`UseAvailabilityZones`, portal checkbox *Place the OPNsense VMs in availability zones*): TwoNics goes to zone 1; in Active-Active and GatewayLoadBalancer the Primary goes to zone 1 and the Secondary to zone 2, so a zone failure leaves one firewall running and the load balancers move traffic to it. The OPNsense public IP is created zone-redundant; the Standard load balancers are zone-redundant either way. The region and the size must support zones (`az vm list-skus -l <region> --size <size> --query "[].locationInfo[].zones"`). It is set at creation: an existing deployment can't be moved into zones by redeploying.
- **Spot VMs** (`UseSpotInstances`, portal checkbox *Use Azure Spot VMs for OPNsense*): the OPNsense VMs are created as Spot VMs with eviction policy *Deallocate* and no price cap, so they cost much less but Azure can stop them whenever it needs the capacity, both HA members included. Start them again from the portal or with `az vm start`. Spot doesn't support B-series sizes, so a B-series `virtualMachineSize` is replaced by `Standard_D2as_v5` (the `firewallVmSize` output shows the size used). Only some subscription types offer Spot (Enterprise Agreement, pay-as-you-go, sponsored, CSP) and it uses the separate *Low-priority vCPUs* quota. On other subscriptions (for example Visual Studio / MSDN) Azure refuses every Spot size with a misleading `SkuNotAvailable` ... *Capacity Restrictions* error: deploy without Spot there. The same error on a supported subscription means there is no Spot capacity for that size in the region right now: pick another size or region. Prices and eviction rates per size: portal › *Virtual machines* › *Create* › *Azure Spot instance* › *See historical pricing and eviction rates*. The Windows VM and the GatewayLoadBalancer test app stay regular VMs.

**How it is installed:** after the VM is created, a Custom Script extension downloads [`scripts/configureopnsense.sh`](scripts/configureopnsense.sh), which writes the OPNsense configuration, runs opnsense-bootstrap and installs the Azure Linux Agent. The opnsense-bootstrap script and the Azure Linux Agent source are pinned to a tested version and checked against a SHA-256 before they run; OPNsense packages are verified by `pkg` with the OPNsense signing keys. The deployment finishes when the script is done; the VM reboots into OPNsense about a minute later.

## Parameters

The most important parameters of [`bicep/main.bicep`](bicep/main.bicep):

| Parameter | Default | Description |
|---|---|---|
| `scenarioOption` | `TwoNics` | `TwoNics`, `Active-Active` or `GatewayLoadBalancer` |
| `virtualMachineName` | *(required)* | Firewall VM name. Active-Active and GatewayLoadBalancer append `-Primary` and `-Secondary` |
| `virtualMachineSize` | `Standard_B2s` | Any x64 size with Generation 2 support and 2 NICs (every current x64 size qualifies); the portal hides ARM64 and Generation 1-only sizes. B-series for labs, D-series (for example `Standard_D2as_v5`, `Standard_D4as_v5`) for steady throughput. See [Sizing, zones and Spot](#sizing-zones-and-spot) |
| `UseAvailabilityZones` | `false` | Put the OPNsense VMs in [availability zones](#sizing-zones-and-spot): TwoNics zone 1; HA pairs Primary zone 1, Secondary zone 2. The OPNsense public IP becomes zone-redundant |
| `OsDiskType` | `Premium_LRS` | OPNsense OS disk: `Premium_LRS`, `StandardSSD_LRS` or `Standard_LRS`. Premium needs a size with premium storage (an `s` in the name) |
| `EnableAcceleratedNetworking` | `false` | Accelerated networking (SR-IOV) on both OPNsense NICs. Needs a size with **4 or more vCPUs** that supports it (for example `Standard_D4as_v5`): 2 vCPU sizes allow it on only one NIC, so the deployment fails, and B-series v1 doesn't support it |
| `PublicIPOption` | `new` | OPNsense public IP: `new`, `existing` (set `existingPublicIPId`: Standard, static, unused, same region), or for TwoNics only `setupOnly` (a public IP for the setup, detached afterwards) or `none` (you provide outbound access). Without a public IP you need a **jump box** to reach the WebGUI: see [Firewall without a public IP](#no-public-ip) |
| `PublicIPName`, `existingPublicIPId` | | Name of a new public IP (default `<virtualMachineName>-PublicIP`), or the resource ID of an existing one |
| `Tags`, `TagsByResource` | `{}` | Tags for every resource the template creates; `TagsByResource` (what the portal's *Tags* step sends) sets them per resource type and wins over `Tags` |
| `UseSpotInstances` | `false` | Deploy the OPNsense VMs as [Azure Spot VMs](#sizing-zones-and-spot) (labs and tests only: they can be evicted). A B-series size is replaced by `Standard_D2as_v5` |
| `OpnSensePassword` | `opnsense` | Root password for the WebGUI and SSH (8–72 characters). In Active-Active and GatewayLoadBalancer it is also the HA sync password, and the [GLB test VM](#glb-test-app)'s `azureuser` password when it has 3 of lowercase, uppercase, digit and special character. Secure: not recorded in the deployment's parameters |
| `ManagementSourceIP` | `*` | Public IP or CIDR allowed to reach the WebGUI (TCP 443) and SSH (TCP 22) from the internet, and RDP to the Windows VM. `*` allows any source. If you publish your own service on TCP 443 or 22 through the firewall, keep `*` or add an NSG rule for it |
| `OpnVersion` | `26.7` | OPNsense series to install. Must be 26.7 or later ([why](#known-limitations)) |
| `AcceptFreeBSDTerms` | `true` | Accept the FreeBSD image terms during deployment (needs subscription-scope rights) |
| `existingvirtualNetwork` | `new` | `new` or `existing` |
| `virtualNetworkName`, `VNETAddress`, `UntrustedSubnetCIDR`, `TrustedSubnetCIDR` | `OPN-VNET`, `10.0.0.0/16`, `10.0.0.0/24`, `10.0.1.0/24` | New VNet settings |
| `existingUntrustedSubnetName`, `existingTrustedSubnetName` | | Subnet names when using an existing VNet |
| `DeployWindows` | `false` | Deploy the optional Windows 11 management VM (ignored with GatewayLoadBalancer) |
| `DeployGLBTestApp` | `true` | GatewayLoadBalancer only: deploy the [test app](#glb-test-app) chained to the Gateway LB and add firewall rules that let TCP 80 reach it. `false` = firewall pair only, default deny |
| `GLBTestAppVnetAddress` | `10.100.0.0/16` | GatewayLoadBalancer with `DeployGLBTestApp`: test app VNet address space (/8 to /29); the app subnet is its first /24, or the whole VNet when smaller |
| `WinUsername`, `WinPassword` | | Windows VM admin credentials (required when `DeployWindows` is `true`) |
| `DeployWindowsSubnet` | `10.0.2.0/24` | Windows VM subnet prefix (new VNet) |
| `existingWindowsSubnet` | | Windows VM subnet name (existing VNet) |
| `OpnScriptURI` | `master` branch `scripts/` URL | Where the VM downloads the setup script and config files. Must end with `/` |
| `WALinuxVersion` | `2.15.0.1` | Azure Linux Agent version installed on OPNsense. Versions without a pinned checksum in the script install unverified, with a warning in the log |

**Outputs**

| Output | Description |
|---|---|
| `publicIPAddress` | Public IP of the firewall (TwoNics) or of the external load balancer (Active-Active, GatewayLoadBalancer) |
| `opnSenseWebGuiUrls` | WebGUI URL(s) |
| `opnSenseWebGuiAccess` | How to open the WebGUI, in one sentence (with no public IP: the private address to open from a jump box) |
| `securityReminders` | What still needs securing: the default `opnsense` password, or a WebGUI open to the internet (`ManagementSourceIP=*`). Empty when there is nothing |
| `setupPublicIPDeleteCommand` | `PublicIPOption=setupOnly`: command that deletes the detached setup public IP |
| `trustedNextHopIP` | IP to use as next hop in your route tables (empty for GatewayLoadBalancer) |
| `gatewayLoadBalancerFrontendId` | GatewayLoadBalancer: frontend IP configuration ID to chain your load balancer or public IP to |
| `gatewayLoadBalancerFrontendIP` | GatewayLoadBalancer: Gateway LB frontend IP (VXLAN remote endpoint) |
| `glbTestAppUrl` | GatewayLoadBalancer with `DeployGLBTestApp`: URL of the test app, served through the firewalls |
| `firewallVmSize` | Size the OPNsense VMs were deployed with (differs from `virtualMachineSize` when Spot replaced a B-series size) |
| `glbTestAppLogin` | GatewayLoadBalancer with `DeployGLBTestApp`: [how to sign in](#glb-test-app) to the test VM (`azureuser`, and whether it got the OPNsense password or a random one) |

## After deployment

1. Open the WebGUI URL from the outputs and accept the self-signed certificate warning.
2. Sign in as `root` with your `OpnSensePassword`.
3. Route traffic through the firewall: create a route table with `0.0.0.0/0` (or your prefixes), next hop type *Virtual appliance*, next hop address `trustedNextHopIP`, and associate it with your workload subnets.
4. Create the firewall rules you need. Only management and load balancer probe rules are preconfigured.
5. SSH is not exposed to the internet: use a VM in the trusted network (or the optional Windows VM), or add a firewall rule.

> [!IMPORTANT]
> If you kept the default password `opnsense`, change it right away. In Active-Active, change it on **both** firewalls and under **System › High Availability › Settings** on the Primary, so config sync keeps working.

If the custom password cannot be applied during installation, the script keeps `opnsense` for both the root account and the HA sync settings, so the pair keeps syncing, and logs a warning in the extension output.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `OSProvisioningTimedOut` | On first boot the FreeBSD image installs pending updates before it reports to Azure; an old image has too many. Use a current image (the template does). |
| `MarketplacePurchaseEligibilityFailed` or other image-terms errors | The FreeBSD terms are not accepted in the subscription. Keep `AcceptFreeBSDTerms=true` or [accept them manually](#prerequisites). |
| Authorization errors on `freebsd-terms-*` deployments | No subscription-scope rights. Set `AcceptFreeBSDTerms=false` and have the terms accepted by someone who has them. |
| Custom Script extension failed | The setup script stops on a failed download, a missing argument, a leftover placeholder or a failed bootstrap. Read its message (below). |
| Extension fails with `Checksum mismatch` | An upstream file changed at its pinned version (rare; GitHub regenerated an archive, or a tampered download). Open an [issue](https://github.com/dmauser/opnazure/issues); don't remove the check. |
| Extension fails with `No module named 'imp'` | The FreeBSD image ships Python 3.12 or newer, which the extension can't run on. See [Custom Script extension broken](#custom-script-extension-broken). |
| WebGUI not answering right after the deployment | The VM reboots into OPNsense about a minute after the deployment ends. Wait a few minutes. |

```bash
# Setup script output
az vm get-instance-view -g opnsense-rg -n <vm name> --query "instanceView.extensions[0].statuses[0].message" -o tsv

# Boot log (or use Serial Console in the portal)
az vm boot-diagnostics get-boot-log -g opnsense-rg -n <vm name>
```

### Custom Script extension broken

The template always deploys the `latest` version of the FreeBSD 15.1 image. If a new image version ships Python 3.12 or newer, the Custom Script extension fails before the setup script runs (`ModuleNotFoundError: No module named 'imp'`) and every deployment fails. The weekly deployment test then opens an issue labeled `weekly-test-failure` that says so; check the [issues](https://github.com/dmauser/opnazure/issues?q=label%3Aweekly-test-failure) first.

**Workaround: run the setup script by hand.** A failed deployment leaves the FreeBSD VMs in place, so you can install OPNsense on them over SSH:

1. Deploy as usual, adding `TempPassword='<a password you choose>'`. This is the password of the temporary `azureuser` account (normally random).
2. SSH to each FreeBSD VM as `azureuser` with that password. TwoNics: the firewall's public IP. Active-Active: the firewalls have no public IP of their own, so connect from a VM in the VNet (for example the Windows VM).
3. Run the script as root with the same arguments the extension would pass:

   ```sh
   URI=https://raw.githubusercontent.com/dmauser/opnazure/master/scripts/
   PW_B64=$(printf '%s' '<your OpnSensePassword>' | openssl base64 -A)
   fetch -q "${URI}configureopnsense.sh"
   # TwoNics. <trusted gateway> is the trusted subnet's first host, e.g. 10.0.1.1.
   # <windows subnet> is the Windows VM subnet prefix, or 1.1.1.1/32 without one.
   sudo sh configureopnsense.sh "$URI" "26.7" "2.15.0.1" "TwoNics" "<trusted gateway>" "<windows subnet>" "" "" "$PW_B64"
   ```

   For Active-Active, run it on the Secondary first with role `Secondary` (arguments 7 and 8 empty), then on the Primary with role `Primary`, the external load balancer's public IP as argument 7 and the Secondary's trusted NIC IP as argument 8.

   For GatewayLoadBalancer, use roles `GLB-Secondary` / `GLB-Primary`, the Secondary's trusted IP as argument 8 (Primary only), and append three arguments: the firewall's own trusted NIC IP, the Gateway LB frontend IP, and `1` to add the test app's firewall rules (`0` for none).

4. The VM reboots into OPNsense about a minute after the script ends.

**Maintainers:** pin the last working image version in `bicep/modules/VM/opnsense.bicep` (`version: 'latest'`; list versions with `az vm image list --publisher freebsd --offer freebsd-15_1 --sku 15_1-release-amd64-gen2-zfs --all`), or move to an image that still ships Python 3.11, until Microsoft fixes the extension.

### Known limitations

- **OPNsense 26.7 or later only.** opnsense-bootstrap only installs an OPNsense series on the FreeBSD major version it is built on. 26.7 is built on FreeBSD 15; 26.1 and older (FreeBSD 14) can't be deployed with current Azure images.
- **Custom Script extension 1.x.** FreeBSD only supports the legacy `CustomScriptForLinux` 1.x extension, which does not run on Python 3.12 or later. FreeBSD 15.1 ships Python 3.11, so this works today; a future image with a newer Python will break deployments until Microsoft updates the extension. The weekly test watches for this; see [Custom Script extension broken](#custom-script-extension-broken).
- The Azure Linux Agent is built from source (`WALinuxVersion`) because OPNsense does not ship it.

## Development

### Repository layout

| Path | Contents |
|---|---|
| [`bicep/`](bicep) | Source template (`main.bicep`), modules, parameters and the portal wizard (`uiFormDefinition.json`) |
| [`ARM/`](ARM) | Compiled template used by the Deploy to Azure button. **Generated by CI, don't edit** |
| [`scripts/`](scripts) | `configureopnsense.sh` and the OPNsense `config*.xml` templates, downloaded by the VM at install time |
| [`images/`](images) | Architecture diagrams (draw.io sources and PNGs) |
| [`.github/workflows/`](.github/workflows) | CI: Bicep build, deployment tests, release check |
| [`.claude/skills/`](.claude/skills) | Claude Code skills: `test-deployment`, `new-opnsense-release` |

Work on the `dev` branch and open pull requests into `master`. On push to `dev`, CI compiles `bicep/` into `ARM/`.

### Testing changes from a branch

The VM downloads its script and configuration files from `OpnScriptURI` (by default the `master` branch), not from the template. To test changes, push them and point `OpnScriptURI` at your branch:

```bash
az deployment group create -g opnsense-test -f bicep/main.bicep -p bicep/main.parameters.json \
  -p OpnScriptURI=https://raw.githubusercontent.com/dmauser/opnazure/<branch>/scripts/
```

Or run the [Deployment Checker](.github/workflows/deploymentChecker.yml) on the branch (`dev`, `master` or a pull request can sign in to Azure), which does this for every scenario.

### CI workflows

| Workflow | Runs | What it does | Status |
|---|---|---|---|
| [BicepBuild](.github/workflows/bicepBuild.yml) | Push to `dev` (`bicep/`) | Compiles Bicep into `ARM/` and commits it | [![BicepBuild](https://github.com/dmauser/opnazure/actions/workflows/bicepBuild.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/bicepBuild.yml) |
| [Weekly Deployment Test](.github/workflows/weeklyDeploymentTest.yml) | Tuesdays 23:00 UTC, `master` | Deploys all six combinations (TwoNics, Active-Active, GatewayLoadBalancer × new/existing VNet) from `ARM/main.json`, checks the root login on every firewall and that `opnsense` is rejected, checks the Gateway LB, deletes everything | [![Weekly Deployment Test](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml) |
| [Release Check](.github/workflows/releaseCheck.yml) | 1st of the month, `master` | Opens an issue when a newer OPNsense series or FreeBSD image is available | [![Release Check](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml) |
| [Deployment Checker](.github/workflows/deploymentChecker.yml) | Manual, any branch | Same tests as the weekly test, but deploys `bicep/main.bicep` with the scripts of the branch it runs on; pick a scenario and VNet mode or run all six | [![Deployment Checker](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker.yml) |

Both deployment tests run [`deployment-test.yml`](.github/workflows/deployment-test.yml) once per scenario and VNet mode (at most 4 at a time): deploy, wait for OPNsense, log in to every firewall with a random password, check that `opnsense` is rejected and the Gateway LB is set up, delete the resource group. Run the checker on a branch with `gh workflow run deploymentChecker.yml --ref <branch> -f scenario=all -f vnet=both`. All workflows sign in to Azure with **GitHub OIDC** (no stored password): repository secrets `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID` of an Entra app with federated credentials for this repository and Contributor on the test subscription.

## Changelog

### Dec-2026

- Firewall and outbound NAT rules ship in OPNsense's current rule format, so they are editable in **Firewall > Rules** from the start (no legacy rules to migrate).
- New **GatewayLoadBalancer** scenario: an OPNsense HA pair behind an Azure Gateway Load Balancer with the VXLAN tunnels, bridge and MTU preconfigured (ported from [azure-gateway-lb](https://github.com/dmauser/azure-gateway-lb)). It deploys a test app chained to the Gateway LB by default, with firewall rules for TCP 80 (`DeployGLBTestApp`), in its own VNet (`GLBTestAppVnetAddress`, default 10.100.0.0/16); the test VM uses the OPNsense password when it meets Azure's rules (output `glbTestAppLogin`).
- **OPNsense 26.7** is the default, installed on **FreeBSD 15.1** (publisher `freebsd`). Windows management VM updated to Windows 11 25H2.
- New `ManagementSourceIP` parameter restricts the WebGUI, SSH and the Windows VM's RDP to your IP.
- The opnsense-bootstrap script and the Azure Linux Agent source are pinned to tested versions and SHA-256 checked before they run.
- New options: **availability zones** for the OPNsense VMs (`UseAvailabilityZones`) and **Azure Spot VMs** for labs (`UseSpotInstances`); the portal's size picker recommends more sizes and hides the ones the FreeBSD image can't run on.
- New options: **OS disk type** (`OsDiskType`), **accelerated networking** (`EnableAcceleratedNetworking`, needs a 4+ vCPU size) and **tags** for all resources or per resource type (`Tags`, `TagsByResource`).
- Public IP choice (`PublicIPOption`): new, **existing** (`existingPublicIPId`), or for TwoNics **none**, with an optional [temporary public IP for the setup](#no-public-ip) that is detached afterwards (`setupOnly`). Without a public IP the WebGUI needs a jump box; the Windows management VM works as one.
- New outputs: `opnSenseWebGuiAccess` (how to reach the WebGUI in this deployment), `securityReminders`, `setupPublicIPDeleteCommand` and `firewallVmSize`.
- Redesigned portal wizard: Basics, Firewall, Add-ons, Networking, Advanced and Tags steps, a description of each scenario, and warnings for Spot, the default password, open management access and deployments without a public IP.
- Fixed: the OPNsense password (base64) was recorded in the deployment's parameters, readable by anyone with read access to the resource group. It is now passed as a secure parameter.
- New `OpnSensePassword` parameter sets the root password (and the HA sync password in Active-Active) at deployment time.
- The deployment can accept the FreeBSD image terms itself (`AcceptFreeBSDTerms`, on by default).
- Fixed: script arguments could shift when an optional value was empty, so TwoNics and the Active-Active Secondary always kept the default password.
- Fixed: the Custom Script extension's file download crashed on newer Python; the command now downloads and runs the script itself.
- The setup script fails the deployment on errors instead of reporting success.
- Random temporary provisioning password, boot diagnostics on all VMs, retired Basic public IP option removed.
- New outputs: public IP, WebGUI URL(s), next-hop IP.
- Active-Active firewalls get the same WAN/LAN dashboard as TwoNics.
- New architecture diagrams (draw.io, Azure and OPNsense icons), weekly deployment test, monthly release check, OIDC sign-in for CI.

<details>
<summary><b>Earlier releases</b></summary>

#### March-2026

- OPNsense 26.1 as default version.
- Azure Linux Agent updated to 2.15.0.1.
- Fixed issue [#69](https://github.com/dmauser/opnazure/issues/69): Cannot select existing VNet in the deployment wizard.
- Added WAN and LAN interfaces to the dashboard.

#### March-2025

- OPNsense 25.1 as default version.
- Azure Linux Agent to 2.12.0.4.

#### Aug-2024

- Updated FreeBSD to 14.1.
- Fixed a bug to deploy in an existing VNet.

#### July-2024

- Added [Serial Console](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-machines/windows/serial-console-overview#access-serial-console-for-virtual-machines-via-azure-portal) support.
- FRR plugin for OPNsense is now installed by default.

#### May-2024

- OPNsense 24.1 as default version.
- Fixed deployment issues.

#### Nov-2023

- Added support for OPNsense 23.7 (set as default version).
- Removed the single NIC scenario (due to lack of usage).
- Added a configurable option for the WAAgent version and changed the default to the latest version.
- Updated all Bicep API versions and fixed lint warnings.

#### Feb-2023

- Added support for OPNsense 23.1.
- Added support to select versions (22.7, 23.1).

#### October-2022

- Updated FreeBSD to 13.1, OPNsense to 22.7 and the Azure Linux Agent to 2.8.0.
- Updated the Python symbolic link to 3.9.

#### April-2022

- Updated to FreeBSD 13 and OPNsense 22.1.
- Added support for floating IPs in external load balancer rules, to allow port forwarding without asymmetric routing.
- Enabled session sync between firewalls.
- Added the external load balancer's IP as a virtual IP to support floating rules.
- Added an optional Windows management VM in a management network.
- New simplified deployment wizard, with a Bicep refactor to support it.

#### Nov-2021

- Added the Active-Active deployment option (Azure internal and external load balancers and OPNsense HA settings).
- Templates are now auto-generated under the `ARM` folder from the Bicep template using GitHub Actions.

</details>

## Feedback and contributions

Found a bug or have an idea? Open an [issue](https://github.com/dmauser/opnazure/issues). Pull requests are welcome: please target the `dev` branch.

## Credits

Thanks for direct feedback and contributions from Adam Torkar, Brian Wurzbacher, [Victor Santana](https://github.com/welasco), Brady Sondreal, and the many others shown as contributors to this repository.

## License

[MIT](LICENSE). OPNsense® is a registered trademark of Deciso B.V.; FreeBSD® is a registered trademark of The FreeBSD Foundation. This project is not affiliated with or endorsed by either.
