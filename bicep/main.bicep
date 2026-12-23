// Parameters
@sys.description('Select a valid scenario. Active Active: Two OPNSenses deployed in HA mode using SLB and ILB. Two Nics: Single OPNSense deployed with two Nics. GatewayLoadBalancer: Two OPNSenses in HA behind an Azure Gateway Load Balancer (VXLAN bump-in-the-wire); chain a consumer Standard LB or public IP frontend to it.')
@allowed([
  'Active-Active'
  'TwoNics'
  'GatewayLoadBalancer'
])
param scenarioOption string = 'TwoNics'

@sys.description('VM size, please choose a size which allow 2 NICs.')
param virtualMachineSize string = 'Standard_B2s'

@sys.description('Place the OPNsense VMs in availability zones: PrimaryZone for TwoNics and the Primary, SecondaryZone for the Secondary (defaults 1 and 2). The OPNsense public IP is made zone-redundant. The region and VM size must support availability zones. The load balancers are zone-redundant either way.')
param UseAvailabilityZones bool = false

@sys.description('With UseAvailabilityZones: zone of the TwoNics firewall, or of the Primary in Active-Active and GatewayLoadBalancer.')
@allowed([
  '1'
  '2'
  '3'
])
param PrimaryZone string = '1'

@sys.description('With UseAvailabilityZones: zone of the Secondary in Active-Active and GatewayLoadBalancer.')
@allowed([
  '1'
  '2'
  '3'
])
param SecondaryZone string = '2'

@sys.description('OS disk type of the OPNsense VMs. Premium_LRS (default) needs a size with premium storage support (an "s" in the name, for example Standard_B2s or Standard_D2as_v5).')
@allowed([
  'Premium_LRS'
  'StandardSSD_LRS'
  'Standard_LRS'
])
param OsDiskType string = 'Premium_LRS'

@sys.description('Enable accelerated networking on the OPNsense NICs (SR-IOV; FreeBSD attaches the Mellanox or MANA virtual function under the same hn interfaces). Needs a size with 4 or more vCPUs that supports it (for example Standard_D4as_v5): 2 vCPU sizes allow it on only one NIC (the deployment fails), and B-series v1 does not support it.')
param EnableAcceleratedNetworking bool = false

@sys.description('OPNsense public IP: new (default) creates one; existing uses existingPublicIPId (Standard SKU, static, same region, not in use). TwoNics only: setupOnly creates one for the setup (which downloads OPNsense from the internet) and detaches it from the firewall when the setup is done, leaving the firewall without a public IP (the detached IP stays in the resource group until you delete it: see output setupPublicIPDeleteCommand); none never creates one, so the untrusted subnet must already have outbound internet access (NAT gateway, or a route to a firewall that allows it), or the setup fails. Without a public IP the WebGUI is reachable only from the VNet.')
@allowed([
  'new'
  'existing'
  'setupOnly'
  'none'
])
param PublicIPOption string = 'new'

@sys.description('Name of the public IP created when PublicIPOption is new or setupOnly. Empty (default) = <virtualMachineName>-PublicIP, or <virtualMachineName>-SetupPublicIP for setupOnly.')
param PublicIPName string = ''

@sys.description('Resource ID of the public IP to use when PublicIPOption is existing.')
param existingPublicIPId string = ''

@sys.description('Tags applied to every resource the template creates.')
param Tags object = {}

@sys.description('Tags per resource type, as the portal\'s tag control returns them ({"Microsoft.Compute/virtualMachines": {...}, ...}); merged over Tags.')
param TagsByResource object = {}

@sys.description('Deploy the OPNsense VMs as Azure Spot VMs, for labs and tests: much cheaper, but Azure can evict (deallocate) them at any time, both HA members included. Spot does not support B-series sizes: a B-series virtualMachineSize is replaced by Standard_D2as_v5. Needs a subscription type that offers Spot (EA, pay-as-you-go, sponsored or CSP).')
param UseSpotInstances bool = false

@sys.description('OPN NVA Manchine Name')
param virtualMachineName string

@sys.description('Virtual Nework Name. This is a required parameter to build a new VNet or find an existing one.')
param virtualNetworkName string = 'OPN-VNET'

@sys.description('Use Existing Virtual Nework. The value must be new or existing.')
param existingvirtualNetwork string = 'new'

@sys.description('Virtual Network Address Space. Only required if you want to create a new VNet.')
param VNETAddress array = [
  '10.0.0.0/16'
]

@sys.description('Untrusted-Subnet Address Space. Only required if you want to create a new VNet.')
param UntrustedSubnetCIDR string = '10.0.0.0/24'

@sys.description('Trusted-Subnet Address Space. Only required if you want to create a new VNet.')
param TrustedSubnetCIDR string = '10.0.1.0/24'

@sys.description('Untrusted-Subnet Name. Only required if you want to use an existing VNet and Subnet.')
param existingUntrustedSubnetName string = ''

@sys.description('Trusted-Subnet Name. Only required if you want to use an existing VNet and Subnet.')
param existingTrustedSubnetName string = ''

@sys.description('Public IP SKU. Only Standard is supported (Basic public IPs were retired by Azure).')
@allowed([
  'Standard'
])
param PublicIPAddressSku string = 'Standard'

@sys.description('URI for Custom OPN Script and Config')
param OpnScriptURI string = 'https://raw.githubusercontent.com/dmauser/opnazure/master/scripts/'

@sys.description('Shell Script to be executed')
param ShellScriptName string = 'configureopnsense.sh'

@sys.description('Optional base URI (ending in /) to fetch the OPNsense config XML templates from (config.xml, config-active-active-primary.xml, ...) instead of OpnScriptURI. Lets a lab ship its own config while using this template\'s script. Empty (default) = OpnScriptURI.')
param OpnConfigURI string = ''

@sys.description('OPNsense series to install (26.7 or later). The template uses the FreeBSD 15.1 image, and opnsense-bootstrap only installs a series built on the same FreeBSD major version.')
param OpnVersion string = '26.7'

@sys.description('Azure WALinux agent Version')
param WALinuxVersion string = '2.15.0.1'

@sys.description('Set up Azure Run Command on the firewalls, so az vm run-command (and the portal\'s Run command blade) can run shell commands as root through the VM agent. It enables FreeBSD\'s Linux binary compatibility (linux64 kernel module and linprocfs mounts), because the RunCommandLinux extension is a Linux program, and adds two small GNU-compatible wrappers (date, readlink) to the agent\'s PATH. The VM agent runs either way. Set to false to keep the Linux compatibility layer off the firewall.')
param EnableRunCommand bool = true

@sys.description('OPNsense admin (root) password. Passed securely to the VM and hashed with bcrypt before injection into config.xml. Default: opnsense')
@secure()
@minLength(8)
param OpnSensePassword string = 'opnsense'

@sys.description('Deploy Windows VM Trusted Subnet. Not supported (ignored) with GatewayLoadBalancer: a Gateway Load Balancer is not a routing next hop.')
param DeployWindows bool = false

@sys.description('Only required in case of Deploying Windows VM. Windows Admin username (Used to login in Windows VM).')
param WinUsername string = ''

@sys.description('Only required in case of Deploying Windows VM. Windows Password (Used to login in Windows VM).')
@secure()
param WinPassword string = ''

@sys.description('DeployWindows only: attach the route table <virtualMachineName>-WinVM-RouteTable (0.0.0.0/0 to the firewall) to the Windows VM subnet, so the VM reaches the internet through the firewall. false (default): the route table is created but not attached, the VM uses its own public IP and RDP to it works from ManagementSourceIP. true: RDP to its public IP then works only from ManagementSourceIP (it gets a route straight to the internet) and not at all with \'*\': use Azure Bastion or an inbound DNAT through the firewalls. With an existing VNet, true changes existingWindowsSubnet (a route table it already has is kept).')
param WindowsVMRouteThroughFirewall bool = false

@sys.description('Existing Windows Subnet Name. Only required when deploying Windows in an existing subnet.')
param existingWindowsSubnet string = ''

@sys.description('In case of deploying Windows in a New VNet this will be the Windows VM Subnet Address Space')
param DeployWindowsSubnet string = '10.0.2.0/24'

@sys.description('GatewayLoadBalancer only: also deploy a test application (Ubuntu web server behind its own Standard public load balancer, in its own VNet, GLBTestAppVnetAddress) chained to the Gateway Load Balancer, and add firewall rules that let HTTP (TCP 80) reach it. Ignored for the other scenarios.')
param DeployGLBTestApp bool = true

@sys.description('GatewayLoadBalancer with DeployGLBTestApp only: address space of the test application VNet, a /8 to /29 CIDR. Its first /24 (or the whole VNet when smaller) is the app subnet. The VNet is not peered with the firewall VNet, so it may overlap it.')
param GLBTestAppVnetAddress string = '10.100.0.0/16'

@sys.description('Source allowed to reach the OPNsense WebGUI (TCP 443) and SSH (TCP 22) from the internet, and RDP to the optional Windows VM: a public IP or CIDR, for example 203.0.113.10/32. \'*\' (default) allows any source.')
@minLength(1)
param ManagementSourceIP string = '*'

@sys.description('Active-Active only: private IP of a server behind the firewalls (for example the Windows VM) for the example inbound DNAT. Each firewall then forwards the external load balancer\'s floating-IP rule (TCP 3389) to this IP and SNATs it to its own trusted (LAN) address, so the reply returns to the firewall that took the flow, whichever one the load balancer picked; the server sees the firewall\'s IP as the source. Empty (default) = no DNAT rule.')
param InboundDNATTargetIP string = ''

@sys.description('Active-Active only: deploy the firewalls as a Flexible virtual machine scale set of identical instances instead of the Primary/Secondary pair. No CARP/pfsync/HA sync: the internal LB keeps internal flows symmetric, InboundDNATTargetIP\'s SNAT keeps inbound flows symmetric, and every instance keeps its config in step through a blob in a storage account the template creates. WebGUI: https://<public IP>:50443 and up, one port per instance.')
param UseScaleSet bool = false

@sys.description('UseScaleSet only: number of OPNsense instances (1-100). Change it and redeploy to scale; each new instance installs OPNsense on first boot (about 10 minutes) and then pulls the shared config.')
@minValue(1)
@maxValue(100)
param ScaleSetInstanceCount int = 2

@sys.description('UseScaleSet only: expiry of the SAS token the instances use for the config-sync blob (ISO 8601). Default: 5 years from the deployment. Redeploy before it expires.')
param ConfigSyncSasExpiry string = dateTimeAdd(utcNow(), 'P5Y')

param Location string = resourceGroup().location

@sys.description('Accept the FreeBSD marketplace image terms in this subscription as part of the deployment (same as az vm image terms accept). Requires permission to deploy at subscription scope; set to false if the terms are already accepted or you lack that permission.')
param AcceptFreeBSDTerms bool = true

@sys.description('Temporary password for the FreeBSD azureuser account used only during provisioning. Leave the default: a random value is generated on each deployment.')
@secure()
param TempPassword string = newGuid()

// Variables
// FreeBSD image constraints (see CLAUDE.md):
// - opnsense-bootstrap only installs an OPNsense series built on the same
//   FreeBSD major version (26.7 -> FreeBSD 15).
// - Use a current minor release: on first boot the image runs freebsd-update
//   before the Azure agent reports ready, and an old/EOL image has so many
//   patches that VM provisioning times out (OSProvisioningTimedOut).
// - The image's Python must still run CustomScriptForLinux 1.x (the only
//   version supported on FreeBSD): it imports 'imp', removed in Python 3.12.
//   FreeBSD 14.5 ships 3.12 and fails; FreeBSD 15.1 ships 3.11 and works.
var freebsdImage = {
  publisher: 'freebsd'
  offer: 'freebsd-15_1'
  sku: '15_1-release-amd64-gen2-zfs'
}
var TempUsername = 'azureuser'
var tagTypes = [
  'Microsoft.Compute/virtualMachines'
  'Microsoft.Network/networkInterfaces'
  'Microsoft.Network/publicIPAddresses'
  'Microsoft.Network/loadBalancers'
  'Microsoft.Network/networkSecurityGroups'
  'Microsoft.Network/virtualNetworks'
  'Microsoft.Network/routeTables'
  'Microsoft.Compute/virtualMachineScaleSets'
  'Microsoft.Storage/storageAccounts'
]
// Every resource gets deployedBy and scenario tags (overridable by Tags), so the template's resources are easy to find.
var defaultTags = {
  deployedBy: 'opnazure'
  scenario: scenarioOption
}
var tagsByType = toObject(tagTypes, t => t, t => union(defaultTags, Tags, TagsByResource[?t] ?? {}))
var setupOnlyPublicIP = PublicIPOption == 'setupOnly'
var createPublicIP = PublicIPOption == 'new' || setupOnlyPublicIP
// No public IP on the firewall once the deployment is done.
var noFirewallPublicIP = PublicIPOption == 'none' || setupOnlyPublicIP
var useExistingPublicIP = PublicIPOption == 'existing'
// split() of an empty ID would fail even when unused, so give it a placeholder.
var existingPublicIPParts = split(useExistingPublicIP ? existingPublicIPId : '/subscriptions/none/resourceGroups/none/providers/Microsoft.Network/publicIPAddresses/none', '/')
// Spot VMs can't be B-series: use a 2 vCPU, 2 NIC D-series size instead.
var firewallVmSize = UseSpotInstances && startsWith(toLower(virtualMachineSize), 'standard_b') ? 'Standard_D2as_v5' : virtualMachineSize
var OpnSensePasswordB64 = base64(OpnSensePassword)

// GLB test app VM: it signs in as azureuser with OpnSensePassword when Azure accepts
// that as a Linux VM password (3 of: lowercase, uppercase, digit, special; up to 72
// characters). Otherwise (for example the default 'opnsense') it gets the random
// TempPassword, so the deployment never fails on it; glbTestAppLogin says which.
var pwHasLower = toUpper(OpnSensePassword) != OpnSensePassword
var pwHasUpper = toLower(OpnSensePassword) != OpnSensePassword
var pwHasDigit = length(filter(range(0, 10), d => contains(OpnSensePassword, string(d)))) > 0
var pwHasSpecial = length(filter(range(0, length(OpnSensePassword)), i => !contains('abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789', substring(OpnSensePassword, i, 1)))) > 0
var pwClasses = (pwHasLower ? 1 : 0) + (pwHasUpper ? 1 : 0) + (pwHasDigit ? 1 : 0) + (pwHasSpecial ? 1 : 0)
var glbTestAppUsesOpnSensePassword = pwClasses >= 3 && length(OpnSensePassword) <= 72
var untrustedSubnetName = 'Untrusted-Subnet'
var trustedSubnetName = 'Trusted-Subnet'
var VMOPNsensePrimaryName = '${virtualMachineName}-Primary'
var VMOPNsenseSecondaryName = '${virtualMachineName}-Secondary'
var publicIPAddressName = !empty(PublicIPName) ? PublicIPName : setupOnlyPublicIP ? '${virtualMachineName}-SetupPublicIP' : '${virtualMachineName}-PublicIP'
var networkSecurityGroupName = '${virtualMachineName}-NSG'
// Resource names start with virtualMachineName, so several deployments can share a resource group.
var externalLoadBalanceName = '${virtualMachineName}-External-LB'
var externalLoadBalanceFIPConfName = 'FW'
var externalLoadBalanceBAPName = 'OPNsense'
var externalLoadBalanceProbeName = 'HTTPS'
var externalLoadBalancingRuleName = 'Example-FloatingIP-TCP3389'
var externalLoadBalanceOutRuleName = 'Outbound-OPNsense'
var internalLoadBalanceName = '${virtualMachineName}-Internal-LB'
var internalLoadBalanceFIPConfName = 'FW'
var internalLoadBalanceBAPName = 'OPNsense'
var internalLoadBalanceProbeName = 'HTTPS'
var internalLoadBalancingRuleName = 'HA-Ports-Rule'
var externalLoadBalanceNatRuleName1 = 'Primary-WebGUI'
var externalLoadBalanceNatRuleName2 = 'Secondary-WebGUI'
var useexistingvirtualNetwork = existingvirtualNetwork == 'new' ? false : true

// Gateway Load Balancer scenario: an active-active pair like Active-Active, but the
// trusted NICs sit behind a Gateway SKU load balancer (VXLAN tunnels) instead of an
// internal HA-ports LB. The external LB keeps only the management NAT rules and outbound SNAT.
var isActiveActive = scenarioOption == 'Active-Active'
var isGLB = scenarioOption == 'GatewayLoadBalancer'
var isHAPair = isActiveActive || isGLB
// Active-Active as a scale set instead of the Primary/Secondary pair.
var useScaleSet = isActiveActive && UseScaleSet
var useVMPair = isHAPair && !useScaleSet
var scaleSetName = '${virtualMachineName}-VMSS'
var externalLoadBalanceWebGuiBAPName = 'WebGUI'
var externalLoadBalanceNatRuleScaleSetName = 'WebGUI'
// Ports 50443-50542 = up to 100 instances (ScaleSetInstanceCount @maxValue).
var scaleSetWebGuiPortStart = 50443
var scaleSetWebGuiPortEnd = scaleSetWebGuiPortStart + 99
var configSyncStorageName = take('opncfg${uniqueString(resourceGroup().id, virtualMachineName)}', 24)
var configSyncContainerName = 'opnsense-config'
var deployWindowsVM = DeployWindows && !isGLB
var deployGLBTestApp = isGLB && DeployGLBTestApp
var gatewayLoadBalanceName = '${virtualMachineName}-Gateway-LB'
var gatewayLoadBalanceFIPConfName = 'FW'
var gatewayLoadBalanceBAPName = 'OPNsense'
var gatewayLoadBalanceProbeName = 'HTTPS'
var gatewayLoadBalancingRuleName = 'HA-Ports-Rule'
var trustedSubnetFullName = '${virtualNetworkName}/${useexistingvirtualNetwork ? existingTrustedSubnetName : trustedSubnetName}'

var windowsvmsubnetname = 'Windows-VM-Subnet'
var winvmroutetablename = '${virtualMachineName}-WinVM-RouteTable'
var winvmName = '${virtualMachineName}-WinVM'
var winvmnetworkSecurityGroupName = '${winvmName}-NSG'
var winvmpublicipName = '${winvmName}-PublicIP'
// ManagementSourceIP as a route prefix (a bare IPv4 address gets /32).
var managementSourcePrefix = length(split(ManagementSourceIP, '.')) == 4 && !contains(ManagementSourceIP, '/') ? '${ManagementSourceIP}/32' : ManagementSourceIP
// WindowsVMRouteThroughFirewall: attach the Windows route table to the Windows subnet.
var attachWinRouteTable = deployWindowsVM && WindowsVMRouteThroughFirewall
var addManagementRoute = attachWinRouteTable && ManagementSourceIP != '*'

// Resources
// Accept the FreeBSD marketplace terms (subscription scope): read the current
// agreement, then send it back with accepted = true.
module freebsdTermsRead 'modules/marketplace/terms-read.bicep' = if (AcceptFreeBSDTerms) {
  name: 'freebsd-terms-read-${uniqueString(resourceGroup().id, virtualMachineName)}'
  scope: subscription()
  params: {
    publisher: freebsdImage.publisher
    product: freebsdImage.offer
    plan: freebsdImage.sku
  }
}

module freebsdTermsAccept 'modules/marketplace/terms-accept.bicep' = if (AcceptFreeBSDTerms) {
  name: 'freebsd-terms-accept-${uniqueString(resourceGroup().id, virtualMachineName)}'
  scope: subscription()
  params: {
    publisher: freebsdImage.publisher
    product: freebsdImage.offer
    plan: freebsdImage.sku
    current: AcceptFreeBSDTerms ? freebsdTermsRead.outputs.properties : {}
  }
}

// Management lockdown: when ManagementSourceIP is set, WebGUI/SSH on the firewall NICs only accept it from the internet.
// The load balancer health probes (TCP 443, AzureLoadBalancer tag) stay allowed; all other traffic keeps In-Any.
var restrictManagement = ManagementSourceIP != '*'
var managementRules = restrictManagement ? [
  {
    name: 'Allow-Management'
    properties: {
      priority: 100
      sourceAddressPrefix: ManagementSourceIP
      protocol: 'Tcp'
      destinationPortRanges: [
        '22'
        '443'
      ]
      access: 'Allow'
      direction: 'Inbound'
      sourcePortRange: '*'
      destinationAddressPrefix: '*'
    }
  }
  {
    name: 'Allow-LB-Probes'
    properties: {
      priority: 105
      sourceAddressPrefix: 'AzureLoadBalancer'
      protocol: 'Tcp'
      destinationPortRange: '443'
      access: 'Allow'
      direction: 'Inbound'
      sourcePortRange: '*'
      destinationAddressPrefix: '*'
    }
  }
  {
    name: 'Deny-Management-Internet'
    properties: {
      priority: 110
      sourceAddressPrefix: 'Internet'
      protocol: 'Tcp'
      destinationPortRanges: [
        '22'
        '443'
      ]
      access: 'Deny'
      direction: 'Inbound'
      sourcePortRange: '*'
      destinationAddressPrefix: '*'
    }
  }
] : []

// Create NSG
module nsgopnsense 'modules/vnet/nsg.bicep' = {
  name: networkSecurityGroupName
  params: {
    tags: tagsByType['Microsoft.Network/networkSecurityGroups']
    Location: Location
    nsgName: networkSecurityGroupName
    securityRules: concat(managementRules, [
      {
        name: 'In-Any'
        properties: {
          priority: 4096
          sourceAddressPrefix: '*'
          protocol: '*'
          destinationPortRange: '*'
          access: 'Allow'
          direction: 'Inbound'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Out-Any'
        properties: {
          priority: 4096
          sourceAddressPrefix: '*'
          protocol: '*'
          destinationPortRange: '*'
          access: 'Allow'
          direction: 'Outbound'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
        }
      }
    ])
  }
}

// Create VNET
module vnet 'modules/vnet/vnet.bicep' = if(useexistingvirtualNetwork == false) {
  name: virtualNetworkName
  params: {
    tags: tagsByType['Microsoft.Network/virtualNetworks']
    location: Location
    vnetAddressSpace: VNETAddress
    vnetName: virtualNetworkName
    subnets: deployWindowsVM ? [
      {
        name: untrustedSubnetName
        properties: {
          addressPrefix: UntrustedSubnetCIDR
        }
      }
      {
        name: trustedSubnetName
        properties: {
          addressPrefix: TrustedSubnetCIDR
        }
      }
      {
        name: windowsvmsubnetname
        // With WindowsVMRouteThroughFirewall the route table is part of the VNet definition,
        // so a redeploy of the VNet keeps it attached (and one without the option detaches it).
        properties: attachWinRouteTable ? {
          addressPrefix: DeployWindowsSubnet
          routeTable: {
            id: winvmroutetable!.outputs.routetableID
          }
        } : {
          addressPrefix: DeployWindowsSubnet
        }
      }
    ]:[
      {
        name: untrustedSubnetName
        properties: {
          addressPrefix: UntrustedSubnetCIDR
        }
      }
      {
        name: trustedSubnetName
        properties: {
          addressPrefix: TrustedSubnetCIDR
        }
      }
    ]
  }
}

// Create OPNsense Public IP
module publicip 'modules/vnet/publicip.bicep' = if (createPublicIP) {
  name: publicIPAddressName
  params: {
    tags: tagsByType['Microsoft.Network/publicIPAddresses']
    location: Location
    publicipName: publicIPAddressName
    zones: UseAvailabilityZones ? [
      '1'
      '2'
      '3'
    ] : []
    publicipproperties: {
      publicIPAllocationMethod: 'Static'
    }
    publicipsku: {
      name: PublicIPAddressSku
      tier: 'Regional'
    }
  }
}

// Existing OPNsense public IP (PublicIPOption = existing)
resource existingPublicIP 'Microsoft.Network/publicIPAddresses@2023-05-01' existing = if (useExistingPublicIP) {
  name: existingPublicIPParts[8]
  scope: resourceGroup(existingPublicIPParts[2], existingPublicIPParts[4])
}
var fwPublicIPId = createPublicIP ? publicip!.outputs.publicipId : useExistingPublicIP ? existingPublicIPId : ''
var fwPublicIPAddress = createPublicIP ? publicip!.outputs.publicipAddress : useExistingPublicIP ? existingPublicIP!.properties.ipAddress : ''

// Unsupported combinations fail at validation, before anything is created.
module checkPublicIPNone 'modules/checks/fail.bicep' = if (isHAPair && noFirewallPublicIP) {
  name: 'check-public-ip'
  params: {
    message: any('${scenarioOption}: PublicIPOption ${PublicIPOption} is only supported with TwoNics: Active-Active and GatewayLoadBalancer need a public IP for the external load balancer.')
  }
}
module checkInboundDNATTarget 'modules/checks/fail.bicep' = if (!empty(InboundDNATTargetIP) && !isActiveActive) {
  name: 'check-inbound-dnat-target'
  params: {
    message: any('InboundDNATTargetIP "${InboundDNATTargetIP}": the example inbound DNAT is only supported with Active-Active (scenarioOption is ${scenarioOption}).')
  }
}
module checkExistingPublicIPId 'modules/checks/fail.bicep' = if (useExistingPublicIP && length(split(existingPublicIPId, '/')) != 9) {
  name: 'check-existing-public-ip'
  params: {
    message: any('existingPublicIPId "${existingPublicIPId}": PublicIPOption existing needs existingPublicIPId: the resource ID of a Standard public IP (/subscriptions/.../resourceGroups/.../providers/Microsoft.Network/publicIPAddresses/<name>).')
  }
}

// Build reference of existing subnets
resource untrustedSubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = {
  name: '${virtualNetworkName}/${useexistingvirtualNetwork ? existingUntrustedSubnetName : untrustedSubnetName}'
}

resource trustedSubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = {
  name: '${virtualNetworkName}/${useexistingvirtualNetwork ? existingTrustedSubnetName : trustedSubnetName}'
}

resource windowsvmsubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = if (deployWindowsVM) {
  name: '${virtualNetworkName}/${useexistingvirtualNetwork ? existingWindowsSubnet : windowsvmsubnetname}'
}

// External Load Balancer
module elb 'modules/vnet/lb.bicep' = if(isHAPair){
  name: externalLoadBalanceName
  params: {
    tags: tagsByType['Microsoft.Network/loadBalancers']
    Location: Location
    lbName: externalLoadBalanceName
    frontendIPConfigurations: [
      {
        name: externalLoadBalanceFIPConfName
        properties: {
          publicIPAddress: {
            id: fwPublicIPId
          }
        }
      }
    ]
    // Scale set: a second pool for the WebGUI NAT rule V2 (one port per instance).
    backendAddressPools: useScaleSet ? [
      {
        name: externalLoadBalanceBAPName
      }
      {
        name: externalLoadBalanceWebGuiBAPName
      }
    ] : [
      {
        name: externalLoadBalanceBAPName
      }
    ]
    // GatewayLoadBalancer: no load-balancing rule (inbound traffic arrives through the GLB chain).
    loadBalancingRules: isGLB ? [] : [
      {
        name: externalLoadBalancingRuleName
        properties: {
          frontendPort: 3389
          backendPort: 3389
          enableFloatingIP: true
          protocol: 'Tcp'
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', externalLoadBalanceName, externalLoadBalanceFIPConfName)
          }
          disableOutboundSnat: true
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', externalLoadBalanceName, externalLoadBalanceBAPName)
          }
          backendAddressPools: [
            {
              id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', externalLoadBalanceName, externalLoadBalanceBAPName)
            }
          ]
          probe: {
            id: resourceId('Microsoft.Network/loadBalancers/probes', externalLoadBalanceName, externalLoadBalanceProbeName)
          }
        }
      }
    ]
    inboundNatRules: useScaleSet ? [
      {
        name: externalLoadBalanceNatRuleScaleSetName
        properties: {
          frontendPortRangeStart: scaleSetWebGuiPortStart
          frontendPortRangeEnd: scaleSetWebGuiPortEnd
          backendPort: 443
          protocol: 'Tcp'
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', externalLoadBalanceName, externalLoadBalanceFIPConfName)
          }
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', externalLoadBalanceName, externalLoadBalanceWebGuiBAPName)
          }
        }
      }
    ] : [
      {
        name: externalLoadBalanceNatRuleName1
        properties: {
          frontendPort: 50443
          backendPort: 443
          protocol: 'Tcp'
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', externalLoadBalanceName, externalLoadBalanceFIPConfName)
          }
        }
      }
      {
        name: externalLoadBalanceNatRuleName2
        properties: {
          frontendPort: 50444
          backendPort: 443
          protocol: 'Tcp'
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', externalLoadBalanceName, externalLoadBalanceFIPConfName)
          }
        }
      }
    ]
    probe: [
      {
        name: externalLoadBalanceProbeName
        properties: {
          port: 443
          protocol: 'Tcp'
          intervalInSeconds: 5
          numberOfProbes: 2
        }
      }
    ]
    outboundRules: [
      {
        name: externalLoadBalanceOutRuleName
        properties: {
          allocatedOutboundPorts: 0
          idleTimeoutInMinutes: 4
          enableTcpReset: true
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', externalLoadBalanceName, externalLoadBalanceBAPName)
          }
          frontendIPConfigurations: [
            {
              id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', externalLoadBalanceName, externalLoadBalanceFIPConfName)
            }
          ]
          protocol: 'All'
        }
      }
    ]
  }
}

// Internal Load Balancer
module ilb 'modules/vnet/lb.bicep' = if(scenarioOption == 'Active-Active'){
  name: internalLoadBalanceName
  params: {
    tags: tagsByType['Microsoft.Network/loadBalancers']
    Location: Location
    lbName: internalLoadBalanceName
    frontendIPConfigurations: [
      {
        name: internalLoadBalanceFIPConfName
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: trustedSubnet.id
          }
          privateIPAddressVersion: 'IPv4'
        }
      }
    ]
    backendAddressPools: [
      {
        name: internalLoadBalanceBAPName
      }
    ]
    loadBalancingRules: [
      {
        name: internalLoadBalancingRuleName
        properties: {
          frontendPort: 0
          backendPort: 0
          protocol: 'All'
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', internalLoadBalanceName, internalLoadBalanceFIPConfName)
          }
          disableOutboundSnat: true
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', internalLoadBalanceName, internalLoadBalanceBAPName)
          }
          backendAddressPools: [
            {
              id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', internalLoadBalanceName, internalLoadBalanceBAPName)
            }
          ]
          probe: {
            id: resourceId('Microsoft.Network/loadBalancers/probes', internalLoadBalanceName, internalLoadBalanceProbeName)
          }
        }
      }
    ]
    probe: [
      {
        name: internalLoadBalanceProbeName
        properties: {
          port: 443
          protocol: 'Tcp'
          intervalInSeconds: 5
          numberOfProbes: 2
        }
      }
    ]
  }
  dependsOn: [
    vnet
    nsgopnsense
    publicip
  ]
}

// Gateway Load Balancer scenario: static trusted-subnet addresses and the Gateway LB
module glbAddresses 'modules/vnet/glb-addresses.bicep' = if (isGLB) {
  name: 'glb-addresses'
  params: {
    trustedSubnetName: trustedSubnetFullName
  }
  dependsOn: [
    vnet
  ]
}

module glb 'modules/vnet/lb.bicep' = if (isGLB) {
  name: gatewayLoadBalanceName
  params: {
    tags: tagsByType['Microsoft.Network/loadBalancers']
    Location: Location
    lbName: gatewayLoadBalanceName
    skuName: 'Gateway'
    frontendIPConfigurations: [
      {
        name: gatewayLoadBalanceFIPConfName
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: glbAddresses!.outputs.glbFrontendIP
          subnet: {
            id: trustedSubnet.id
          }
          privateIPAddressVersion: 'IPv4'
        }
      }
    ]
    backendAddressPools: [
      {
        name: gatewayLoadBalanceBAPName
        properties: {
          // VXLAN tunnels to the NVAs: internal (consumer side) VNI 800 / UDP 10800,
          // external (internet side) VNI 801 / UDP 10801. Must match the GLB config XMLs.
          tunnelInterfaces: [
            {
              port: 10800
              identifier: 800
              protocol: 'VXLAN'
              type: 'Internal'
            }
            {
              port: 10801
              identifier: 801
              protocol: 'VXLAN'
              type: 'External'
            }
          ]
        }
      }
    ]
    loadBalancingRules: [
      {
        name: gatewayLoadBalancingRuleName
        properties: {
          frontendPort: 0
          backendPort: 0
          protocol: 'All'
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', gatewayLoadBalanceName, gatewayLoadBalanceFIPConfName)
          }
          disableOutboundSnat: true
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', gatewayLoadBalanceName, gatewayLoadBalanceBAPName)
          }
          backendAddressPools: [
            {
              id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', gatewayLoadBalanceName, gatewayLoadBalanceBAPName)
            }
          ]
          probe: {
            id: resourceId('Microsoft.Network/loadBalancers/probes', gatewayLoadBalanceName, gatewayLoadBalanceProbeName)
          }
        }
      }
    ]
    probe: [
      {
        name: gatewayLoadBalanceProbeName
        properties: {
          port: 443
          protocol: 'Tcp'
          intervalInSeconds: 5
          numberOfProbes: 2
        }
      }
    ]
  }
  dependsOn: [
    vnet
    nsgopnsense
    publicip
  ]
}

// GatewayLoadBalancer: optional test application chained to the Gateway LB
module glbTestApp 'modules/glb/testapp.bicep' = if (deployGLBTestApp) {
  name: '${virtualMachineName}-GLB-TestApp'
  params: {
    tagsByType: tagsByType
    Location: Location
    gatewayLoadBalancerFrontendId: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', gatewayLoadBalanceName, gatewayLoadBalanceFIPConfName)
    adminPassword: glbTestAppUsesOpnSensePassword ? OpnSensePassword : TempPassword
    vnetAddress: GLBTestAppVnetAddress
    namePrefix: '${virtualMachineName}-GLB-TestApp'
  }
  dependsOn: [
    glb
  ]
}

// Create OPNSense Active-Active (also the GatewayLoadBalancer pair)
// Create OPNsense Secondary
module opnSenseSecondary 'modules/VM/opnsense.bicep' = if(useVMPair){
  name: VMOPNsenseSecondaryName
  params: {
    tagsByType: tagsByType
    osDiskType: OsDiskType
    acceleratedNetworking: EnableAcceleratedNetworking
    Location: Location
    ShellScriptObj: {
      OpnScriptURI: OpnScriptURI
      OpnConfigURI: OpnConfigURI
      OpnVersion: OpnVersion
      WALinuxVersion: WALinuxVersion
      RunCommand: EnableRunCommand ? '1' : '0'
      OpnType: isGLB ? 'GLB-Secondary' : 'Secondary'
      TrustedSubnetName: '${virtualNetworkName}/${useexistingvirtualNetwork ? existingTrustedSubnetName : trustedSubnetName}'
      WindowsSubnetName: deployWindowsVM ? '${virtualNetworkName}/${useexistingvirtualNetwork ? existingWindowsSubnet : windowsvmsubnetname}' : ''
      publicIPAddress: fwPublicIPAddress
      opnSenseSecondarytrustedNicIP: ''
      LocalIP: isGLB ? glbAddresses!.outputs.secondaryTrustedIP : ''
      GLBIP: isGLB ? glbAddresses!.outputs.glbFrontendIP : ''
      GLBTestApp: deployGLBTestApp ? '1' : '0'
      InboundDNATTarget: isActiveActive ? InboundDNATTargetIP : ''
    }
    OpnSensePasswordB64: OpnSensePasswordB64
    trustedNicPrivateIP: isGLB ? glbAddresses!.outputs.secondaryTrustedIP : ''
    OPNScriptURI: OpnScriptURI
    ShellScriptName: ShellScriptName
    TempPassword: TempPassword
    TempUsername: TempUsername
    multiNicSupport: true
    freebsdImage: freebsdImage
    trustedSubnetId: trustedSubnet.id
    untrustedSubnetId: untrustedSubnet.id
    virtualMachineName: VMOPNsenseSecondaryName
    virtualMachineSize: firewallVmSize
    zone: UseAvailabilityZones ? SecondaryZone : ''
    useSpot: UseSpotInstances
    nsgId: nsgopnsense.outputs.nsgID
    ExternalLoadBalancerBackendAddressPoolId: isHAPair ? elb!.outputs.backendAddressPools[0].id : ''
    InternalLoadBalancerBackendAddressPoolId: isActiveActive ? ilb!.outputs.backendAddressPools[0].id : isGLB ? glb!.outputs.backendAddressPools[0].id : ''
    ExternalloadBalancerInboundNatRulesId: isHAPair ? elb!.outputs.inboundNatRules[1].id : ''
  }
  dependsOn: [
    freebsdTermsAccept
    vnet
    untrustedSubnet
    trustedSubnet
    windowsvmsubnet
  ]
}

// Create OPNsense Primary
module opnSensePrimary 'modules/VM/opnsense.bicep' = if(useVMPair){
  name: VMOPNsensePrimaryName
  params: {
    tagsByType: tagsByType
    osDiskType: OsDiskType
    acceleratedNetworking: EnableAcceleratedNetworking
    Location: Location
    ShellScriptObj: {
      OpnScriptURI: OpnScriptURI
      OpnConfigURI: OpnConfigURI
      OpnVersion: OpnVersion
      WALinuxVersion: WALinuxVersion
      RunCommand: EnableRunCommand ? '1' : '0'
      OpnType: isGLB ? 'GLB-Primary' : 'Primary'
      TrustedSubnetName: '${virtualNetworkName}/${useexistingvirtualNetwork ? existingTrustedSubnetName : trustedSubnetName}'
      WindowsSubnetName: deployWindowsVM ? '${virtualNetworkName}/${useexistingvirtualNetwork ? existingWindowsSubnet : windowsvmsubnetname}' : ''
      publicIPAddress: fwPublicIPAddress
      opnSenseSecondarytrustedNicIP: useVMPair ? opnSenseSecondary!.outputs.trustedNicIP : ''
      LocalIP: isGLB ? glbAddresses!.outputs.primaryTrustedIP : ''
      GLBIP: isGLB ? glbAddresses!.outputs.glbFrontendIP : ''
      GLBTestApp: deployGLBTestApp ? '1' : '0'
      InboundDNATTarget: isActiveActive ? InboundDNATTargetIP : ''
    }
    OpnSensePasswordB64: OpnSensePasswordB64
    trustedNicPrivateIP: isGLB ? glbAddresses!.outputs.primaryTrustedIP : ''
    OPNScriptURI: OpnScriptURI
    ShellScriptName: ShellScriptName
    TempPassword: TempPassword
    TempUsername: TempUsername
    multiNicSupport: true
    freebsdImage: freebsdImage
    trustedSubnetId: trustedSubnet.id
    untrustedSubnetId: untrustedSubnet.id
    virtualMachineName: VMOPNsensePrimaryName
    virtualMachineSize: firewallVmSize
    zone: UseAvailabilityZones ? PrimaryZone : ''
    useSpot: UseSpotInstances
    nsgId: nsgopnsense.outputs.nsgID
    ExternalLoadBalancerBackendAddressPoolId: isHAPair ? elb!.outputs.backendAddressPools[0].id : ''
    InternalLoadBalancerBackendAddressPoolId: isActiveActive ? ilb!.outputs.backendAddressPools[0].id : isGLB ? glb!.outputs.backendAddressPools[0].id : ''
    ExternalloadBalancerInboundNatRulesId: isHAPair ? elb!.outputs.inboundNatRules[0].id : ''
  }
  dependsOn: [
    freebsdTermsAccept
    vnet
  ]
}

// Active-Active as a scale set (UseScaleSet): config-sync storage, then the scale set
module configSyncStorage 'modules/storage/configsync.bicep' = if (useScaleSet) {
  name: '${virtualMachineName}-ConfigSync'
  params: {
    storageAccountName: configSyncStorageName
    containerName: configSyncContainerName
    Location: Location
    tags: tagsByType['Microsoft.Storage/storageAccounts']
  }
}

module opnSenseScaleSet 'modules/VM/opnsense-vmss.bicep' = if (useScaleSet) {
  name: scaleSetName
  params: {
    vmssName: scaleSetName
    instanceCount: ScaleSetInstanceCount
    virtualMachineSize: firewallVmSize
    computerNamePrefix: take(virtualMachineName, 9)
    tagsByType: tagsByType
    osDiskType: OsDiskType
    acceleratedNetworking: EnableAcceleratedNetworking
    Location: Location
    ShellScriptObj: {
      OpnScriptURI: OpnScriptURI
      OpnConfigURI: OpnConfigURI
      OpnVersion: OpnVersion
      WALinuxVersion: WALinuxVersion
      RunCommand: EnableRunCommand ? '1' : '0'
      TrustedSubnetName: trustedSubnetFullName
      WindowsSubnetName: deployWindowsVM ? '${virtualNetworkName}/${useexistingvirtualNetwork ? existingWindowsSubnet : windowsvmsubnetname}' : ''
      publicIPAddress: fwPublicIPAddress
      InboundDNATTarget: InboundDNATTargetIP
    }
    OpnSensePasswordB64: OpnSensePasswordB64
    configSyncStorageAccountName: configSyncStorage!.outputs.storageAccountName
    configSyncContainerName: configSyncStorage!.outputs.containerName
    configSyncSasExpiry: ConfigSyncSasExpiry
    OPNScriptURI: OpnScriptURI
    ShellScriptName: ShellScriptName
    TempPassword: TempPassword
    TempUsername: TempUsername
    freebsdImage: freebsdImage
    trustedSubnetId: trustedSubnet.id
    untrustedSubnetId: untrustedSubnet.id
    useZones: UseAvailabilityZones
    useSpot: UseSpotInstances
    nsgId: nsgopnsense.outputs.nsgID
    externalBackendPoolIds: [
      elb!.outputs.backendAddressPools[0].id
      elb!.outputs.backendAddressPools[1].id
    ]
    internalBackendPoolId: ilb!.outputs.backendAddressPools[0].id
  }
  dependsOn: [
    freebsdTermsAccept
    vnet
    windowsvmsubnet
  ]
}

// Create OPNsense TwoNics
module opnSenseTwoNics 'modules/VM/opnsense.bicep' = if(scenarioOption == 'TwoNics'){
  name: '${virtualMachineName}-TwoNics'
  params: {
    tagsByType: tagsByType
    osDiskType: OsDiskType
    acceleratedNetworking: EnableAcceleratedNetworking
    Location: Location
    ShellScriptObj: {
      OpnScriptURI: OpnScriptURI
      OpnConfigURI: OpnConfigURI
      OpnVersion: OpnVersion
      WALinuxVersion: WALinuxVersion
      RunCommand: EnableRunCommand ? '1' : '0'
      OpnType: 'TwoNics'
      TrustedSubnetName: '${virtualNetworkName}/${useexistingvirtualNetwork ? existingTrustedSubnetName : trustedSubnetName}'
      WindowsSubnetName: deployWindowsVM ? '${virtualNetworkName}/${useexistingvirtualNetwork ? existingWindowsSubnet : windowsvmsubnetname}' : ''
      publicIPAddress: ''
      opnSenseSecondarytrustedNicIP: ''
    }
    OpnSensePasswordB64: OpnSensePasswordB64
    OPNScriptURI: OpnScriptURI
    ShellScriptName: ShellScriptName
    TempPassword: TempPassword
    TempUsername: TempUsername
    multiNicSupport: true
    freebsdImage: freebsdImage
    trustedSubnetId: trustedSubnet.id
    untrustedSubnetId: untrustedSubnet.id
    virtualMachineName: virtualMachineName
    virtualMachineSize: firewallVmSize
    zone: UseAvailabilityZones ? PrimaryZone : ''
    useSpot: UseSpotInstances
    publicIPId: fwPublicIPId
    nsgId: nsgopnsense.outputs.nsgID
  }
  dependsOn: [
    freebsdTermsAccept
    vnet
    trustedSubnet
  ]
}

// PublicIPOption setupOnly: once the setup has run (the extension is part of the
// VM module), redeploy the untrusted NIC without the public IP. Same NIC settings
// as in modules/VM/opnsense.bicep; its private IP is pinned so it can't change.
module detachSetupPublicIP 'modules/vnet/nic.bicep' = if (scenarioOption == 'TwoNics' && setupOnlyPublicIP) {
  name: 'detach-setup-public-ip'
  params: {
    Location: Location
    nicName: '${virtualMachineName}-Untrusted-NIC'
    subnetId: untrustedSubnet.id
    enableIPForwarding: true
    nsgId: nsgopnsense.outputs.nsgID
    privateIPAddress: opnSenseTwoNics!.outputs.untrustedNicIP
    tags: tagsByType['Microsoft.Network/networkInterfaces']
    enableAcceleratedNetworking: EnableAcceleratedNetworking
  }
}

// Windows11 Client Resources
module nsgwinvm 'modules/vnet/nsg.bicep' = if (deployWindowsVM) {
  name: winvmnetworkSecurityGroupName
  params: {
    tags: tagsByType['Microsoft.Network/networkSecurityGroups']
    Location: Location
    nsgName: winvmnetworkSecurityGroupName
    securityRules: [
      {
        name: 'RDP'
        properties: {
          priority: 4096
          sourceAddressPrefix: ManagementSourceIP
          protocol: 'Tcp'
          destinationPortRange: '3389'
          access: 'Allow'
          direction: 'Inbound'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Out-Any'
        properties: {
          priority: 4096
          sourceAddressPrefix: '*'
          protocol: '*'
          destinationPortRange: '*'
          access: 'Allow'
          direction: 'Outbound'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
  dependsOn: [
    opnSenseSecondary
    opnSensePrimary
    opnSenseTwoNics
    opnSenseScaleSet
  ]
}

module winvmpublicip 'modules/vnet/publicip.bicep' = if (deployWindowsVM) {
  name: winvmpublicipName
  params: {
    tags: tagsByType['Microsoft.Network/publicIPAddresses']
    location: Location
    publicipName: winvmpublicipName
    publicipproperties: {
      publicIPAllocationMethod: 'Static'
    }
    publicipsku: {
      name: PublicIPAddressSku
      tier: 'Regional'
    }
  }
  dependsOn: [
    opnSenseSecondary
    opnSensePrimary
    opnSenseTwoNics
    opnSenseScaleSet
  ]
}

module winvmroutetable 'modules/vnet/routetable.bicep' = if (deployWindowsVM) {
  name: winvmroutetablename
  params: {
    tags: tagsByType['Microsoft.Network/routeTables']
    location: Location
    rtName: winvmroutetablename
  }
}

var winvmNextHop = !deployWindowsVM ? '' : isActiveActive ? ilb!.outputs.frontendIP.privateIPAddress : opnSenseTwoNics!.outputs.trustedNicIP

module winvmroutetableroutes 'modules/vnet/routetableroutes.bicep' = if (deployWindowsVM) {
  name: '${winvmroutetablename}-default'
  params: {
    routetableName: winvmroutetablename
    routeName: 'default'
    properties: {
      nextHopType: 'VirtualAppliance'
      nextHopIpAddress: winvmNextHop
      addressPrefix: '0.0.0.0/0'
    }
  }
  dependsOn: [
    winvmroutetable
  ]
}

// The Windows VM keeps its own public IP for RDP. With 0.0.0.0/0 to the firewall the
// RDP replies would go through the firewall (asymmetric, dropped), so traffic to
// ManagementSourceIP goes straight to the internet. With '*' there is no such route:
// reach the VM through Bastion or the firewall instead.
module winvmroutetablemgmt 'modules/vnet/routetableroutes.bicep' = if (addManagementRoute) {
  name: '${winvmroutetablename}-management'
  params: {
    routetableName: winvmroutetablename
    routeName: 'management'
    properties: {
      nextHopType: 'Internet'
      addressPrefix: managementSourcePrefix
    }
  }
  dependsOn: [
    winvmroutetableroutes
  ]
}

// Existing VNet: attach the route table to the existing Windows subnet, keeping its
// other properties. A route table the subnet already has is kept (output windowsVmRouting).
module winvmsubnetroutetable 'modules/vnet/subnet-routetable.bicep' = if (attachWinRouteTable && useexistingvirtualNetwork) {
  name: '${winvmroutetablename}-subnet'
  params: {
    subnetName: '${virtualNetworkName}/${existingWindowsSubnet}'
    subnetProperties: windowsvmsubnet!.properties
    routeTableId: winvmroutetable!.outputs.routetableID
  }
  dependsOn: [
    winvmroutetableroutes
    winvmroutetablemgmt
  ]
}

module winvm 'modules/VM/windows11-vm.bicep' = if (deployWindowsVM) {
  name: winvmName
  params: {
    tagsByType: tagsByType
    Location: Location
    nsgId: nsgwinvm!.outputs.nsgID
    publicIPId: winvmpublicip!.outputs.publicipId
    TempUsername: WinUsername
    TempPassword: WinPassword
    trustedSubnetId: windowsvmsubnet.id
    virtualMachineName: winvmName
    virtualMachineSize: 'Standard_B4ms'
  }
  dependsOn: [
    opnSenseSecondary
    opnSensePrimary
    opnSenseTwoNics
    opnSenseScaleSet
    winvmroutetableroutes
    winvmroutetablemgmt
    winvmsubnetroutetable
  ]
}

// Outputs
output publicIPAddress string = setupOnlyPublicIP ? '' : fwPublicIPAddress
output opnSenseWebGuiUrls array = useScaleSet ? map(range(0, ScaleSetInstanceCount), i => 'https://${fwPublicIPAddress}:${scaleSetWebGuiPortStart + i}') : isHAPair ? [
  'https://${fwPublicIPAddress}:50443'
  'https://${fwPublicIPAddress}:50444'
] : [
  // PublicIPOption none or setupOnly: only reachable from the VNet, on the untrusted NIC.
  'https://${noFirewallPublicIP ? opnSenseTwoNics!.outputs.untrustedNicIP : fwPublicIPAddress}'
]
@sys.description('Security reminders for this deployment (empty when there are none).')
output securityReminders string = trim('${OpnSensePassword == 'opnsense' ? 'The root password is the default opnsense: change it now in System > Access > Users. ' : ''}${ManagementSourceIP == '*' && !noFirewallPublicIP ? 'The WebGUI and SSH are open to the whole internet: redeploy with ManagementSourceIP set to your IP, or restrict them in the NSG ${networkSecurityGroupName}. ' : ''}')
@sys.description('How to open the OPNsense WebGUI after the deployment, in one sentence.')
output opnSenseWebGuiAccess string = useScaleSet ? 'One port per instance from https://${fwPublicIPAddress}:${scaleSetWebGuiPortStart}: az network lb inbound-nat-rule show -g ${resourceGroup().name} --lb-name ${externalLoadBalanceName} -n ${externalLoadBalanceNatRuleScaleSetName}, or the rule\'s Port mapping in the portal, shows which port is which instance. A change saved on one instance reaches the others within about a minute (config sync). Sign in as root with your OPNsense password (opnsense if you did not set one).' : isHAPair ? 'Primary: https://${fwPublicIPAddress}:50443, Secondary: https://${fwPublicIPAddress}:50444. Sign in as root with your OPNsense password (opnsense if you did not set one).' : noFirewallPublicIP ? 'The firewall has no public IP: from a jump box in this VNet (or a peered one), open https://${opnSenseTwoNics!.outputs.untrustedNicIP}. Sign in as root with your OPNsense password (opnsense if you did not set one).' : 'Open https://${fwPublicIPAddress} and sign in as root with your OPNsense password (opnsense if you did not set one).'
@sys.description('PublicIPOption setupOnly only: the setup public IP is detached from the firewall but still exists (and is billed). Delete it with this command.')
output setupPublicIPDeleteCommand string = setupOnlyPublicIP ? 'az network public-ip delete -g ${resourceGroup().name} -n ${publicIPAddressName}' : ''
@sys.description('DeployWindows only: how the Windows VM subnet is routed.')
output windowsVmRouting string = !deployWindowsVM ? '' : !attachWinRouteTable ? 'The Windows VM reaches the internet through its own public IP: the route table ${winvmroutetablename} (0.0.0.0/0 to ${winvmNextHop}) is not attached to its subnet. To route it through the firewall, redeploy with WindowsVMRouteThroughFirewall=true, or attach it by hand: az network vnet subnet update -g ${resourceGroup().name} --vnet-name ${virtualNetworkName} -n ${useexistingvirtualNetwork ? existingWindowsSubnet : windowsvmsubnetname} --route-table ${winvmroutetablename}${useexistingvirtualNetwork ? '' : ' (a redeploy of this template without the option detaches it again)'}. RDP to its public IP then needs a route for your IP with next hop Internet, Azure Bastion, or an inbound DNAT through the firewalls.' : useexistingvirtualNetwork && !winvmsubnetroutetable!.outputs.attached ? 'WindowsVMRouteThroughFirewall: the Windows subnet ${existingWindowsSubnet} already had a route table (${winvmsubnetroutetable!.outputs.routeTableId}), which was kept: add a 0.0.0.0/0 route to ${winvmNextHop} (next hop Virtual appliance) to send its internet traffic through the firewall.' : 'WindowsVMRouteThroughFirewall: the Windows subnet sends 0.0.0.0/0 to the firewall (route table ${winvmroutetablename})${addManagementRoute ? ', except traffic to ${managementSourcePrefix}, so RDP to its public IP works from there' : ': RDP to its public IP does not work (the replies would go through the firewall). Redeploy with ManagementSourceIP set to your IP, or use Azure Bastion'}.'
output trustedNextHopIP string = isActiveActive ? ilb!.outputs.frontendIP.privateIPAddress : scenarioOption == 'TwoNics' ? opnSenseTwoNics!.outputs.trustedNicIP : ''
@sys.description('GatewayLoadBalancer only: frontend IP configuration ID to chain a consumer Standard LB frontend or VM public IP to (az network lb frontend-ip update --gateway-lb <id>).')
output gatewayLoadBalancerFrontendId string = isGLB ? resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', gatewayLoadBalanceName, gatewayLoadBalanceFIPConfName) : ''
@sys.description('GatewayLoadBalancer with DeployGLBTestApp only: URL of the test application (through the firewalls).')
output glbTestAppUrl string = deployGLBTestApp ? glbTestApp!.outputs.url : ''
@sys.description('GatewayLoadBalancer with DeployGLBTestApp only: how to sign in to the test app VM (<virtualMachineName>-GLB-TestApp-VM): its user name and which password it got.')
output glbTestAppLogin string = !deployGLBTestApp ? '' : glbTestAppUsesOpnSensePassword ? 'azureuser, with the OPNsense password (OpnSensePassword). No public IP: use Serial Console or Bastion.' : 'azureuser, with a random password: the OPNsense password does not meet the Azure Linux password rules. Set one with: az vm user update -g ${resourceGroup().name} -n ${virtualMachineName}-GLB-TestApp-VM -u azureuser -p <password>'
@sys.description('Size of the OPNsense VMs (virtualMachineSize, or Standard_D2as_v5 when UseSpotInstances replaces a B-series size).')
output firewallVmSize string = firewallVmSize
@sys.description('UseScaleSet only: name of the OPNsense scale set.')
output scaleSetName string = useScaleSet ? scaleSetName : ''
@sys.description('UseScaleSet only: storage account and container of the shared config (config.xml; blob versions keep earlier configs).')
output configSyncBlob string = useScaleSet ? '${configSyncStorageName}/${configSyncContainerName}/config.xml' : ''
@sys.description('GatewayLoadBalancer only: GLB frontend IP (VXLAN remote endpoint of both NVAs).')
output gatewayLoadBalancerFrontendIP string = isGLB ? glbAddresses!.outputs.glbFrontendIP : ''
