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

[Quick start](#quick-start) · [Architecture](#architecture) · [Parameters](#parameters) · [After deployment](#after-deployment) · [Troubleshooting](#troubleshooting) · [Development](#development) · [Changelog](#changelog) · [Hands-on labs](#hands-on-labs)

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

> [!TIP]
> New to OPNsense on Azure? The [azure-opnsense-labs](https://github.com/dmauser/azure-opnsense-labs) repository has step-by-step [hands-on labs](#hands-on-labs) built on this template.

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
| **Firewalls** | 1 | 2 (Primary and Secondary) with CARP, pfsync and XMLRPC config sync, or a [scale set](#scale-set) of 1-100 identical instances with config sync through Azure Storage | 2 (Primary and Secondary) with XMLRPC config sync |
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
- Can add a Windows 11 management VM in its own subnet, with its own public IP, optionally routed through the firewall (TwoNics and Active-Active only). See [Windows management VM](#windows-management-vm).

> [!WARNING]
> With the default `ManagementSourceIP` of `*`, the WebGUI and the optional Windows VM's RDP (TCP 3389, on its own public IP) are reachable from **any** source. Set `ManagementSourceIP` to your public IP (for example `203.0.113.10/32`) to restrict them.

<a id="windows-management-vm"></a>
**Windows management VM** (`DeployWindows`, TwoNics and Active-Active): `<VM name>-WinVM` gets its own public IP for RDP, so it works as an out-of-band jump box. The template also creates the route table `<VM name>-WinVM-RouteTable` with a `0.0.0.0/0` route to the firewall (TwoNics: the trusted NIC; Active-Active: the internal load balancer).

- **Default:** the route table is **not attached**. The VM reaches the internet through its own public IP, and RDP to it works from `ManagementSourceIP` (any source with `*`). To attach it later, run the command in the `windowsVmRouting` output (`az network vnet subnet update … --route-table`); with a new VNet, a redeploy of the template without the option detaches it again.
- **`WindowsVMRouteThroughFirewall=true`** (portal: *Route the Windows VM's internet traffic through the firewall*): the route table is attached to the Windows subnet, so the VM's internet traffic leaves through OPNsense. The rest of this list applies to that option.
- **RDP needs `ManagementSourceIP`.** The route table also gets a route `management` that sends traffic to `ManagementSourceIP` straight to the internet, so RDP to the VM's public IP works from that source. With the default `*` there is no such route: the RDP replies would go through the firewall, which drops them, so RDP to the public IP does not work. Then reach the VM through [Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-overview) (the Developer SKU is free and needs no subnet), an inbound DNAT through the firewalls, or redeploy with `ManagementSourceIP` set. Traffic from the VM to `ManagementSourceIP` bypasses the firewall.
- **Existing VNet:** the template attaches its route table to `existingWindowsSubnet` and keeps the subnet's other settings (prefix, NSG, delegations, service endpoints, NAT gateway). An NSG on that subnet must allow RDP from `ManagementSourceIP` too: the template only adds the rule to the VM's NIC NSG. Every VM in that subnet then sends its internet traffic to the firewall, so use a subnet of its own. A subnet that already has a route table keeps it: then add a `0.0.0.0/0` route to the `trustedNextHopIP` output yourself (the `windowsVmRouting` output says which case applies).

**Active-Active details:** OPNsense answers the load balancers' health probes (TCP 443), the external load balancer's public IP is configured as a virtual IP on the loopback interface for floating-IP rules, and the external load balancer has an example floating-IP rule for TCP 3389 plus an outbound SNAT rule for both firewalls. The firewalls NAT outbound traffic from the trusted subnet and the Windows VM subnet; for other subnets behind them (spokes), add a LAN pass rule, an outbound NAT rule (**Firewall › NAT › Source NAT**, interface WAN, translation *Interface address*) and a static route to the subnet through `LAN_GW` (**System › Routes › Configuration**).

<a id="inbound-dnat"></a>**Inbound DNAT with flow symmetry (Active-Active, optional):** set `InboundDNATTargetIP` to a server behind the firewalls (for example the Windows VM, which gets `10.0.2.4` in a new VNet) and each firewall forwards the example rule's TCP 3389 to it:

- **Destination NAT** on WAN: the external LB's public IP, TCP 3389 → `InboundDNATTargetIP`:3389. It passes the traffic itself and tags it `INBOUND_DNAT`.
- **Source NAT** on LAN, for traffic tagged `INBOUND_DNAT` only: to the firewall's own trusted address. This rule is always there (also without `InboundDNATTargetIP`) and matches nothing until a port forward sets the tag. The server replies to that firewall directly instead of through its UDR and the internal LB, which could hash the reply to the other firewall. Azure doesn't keep flows symmetric across an external and an internal load balancer ([HA ports](https://learn.microsoft.com/azure/load-balancer/load-balancer-ha-ports-overview#flow-symmetry)); this way it doesn't depend on pfsync, so it also holds with more than two firewalls.
- The server sees the firewall's trusted IP as the source, not the client's. Traffic that comes in through the internal LB (spokes, on-premises) isn't tagged, so it keeps its source IP: an internal LB with HA ports and one backend pool keeps both directions of a flow on the same firewall.
- With `ManagementSourceIP` set, the Windows VM's NSG only allows RDP from that IP; the DNAT traffic arrives from a firewall's trusted IP, so allow the trusted subnet too.
- **Static route** to `InboundDNATTargetIP`/32 through the trusted subnet gateway (`LAN_GW`). Without it the firewall sends the forwarded traffic out its untrusted NIC (its default route), the Azure network still delivers it, but the LAN Source NAT rule never applies.
- To publish other services, add a rule like the example in **Firewall › NAT › Destination NAT** with the tag `INBOUND_DNAT` (the Source NAT rule then covers it), add a route to the server's subnet in **System › Routes › Configuration** unless one exists, and add a floating-IP rule for the port on the external load balancer.

<a id="scale-set"></a>**Active-Active as a scale set (optional, `UseScaleSet`):** instead of the Primary/Secondary pair, the firewalls are a [Flexible virtual machine scale set](https://learn.microsoft.com/azure/virtual-machine-scale-sets/virtual-machine-scale-sets-orchestration-modes) of `ScaleSetInstanceCount` identical instances (default 2) behind the same two load balancers.

- **No CARP, pfsync or HA sync**: those pair one firewall with one peer. Flows stay symmetric without shared state: the internal load balancer sends both directions of an internal flow to the same instance, and for inbound internet traffic the [inbound DNAT](#inbound-dnat) SNATs to the instance's own trusted address. Publish services with that pattern (DNAT plus LAN SNAT): plain floating-IP forwarding without SNAT breaks when the internal LB hashes the reply to another instance.
- **Config sync** through Azure Storage: the template creates a storage account (`opncfg…`, blob versioning on) with a private container `opnsense-config`. Each instance gets a SAS token for that container (read, create, write; `ConfigSyncSasExpiry`, default 5 years) and runs `/usr/local/opnazure/configsync.sh`. The first instance uploads its config as `config.xml`, every later one (including instances added by scaling out) downloads it, and a change saved on any instance is uploaded and applied on the others within about a minute. Only the system hostname stays per instance. Make changes on **one instance at a time**: when two instances upload at once, the later one's change is dropped. To roll back, promote an earlier blob version in the portal; the instances apply it at the next check. Log: `/var/log/opnazure-configsync.log`; state: `sh /usr/local/opnazure/configsync.sh status`.
- **WebGUI:** an inbound NAT rule V2 maps one port per instance from `https://<public IP>:50443` (50443-50542, so at most 100 instances). The rule's *Port mapping* in the portal, or `az network lb inbound-nat-rule show`, shows which port is which instance.
- **Scaling:** redeploy with another `ScaleSetInstanceCount` (or `az vmss scale`). A new instance installs OPNsense on first boot (about 10 minutes, like the VMs) and downloads the shared config during that install, so it boots with it (only the first deployment's instances start from the template); it gets traffic once its health probe answers. Scaling in removes instances without affecting the others' flows.
- With `UseAvailabilityZones`, Azure spreads the instances over zones 1-3 (`PrimaryZone`/`SecondaryZone` are ignored).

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
- **Outbound from your application.** A VM behind a Standard public load balancer and without a public IP has no internet access unless that load balancer has an outbound rule (or SNAT on its load balancing rule) on the frontend chained to the Gateway LB. With one, outbound traffic leaves through the chained frontend and is inspected too: it arrives on **glbint**, so OPNsense needs a glbint pass rule for it, as inbound needs glbext. The [test app](#glb-test-app) includes such an outbound rule.

<a id="glb-test-app"></a>**GatewayLoadBalancer test app** (`DeployGLBTestApp`, on by default; the portal checkbox *Deploy a test application chained to the Gateway Load Balancer*): a ready-made consumer that shows traffic passing through the firewalls.

- **What it deploys**, in the same resource group: VNet `OPNsense-GLB-TestApp-VNET` (address space `GLBTestAppVnetAddress`, default `10.100.0.0/16`; the app subnet is its first /24, or the whole VNet when it is a /24 or smaller. It is not peered, so it can't clash with your networks), an NSG that allows only TCP 80 from the internet, Ubuntu 24.04 VM `OPNsense-GLB-TestApp-VM` (`Standard_B1s`, no public IP, no SSH exposed) running a small web page, and Standard public load balancer `OPNsense-GLB-TestApp-LB` whose frontend is **chained to the Gateway LB**.
- **Firewall rules it adds** on both firewalls: *GLB test app: allow HTTP from the internet (glbext)* (pass TCP 80 in on glbext) and *GLB test app: allow traffic from the application side (glbint)* (pass any in on glbint). Without the test app they are not created, and the firewalls start with default deny.
- **Try it:** open the `glbTestAppUrl` output (`http://<test app public IP>/`). The page says which VM served it; each request went through one of the firewalls in VXLAN. To see the packets, run *Interfaces › Diagnostics › Packet Capture* on `vxlan1` and `vxlan0`: each request shows up on vxlan1 (glbext), then vxlan0 (glbint).
- **Remove it later:** delete the two rules on the Primary and synchronize (the firewalls go back to default deny), then delete the `OPNsense-GLB-TestApp-*` resources. Deleting the test app's load balancer first is the clean way: it removes the chain.
- **Sign in to the test VM:** user `azureuser`, password = your `OpnSensePassword` when Azure accepts it as a Linux password (at least 3 of: lowercase, uppercase, digit, special character). With the default `opnsense`, or another password that doesn't qualify, the VM gets a random password instead and the deployment still succeeds; the `glbTestAppLogin` output says which one it got. The VM has no public IP and its NSG allows only TCP 80, so sign in through:
  - **Serial Console** (no extra resources): portal › `OPNsense-GLB-TestApp-VM` › *Help* › *Serial console*, or `az serial-console connect -g <rg> -n OPNsense-GLB-TestApp-VM` (needs the `serial-console` CLI extension). Boot diagnostics is already enabled.
  - **Azure Bastion**: add an `AzureBastionSubnet` (/26 or larger) to `OPNsense-GLB-TestApp-VNET` and deploy Bastion there; with a VNet of /24 or smaller there is no room, so pick a larger `GLBTestAppVnetAddress`.
  - **Run Command**, to run a command without signing in: `az vm run-command invoke -g <rg> -n OPNsense-GLB-TestApp-VM --command-id RunShellScript --scripts "systemctl status testapp"`.
  - To set or reset the password: `az vm user update -g <rg> -n OPNsense-GLB-TestApp-VM -u azureuser -p <new password>`.
  
  The VM reaches the internet through an outbound rule on its load balancer, from the test app's public IP. That traffic goes through the firewalls too (in on glbint, allowed by the glbint rule), so `apt` works while that rule is in place.
- **Its address space:** set *Test application VNet address space* in the portal (shown under the checkbox), or pass `GLBTestAppVnetAddress=<CIDR>` (/8 to /29). The firewall rules don't depend on it.
- **Opt out:** uncheck the box in the portal, or pass `DeployGLBTestApp=false`. The firewall pair is deployed alone, with no rules, ready for your own application.

<a id="no-public-ip"></a>

<a id="resource-names"></a>
### Resource names and tags

Every resource name starts with the firewall VM name (`virtualMachineName`, `OPNsense` by default in the portal), so several deployments can share a resource group. With `OPNsense`:

| Resource | Name |
|---|---|
| Firewall VMs | `OPNsense` (TwoNics), `OPNsense-Primary` / `OPNsense-Secondary` (HA pairs) |
| Firewall NICs | `<VM>-Untrusted-NIC`, `<VM>-Trusted-NIC` |
| Firewall NSG and public IP | `OPNsense-NSG`, `OPNsense-PublicIP` (`OPNsense-SetupPublicIP` with `setupOnly`) |
| Load balancers | `OPNsense-External-LB`, `OPNsense-Internal-LB` (Active-Active), `OPNsense-Gateway-LB` (GatewayLoadBalancer) |
| Windows management VM | `OPNsense-WinVM` (computer name `win11-mgmt`), with `-NIC`, `-NSG`, `-PublicIP`, and the route table `OPNsense-WinVM-RouteTable` |
| GatewayLoadBalancer test app | `OPNsense-GLB-TestApp-VNET`, `-VM` (host name `glb-testapp-vm`), `-LB`, `-NSG`, `-PublicIP`, `-NIC` |
| VNet | `OPN-VNET` (`virtualNetworkName`), with `Untrusted-Subnet`, `Trusted-Subnet` and `Windows-VM-Subnet` |

Inside the load balancers: the backend pools are `OPNsense`, the health probes `HTTPS` (TCP 443), the WebGUI NAT rules `Primary-WebGUI` (50443) and `Secondary-WebGUI` (50444), the outbound rule `Outbound-OPNsense`, the HA-ports rules `HA-Ports-Rule`, and the external LB's example floating-IP rule `Example-FloatingIP-TCP3389`.

Every resource is tagged `deployedBy: opnazure` and `scenario: <TwoNics | Active-Active | GatewayLoadBalancer>`, so `az resource list --tag deployedBy=opnazure` finds them. `Tags` and the portal's Tags step add your own tags, and can override these two.

### Firewall without a public IP (TwoNics)

The setup downloads OPNsense and its packages from the internet, so the firewall needs outbound internet access while it is installed. Two options leave it without a public IP afterwards:

| `PublicIPOption` | During setup | After deployment |
|---|---|---|
| `setupOnly` (wizard: *None* + *Temporary public IP*, recommended) | A public IP (`<virtualMachineName>-SetupPublicIP`) on the untrusted NIC | Detached from the firewall. It stays in the resource group, and is billed, until you delete it: run the command in the `setupPublicIPDeleteCommand` output |
| `none` (wizard: *None* + *I provide outbound access*) | No public IP: the untrusted subnet must already reach the internet (a NAT gateway, or a route to a firewall that allows it), or the setup cannot download OPNsense and the deployment fails | No public IP |

> [!IMPORTANT]
> **You need a jump box.** Without a public IP the WebGUI and SSH are reachable only from inside the VNet (or a peered one), at the untrusted NIC's private IP: the deployment output `opnSenseWebGuiAccess` (portal: the deployment's **Outputs**) gives the address to open. Use a VM there, reached through [Azure Bastion](https://learn.microsoft.com/azure/bastion/bastion-overview), a VPN or its own public IP. The Windows management VM add-on (`DeployWindows`) works as one: RDP to its public IP (with `WindowsVMRouteThroughFirewall`, only from `ManagementSourceIP`: see [Windows management VM](#windows-management-vm)), then open the address from `opnSenseWebGuiAccess`.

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
| `virtualMachineName` | *(required)* | Firewall VM name. Active-Active and GatewayLoadBalancer append `-Primary` and `-Secondary`; a scale set is `<name>-VMSS`, its instances `<name>-VMSS_<id>` |
| `virtualMachineSize` | `Standard_B2s` | Any x64 size with Generation 2 support and 2 NICs (every current x64 size qualifies); the portal hides ARM64 and Generation 1-only sizes. B-series for labs, D-series (for example `Standard_D2as_v5`, `Standard_D4as_v5`) for steady throughput. See [Sizing, zones and Spot](#sizing-zones-and-spot) |
| `UseAvailabilityZones` | `false` | Put the OPNsense VMs in [availability zones](#sizing-zones-and-spot): TwoNics zone 1; HA pairs Primary zone 1, Secondary zone 2. The OPNsense public IP becomes zone-redundant |
| `OsDiskType` | `Premium_LRS` | OPNsense OS disk: `Premium_LRS`, `StandardSSD_LRS` or `Standard_LRS`. Premium needs a size with premium storage (an `s` in the name) |
| `EnableAcceleratedNetworking` | `false` | Accelerated networking (SR-IOV) on both OPNsense NICs. Needs a size with **4 or more vCPUs** that supports it (for example `Standard_D4as_v5`): 2 vCPU sizes allow it on only one NIC, so the deployment fails, and B-series v1 doesn't support it. On MANA hosts (Intel v6 sizes such as `Standard_D4s_v6`) the firewall uses Azure's synthetic interface instead: see [Known limitations](#known-limitations) |
| `PublicIPOption` | `new` | OPNsense public IP: `new`, `existing` (set `existingPublicIPId`: Standard, static, unused, same region), or for TwoNics only `setupOnly` (a public IP for the setup, detached afterwards) or `none` (you provide outbound access). Without a public IP you need a **jump box** to reach the WebGUI: see [Firewall without a public IP](#no-public-ip) |
| `PublicIPName`, `existingPublicIPId` | | Name of a new public IP (default `<virtualMachineName>-PublicIP`), or the resource ID of an existing one |
| `Tags`, `TagsByResource` | `{}` | Tags for every resource the template creates; `TagsByResource` (what the portal's *Tags* step sends) sets them per resource type and wins over `Tags` |
| `UseSpotInstances` | `false` | Deploy the OPNsense VMs as [Azure Spot VMs](#sizing-zones-and-spot) (labs and tests only: they can be evicted). A B-series size is replaced by `Standard_D2as_v5` |
| `OpnSensePassword` | `opnsense` | Root password for the WebGUI and SSH (8–72 characters). In Active-Active and GatewayLoadBalancer it is also the HA sync password, and the [GLB test VM](#glb-test-app)'s `azureuser` password when it has 3 of lowercase, uppercase, digit and special character. Secure: not recorded in the deployment's parameters |
| `ManagementSourceIP` | `*` | Public IP or CIDR allowed to reach the WebGUI (TCP 443) and SSH (TCP 22) from the internet, and RDP to the Windows VM. `*` allows any source. With `WindowsVMRouteThroughFirewall`, traffic from the Windows VM to it is routed straight to the internet so that RDP works ([why](#windows-management-vm)); with `*` RDP to the Windows VM's public IP then does not work. If you publish your own service on TCP 443 or 22 through the firewall, keep `*` or add an NSG rule for it |
| `UseScaleSet` | `false` | Active-Active only: deploy the firewalls as a Flexible scale set with config sync instead of the Primary/Secondary pair. See [scale set](#scale-set) |
| `ScaleSetInstanceCount` | `2` | `UseScaleSet` only: number of instances (1-100) |
| `ConfigSyncSasExpiry` | 5 years from the deployment | `UseScaleSet` only: expiry of the instances' SAS token for the config-sync blob (ISO 8601). Redeploy before it expires |
| `InboundDNATTargetIP` | | Active-Active only: private IP of a server behind the firewalls for the example [inbound DNAT](#inbound-dnat) of the external LB's TCP 3389, SNATed to the firewall's trusted address for flow symmetry. Empty = no DNAT rule |
| `OpnVersion` | `26.7` | OPNsense series to install. Must be 26.7 or later ([why](#known-limitations)) |
| `AcceptFreeBSDTerms` | `true` | Accept the FreeBSD image terms during deployment (needs subscription-scope rights) |
| `existingvirtualNetwork` | `new` | `new` or `existing` |
| `virtualNetworkName`, `VNETAddress`, `UntrustedSubnetCIDR`, `TrustedSubnetCIDR` | `OPN-VNET`, `10.0.0.0/16`, `10.0.0.0/24`, `10.0.1.0/24` | New VNet settings |
| `existingUntrustedSubnetName`, `existingTrustedSubnetName` | | Subnet names when using an existing VNet |
| `DeployWindows` | `false` | Deploy the optional Windows 11 management VM (ignored with GatewayLoadBalancer) |
| `WindowsVMRouteThroughFirewall` | `false` | `DeployWindows`: attach the Windows VM's route table to its subnet, so its internet traffic goes through the firewall. RDP to its public IP then works only from `ManagementSourceIP` ([details](#windows-management-vm)) |
| `DeployGLBTestApp` | `true` | GatewayLoadBalancer only: deploy the [test app](#glb-test-app) chained to the Gateway LB and add firewall rules that let TCP 80 reach it. `false` = firewall pair only, default deny |
| `GLBTestAppVnetAddress` | `10.100.0.0/16` | GatewayLoadBalancer with `DeployGLBTestApp`: test app VNet address space (/8 to /29); the app subnet is its first /24, or the whole VNet when smaller |
| `WinUsername`, `WinPassword` | | Windows VM admin credentials (required when `DeployWindows` is `true`) |
| `DeployWindowsSubnet` | `10.0.2.0/24` | Windows VM subnet prefix (new VNet) |
| `existingWindowsSubnet` | | Windows VM subnet name (existing VNet). With `WindowsVMRouteThroughFirewall` the deployment attaches its route table to this subnet unless it already has one |
| `OpnScriptURI` | `master` branch `scripts/` URL | Where the VM downloads the setup script and config files. Must end with `/` |
| `OpnConfigURI` | | Where the VM downloads the config XML templates instead (`config.xml` for TwoNics, `config-active-active-primary.xml`/`-secondary.xml`, the GLB ones). Use it to ship your own OPNsense config, for example extra static routes or IPsec, while keeping this template's setup script. The files keep the placeholders and the default root password hash of the ones in `scripts/`. Empty = `OpnScriptURI` |
| `WALinuxVersion` | `2.15.0.1` | Azure Linux Agent version installed on OPNsense. Versions without a pinned checksum in the script install unverified, with a warning in the log |
| `EnableRunCommand` | `true` | Set up [Azure Run Command](#run-command) on the firewalls: turns on FreeBSD's Linux binary compatibility (the Run Command extension is a Linux program) and adds two GNU-compatible wrappers (`date`, `readlink`) for the agent. `false` = no Linux compatibility layer on the firewall; the VM agent still runs and reports *Ready* |

**Outputs**

| Output | Description |
|---|---|
| `publicIPAddress` | Public IP of the firewall (TwoNics) or of the external load balancer (Active-Active, GatewayLoadBalancer) |
| `opnSenseWebGuiUrls` | WebGUI URL(s) |
| `opnSenseWebGuiAccess` | How to open the WebGUI, in one sentence (with no public IP: the private address to open from a jump box) |
| `securityReminders` | What still needs securing: the default `opnsense` password, or a WebGUI open to the internet (`ManagementSourceIP=*`). Empty when there is nothing |
| `setupPublicIPDeleteCommand` | `PublicIPOption=setupOnly`: command that deletes the detached setup public IP |
| `trustedNextHopIP` | IP to use as next hop in your route tables (empty for GatewayLoadBalancer) |
| `windowsVmRouting` | `DeployWindows`: whether the Windows VM goes through the firewall or its own public IP, whether RDP to its public IP works, and the command to attach the route table by hand |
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

### Run Command

The Azure VM agent keeps running under OPNsense, so the VMs report *Ready* and you can run shell commands on a firewall as root without signing in or opening SSH, from the CLI or the portal (**Operations › Run command › RunShellScript**). This needs `EnableRunCommand=true` (the default):

```bash
az vm run-command invoke -g opnsense-rg -n <vm name> --command-id RunShellScript --scripts "opnsense-version"
```

- Expect about 30 to 60 seconds per command; one command at a time per VM (a second one fails with `Conflict`).
- Commands run as root, with OPNsense's tools available (`configctl`, `pfctl`, `opnsense-version`). Use it for diagnostics or recovery, for example `configctl webgui restart`, or a packet capture with `tcpdump -c 20 -ni hn1`.
- Anyone with `Microsoft.Compute/virtualMachines/runCommand/action` on the VM (for example *Virtual Machine Contributor*) can run commands as root on the firewall. Restrict that role like SSH access.
- Only Run Command is tested. Other VM extensions are not supported on OPNsense; in particular the Custom Script extension can't run again after the setup (OPNsense's Python is too new for it).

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
| VM agent *Not Ready* or "VM Agent is unresponsive" | Normal for the first minutes after the reboot into OPNsense. If it stays that way, the firewall was deployed with an older template; Run Command and extensions don't work on it. Check the agent on the console with `configctl waagent status`. |
| `az vm run-command` fails with `Exec format error` (exit 126) | The firewall was deployed with `EnableRunCommand=false` (or an older template), so it can't run the Linux Run Command extension. Redeploy with `EnableRunCommand=true`. |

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

   To skip the [Run Command](#run-command) setup (`EnableRunCommand=false`), append `0` as argument 14. For the Active-Active inbound DNAT example (`InboundDNATTargetIP`), pass the target IP as argument 15, with argument 14 (`1` or `0`) before it. Pass empty arguments (`""`) for any of 10 to 13 you don't use.

4. The VM reboots into OPNsense about a minute after the script ends.

**Maintainers:** pin the last working image version in `bicep/modules/VM/opnsense.bicep` (`version: 'latest'`; list versions with `az vm image list --publisher freebsd --offer freebsd-15_1 --sku 15_1-release-amd64-gen2-zfs --all`), or move to an image that still ships Python 3.11, until Microsoft fixes the extension.

### Known limitations

- **OPNsense 26.7 or later only.** opnsense-bootstrap only installs an OPNsense series on the FreeBSD major version it is built on. 26.7 is built on FreeBSD 15; 26.1 and older (FreeBSD 14) can't be deployed with current Azure images.
- **Custom Script extension 1.x.** FreeBSD only supports the legacy `CustomScriptForLinux` 1.x extension, which does not run on Python 3.12 or later. FreeBSD 15.1 ships Python 3.11, so this works today; a future image with a newer Python will break deployments until Microsoft updates the extension. The weekly test watches for this; see [Custom Script extension broken](#custom-script-extension-broken).
- The Azure Linux Agent is built from source (`WALinuxVersion`) because OPNsense does not ship it.
- Run Command is the only VM extension that works after the setup, and only with `EnableRunCommand=true`. See [Run Command](#run-command).
- **No MANA acceleration yet.** Some Azure hosts use the Microsoft Azure Network Adapter ([MANA](https://learn.microsoft.com/azure/virtual-network/accelerated-networking-mana-overview)): always for Intel v6 sizes such as `Standard_D4s_v6`, and depending on the host for other sizes such as Intel v5. On those hosts, FreeBSD's MANA driver crashes OPNsense 26.7.9 and later at every boot ([opnsense/src#375](https://github.com/opnsense/src/issues/375), tracked in [#122](https://github.com/dmauser/opnazure/issues/122)). New deployments keep that driver from loading (`devmatch_blocklist="if_mana"` in `/etc/rc.conf`). On a MANA host the firewall then works through Azure's synthetic network interface, which Azure serves at near line rate. Mellanox hosts (for example AMD sizes such as `Standard_D4as_v5` and `Standard_D4as_v6`) use full accelerated networking.

  **Firewalls deployed before 2026-12-22** don't have that setting. They boot-loop on a MANA host after updating to OPNsense 26.7.9 or later, even with accelerated networking turned off. Before you update, keep the driver from attaching in either of these ways, then reboot:
  - **Shell** (console or SSH, option 8): `sysrc devmatch_blocklist+=" if_mana"`. This is the same setting new deployments get, and it's tested on OPNsense.
  - **WebGUI:** **System > Settings > Tunables**, add `hint.mana.0.disabled` with value `1`. This is tested on FreeBSD 15.1 but not yet on OPNsense.

  A firewall that is already boot-looping can be recovered in either of these ways (not tested here):
  - Stop (deallocate) and start the VM until Azure places it on a Mellanox host, then apply the setting.
  - From the [serial console](https://learn.microsoft.com/troubleshoot/azure/virtual-machines/serial-console-overview), choose **Escape to loader prompt** in the boot menu, enter `set hint.mana.0.disabled=1`, then `boot`, then apply the setting.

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
| [Weekly Deployment Test](.github/workflows/weeklyDeploymentTest.yml) | Tuesdays 23:00 UTC, `master` | Deploys all six combinations (TwoNics, Active-Active, GatewayLoadBalancer × new/existing VNet) from `ARM/main.json`, checks the root login on every firewall and that `opnsense` is rejected, checks the VM agent and Run Command on every firewall, checks the Gateway LB, deletes everything | [![Weekly Deployment Test](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/weeklyDeploymentTest.yml) |
| [Release Check](.github/workflows/releaseCheck.yml) | 1st of the month, `master` | Opens an issue when a newer OPNsense series or FreeBSD image is available | [![Release Check](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml/badge.svg?branch=master)](https://github.com/dmauser/opnazure/actions/workflows/releaseCheck.yml) |
| [Deployment Checker](.github/workflows/deploymentChecker.yml) | Manual, any branch | Same tests as the weekly test, but deploys `bicep/main.bicep` with the scripts of the branch it runs on; pick a scenario and VNet mode or run all six, and whether to test with `EnableRunCommand` (default) or without | [![Deployment Checker](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker.yml/badge.svg?branch=dev)](https://github.com/dmauser/opnazure/actions/workflows/deploymentChecker.yml) |

Both deployment tests run [`deployment-test.yml`](.github/workflows/deployment-test.yml) once per scenario and VNet mode (at most 4 at a time): deploy, wait for OPNsense, log in to every firewall with a random password, check that `opnsense` is rejected, check that every firewall's VM agent is *Ready* and (with `EnableRunCommand`) that `az vm run-command` returns `opnsense-version`, check the Gateway LB is set up, delete the resource group. Templates without `EnableRunCommand` (an `ARM/main.json` not yet regenerated) skip the agent and Run Command check. Run the checker on a branch with `gh workflow run deploymentChecker.yml --ref <branch> -f scenario=all -f vnet=both` (add `-f run-command=false` to test without Run Command). All workflows sign in to Azure with **GitHub OIDC** (no stored password): repository secrets `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID` of an Entra app with federated credentials for this repository and Contributor on the test subscription.

## Changelog

What changed in each release: [CHANGELOG.md](CHANGELOG.md). Latest: **2026.12** (OPNsense 26.7 on FreeBSD 15.1, the GatewayLoadBalancer scenario, availability zones, Spot, public IP choices, Azure Run Command, a redesigned portal wizard, resource names and tags that identify each deployment, an option to route the Windows management VM through the firewall, an Active-Active inbound DNAT example with flow symmetry, and fixes for boot loops on MANA hosts and Active-Active outbound NAT).

## Hands-on labs

[azure-opnsense-labs](https://github.com/dmauser/azure-opnsense-labs) is a set of guided, learn-by-doing labs that deploy OPNsense with this template and walk through real Azure networking scenarios, for example:

- an active/active Azure VPN Gateway with BGP to an OPNsense branch over IPsec;
- WireGuard remote access to Azure;
- an OPNsense pair behind an internal load balancer.

Each lab has scripts, a checkpoint after every step, troubleshooting tips and a cleanup script. See its [lab catalog](https://github.com/dmauser/azure-opnsense-labs#readme) for the full list, including OPNsense labs in other repositories.

## Feedback and contributions

Found a bug or have an idea? Open an [issue](https://github.com/dmauser/opnazure/issues). Pull requests are welcome: please target the `dev` branch.

## Credits

Thanks for direct feedback and contributions from Adam Torkar, Brian Wurzbacher, [Victor Santana](https://github.com/welasco), Brady Sondreal, and the many others shown as contributors to this repository.

## License

[MIT](LICENSE). OPNsense® is a registered trademark of Deciso B.V.; FreeBSD® is a registered trademark of The FreeBSD Foundation. This project is not affiliated with or endorsed by either.
