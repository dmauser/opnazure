# Changelog

All notable changes to **opnazure** (OPNsense on Azure) are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Releases are named by year and month (`YYYY.MM`) and dated by when they reached the `master` branch, which is what the **Deploy to Azure** button uses.

---

## [Unreleased]

### Added

- **Inbound DNAT example with flow symmetry** (Active-Active, `InboundDNATTargetIP`; portal: *Inbound DNAT example target* under Networking). Each firewall forwards the external load balancer's TCP 3389 rule to the given server and SNATs that traffic to its own trusted address, so replies return to the firewall that took the flow without relying on pfsync. The SNAT rule covers any port forward tagged `INBOUND_DNAT`, so publishing another service only takes a tagged Destination NAT rule. Traffic through the internal load balancer is not SNATed. See [Inbound DNAT](README.md#inbound-dnat).
- **Active-Active as a scale set** (`UseScaleSet`, `ScaleSetInstanceCount`; portal: *Deploy as a scale set* under Firewall). The firewalls become a Flexible virtual machine scale set of 1-100 identical instances behind the same load balancers, with no CARP/pfsync; a storage account the template creates keeps their configuration in step (a change saved on one instance reaches the others within about a minute, and a new instance downloads the shared configuration while it installs, so it boots with it). WebGUI on `https://<public IP>:50443` and up, one port per instance. See [scale set](README.md#scale-set).
- Deployment Checker: scenario `Active-Active-ScaleSet`.

## [2026.12] - 2026-12-22

OPNsense 26.7 on FreeBSD 15.1, a third scenario behind an Azure Gateway Load Balancer, and a redesigned portal wizard with many more deployment choices.

### Added

- **GatewayLoadBalancer scenario.** An OPNsense HA pair behind an Azure Gateway Load Balancer, with the VXLAN tunnels, bridge and MTU preconfigured (ported from [azure-gateway-lb](https://github.com/dmauser/azure-gateway-lb)).
  - By default it deploys a test app chained to the Gateway LB, with firewall rules for TCP 80 (`DeployGLBTestApp`).
  - The test app gets its own VNet (`GLBTestAppVnetAddress`, default 10.100.0.0/16).
  - The test VM uses the OPNsense password when it meets Azure's rules (output `glbTestAppLogin`).
- **`OpnSensePassword`** sets the root password at deployment time. In Active-Active it is also the HA sync password.
- **`ManagementSourceIP`** restricts the WebGUI, SSH and the Windows VM's RDP to your IP.
- **FreeBSD terms acceptance.** The deployment accepts the FreeBSD image terms itself (`AcceptFreeBSDTerms`, on by default).
- **Availability zones** for the OPNsense VMs (`UseAvailabilityZones`). Pick the zones with `PrimaryZone` and `SecondaryZone` (defaults 1 and 2; zone pickers in the portal), for example when a zone has no capacity for the size (`ZonalAllocationFailed`).
- **Azure Spot VMs** for labs (`UseSpotInstances`).
- **More VM options:** OS disk type (`OsDiskType`), accelerated networking (`EnableAcceleratedNetworking`, needs a 4+ vCPU size), and tags for all resources or per resource type (`Tags`, `TagsByResource`).
- **Public IP choice** (`PublicIPOption`): new or existing (`existingPublicIPId`). For TwoNics it can also be none, optionally with a [temporary public IP for the setup](README.md#no-public-ip) that is detached afterwards (`setupOnly`).
  - Without a public IP the WebGUI needs a jump box. The Windows management VM works as one.
- **Outputs:** public IP, WebGUI URL(s), next-hop IP, and four more:
  - `opnSenseWebGuiAccess`, which says how to reach the WebGUI in this deployment;
  - `securityReminders`;
  - `setupPublicIPDeleteCommand`;
  - `firewallVmSize`.
- **Boot diagnostics** on all VMs.
- New architecture diagrams (draw.io, with Azure and OPNsense icons).
- **CI:** weekly deployment test of every scenario, monthly OPNsense and FreeBSD release check, and OIDC sign-in.
- **Azure Run Command** on the firewalls (`EnableRunCommand`, on by default, also in the portal wizard): `az vm run-command invoke … --command-id RunShellScript` and the portal's Run command blade run shell commands as root without signing in. It turns on FreeBSD's Linux binary compatibility, which the Linux Run Command extension needs. See [Run Command](README.md#run-command).
- **`OpnConfigURI`**: the base URI the setup script downloads the config XML templates from (`config.xml`, `config-active-active-*.xml`, the GLB ones). Labs can ship their own configuration without forking the script. Empty (default) = `OpnScriptURI`, so existing deployments are unchanged.
- **Hands-on labs:** the README links the [azure-opnsense-labs](https://github.com/dmauser/azure-opnsense-labs) step-by-step labs.
- **CI:** the deployment tests check that every firewall's VM agent is *Ready* and that `az vm run-command` returns `opnsense-version`. The Deployment Checker has a `run-command` input to test without it.
- **Default tags** on every resource the template creates: `deployedBy: opnazure` and `scenario` (`TwoNics`, `Active-Active` or `GatewayLoadBalancer`). Find them with `az resource list --tag deployedBy=opnazure`. Your own `Tags` can override them.
- **`WindowsVMRouteThroughFirewall`** (off by default; portal checkbox in the Windows management VM add-on): attaches the Windows VM's route table to its subnet, so its internet traffic goes through the firewall.
  - **Existing VNet:** the deployment then changes `existingWindowsSubnet`: it attaches the route table and keeps the subnet's other settings. A subnet that already has a route table keeps it.
  - **RDP:** with `ManagementSourceIP` set, a route sends traffic to it straight to the internet so RDP to the VM's public IP works from there. With `*`, RDP to the public IP does not work (the replies would go through the firewall): use Azure Bastion or an inbound DNAT through the firewalls.

### Changed

- **OPNsense 26.7** is the default, installed on **FreeBSD 15.1** (publisher `freebsd`). The Windows management VM moves to Windows 11 25H2.
- **Firewall rules in the current format.** Firewall and outbound NAT rules ship in OPNsense's current rule format, so they are editable in **Firewall > Rules** from the start, with no legacy rules to migrate.
- **Portal wizard redesigned:**
  - steps: Basics, Firewall, Add-ons, Networking, Advanced and Tags;
  - a description of each scenario;
  - warnings for Spot, the default password, open management access and deployments without a public IP.
- **VM sizes.** The portal's size picker recommends more sizes and hides the ones the FreeBSD image can't run on.
- **Pinned downloads.** The opnsense-bootstrap script and the Azure Linux Agent source are pinned to tested versions and SHA-256 checked before they run.
- **Fails loudly.** The setup script fails the deployment on errors instead of reporting success.
- Active-Active firewalls get the same WAN/LAN dashboard as TwoNics.
- The temporary provisioning password is random.
- **Resource names start with the firewall VM name**, so several deployments can share a resource group (see [Resource names and tags](README.md#resource-names)). With the default `OPNsense`:
  - load balancers: `External-LoadBalance` → `OPNsense-External-LB`, `Internal-LoadBalance` → `OPNsense-Internal-LB`, `Gateway-LoadBalance` → `OPNsense-Gateway-LB`;
  - Windows management VM: `VM-Win11Client` → `OPNsense-WinVM` (computer name `win11-mgmt`), route table `winvmroutetable` → `OPNsense-WinVM-RouteTable`;
  - GatewayLoadBalancer test app: `GLB-TestApp-*` → `OPNsense-GLB-TestApp-*` (host name `glb-testapp-vm`), its load balancer `-LoadBalance` → `-LB`.
- **Load balancer parts renamed:** the WebGUI NAT rules `primary-nva-mgmt` / `scondary-nva-mgmt` → `Primary-WebGUI` / `Secondary-WebGUI`, the example rule `RDP` → `Example-FloatingIP-TCP3389`, pools `OPNSense` → `OPNsense`, probes `HTTPs` → `HTTPS`, HA-ports rules → `HA-Ports-Rule`, outbound rule → `Outbound-OPNsense`.
- **Redeploying over a deployment made before this change isn't supported:** Azure would create the renamed resources next to the old ones, and the new external load balancer can't take the public IP the old one still holds. Deploy into a new resource group.

### Removed

- The retired Basic public IP option.

### Fixed

- Script arguments could shift when an optional value was empty, so TwoNics and the Active-Active Secondary always kept the default password.
- The Custom Script extension's file download crashed on newer Python. The command now downloads and runs the script itself.
- **Portal: the Networking step failed to load for Active-Active and Gateway Load Balancer** (`Failed to create element of type 'Microsoft.Network.PublicIpAddressCombo'`). The form now has one public IP picker for every scenario.
- **Parallel deployments in one resource group.** A second OPNsense deployment started while the first was running failed with `DeploymentActive`, because both used the same subscription-level FreeBSD terms deployment names. The names now include the VM name.
- **"VM Agent is unresponsive" after the reboot into OPNsense.** The Azure VM agent now keeps running under OPNsense and the VMs report *Ready*:
  - setuptools is installed for OPNsense's Python, without which the agent was never installed;
  - the agent is enabled at boot and its configuration is where it looks for it on FreeBSD;
  - the `python` link points at the interpreter, not at `python3.x-config`;
  - `dmidecode` is installed, so the agent keeps its state over the reboot instead of re-running the Custom Script extension, which then failed and left the VM *Updating* forever.
- **GatewayLoadBalancer test app outbound access.** The test app's load balancer gets an outbound rule, so the test VM can reach the internet (through the firewalls, from the test app's public IP). Before, it had no outbound path at all.
- **OPNsense no longer boot-loops on MANA hosts.** With accelerated networking on a host with the Microsoft Azure Network Adapter (MANA, used by Intel v6 sizes such as `Standard_D4s_v6`), FreeBSD's MANA driver made OPNsense's kernel panic at every boot, although the deployment reported success. The setup now keeps that driver from loading, so the firewall uses Azure's synthetic network interface on those hosts. Mellanox hosts keep full accelerated networking. [Known limitations](README.md#known-limitations) explains how to protect firewalls deployed before this release, which boot-loop on MANA hosts once updated to OPNsense 26.7.9 or later, and how to recover one that already does.
- **Active-Active: outbound internet from subnets behind the firewalls could fail on one firewall.** When the external load balancer's public IP came first on the untrusted NIC (it depends on the boot order), outbound NAT used it as source, and Azure drops those packets. The public IP is now a virtual IP on the loopback interface. Existing deployments: on the Primary, in **Interfaces › Virtual IPs › Settings**, set the `ELB-IP` entry's interface to *Loopback* and apply, sync to the Secondary (*System › High Availability › Status › Synchronize*), then reboot the firewalls one at a time: the address stays on the untrusted NIC until a reboot.
- **Windows management VM routing.** The docs said the Windows VM's internet traffic went through the firewall, but its route table `<VM name>-WinVM-RouteTable` was never attached to its subnet: the VM used its own public IP. That stays the default, now documented, so the VM keeps working as an out-of-band jump box. Routing it through the firewall is the new option `WindowsVMRouteThroughFirewall` (above). The `windowsVmRouting` output says which applies and how to attach the route table by hand. See [Windows management VM](README.md#windows-management-vm).

### Security

- The OPNsense password (base64) was recorded in the deployment's parameters, readable by anyone with read access to the resource group. It is now passed as a secure parameter.

## [2026.03] - 2026-03-11

### Added

- WAN and LAN interfaces on the dashboard.

### Changed

- OPNsense 26.1 as default version.
- Azure Linux Agent updated to 2.15.0.1.

### Fixed

- Existing VNets could not be selected in the deployment wizard ([#69](https://github.com/dmauser/opnazure/issues/69)).

## [2025.03] - 2025-03-21

### Changed

- OPNsense 25.1 as default version.
- Azure Linux Agent updated to 2.12.0.4.

## [2024.08] - 2024-08-20

### Changed

- FreeBSD updated to 14.1.

### Fixed

- Deployment into an existing VNet.

## [2024.07] - 2024-07-02

### Added

- [Serial Console](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-machines/windows/serial-console-overview#access-serial-console-for-virtual-machines-via-azure-portal) support.
- The FRR plugin for OPNsense is installed by default.

## [2024.05] - 2024-05-22

### Changed

- OPNsense 24.1 as default version.

### Fixed

- Deployment issues.

## [2023.11] - 2023-11-20

### Added

- A configurable Azure Linux Agent version, defaulting to the latest.

### Changed

- OPNsense 23.7 is supported and is the default version.
- All Bicep API versions updated; lint warnings fixed.

### Removed

- The single NIC scenario (due to lack of usage).

## [2023.02] - 2023-02-05

### Added

- Support for OPNsense 23.1.
- Selectable OPNsense version (22.7, 23.1).

## [2022.10] - 2022-10-03

### Changed

- FreeBSD updated to 13.1, OPNsense to 22.7 and the Azure Linux Agent to 2.8.0.
- Python symbolic link updated to 3.9.

## [2022.04] - 2022-04-29

### Added

- Floating IPs in the external load balancer rules, to allow port forwarding without asymmetric routing.
- Session sync between the firewalls.
- The external load balancer's IP as a virtual IP, to support floating rules.
- An optional Windows management VM in a management network.
- A new, simplified deployment wizard, with a Bicep refactor to support it.

### Changed

- FreeBSD 13 and OPNsense 22.1.

## [2021.11] - 2021-11-07

### Added

- The Active-Active deployment option (Azure internal and external load balancers and OPNsense HA settings).
- Templates are auto-generated under the `ARM` folder from the Bicep template by GitHub Actions.

---

[Unreleased]: https://github.com/dmauser/opnazure/compare/master...dev
