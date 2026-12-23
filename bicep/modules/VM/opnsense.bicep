param untrustedSubnetId string
param trustedSubnetId string = ''
param publicIPId string = ''
param virtualMachineName string
param TempUsername string
@secure()
param TempPassword string
param virtualMachineSize string
param OPNScriptURI string
param ShellScriptName string
param nsgId string = ''
param ExternalLoadBalancerBackendAddressPoolId string = ''
param InternalLoadBalancerBackendAddressPoolId string = ''
param ExternalloadBalancerInboundNatRulesId string = ''
param ShellScriptObj object = {}
@sys.description('Base64 of the OPNsense root password (script argument 9). Secure, so it is not recorded in the deployment parameters.')
@secure()
param OpnSensePasswordB64 string = ''
@sys.description('Static private IP of the trusted NIC. Empty (default) = dynamic. The Gateway Load Balancer scenario pins it: it is the VXLAN local endpoint and the HA sync peer.')
param trustedNicPrivateIP string = ''
param multiNicSupport bool
@sys.description('FreeBSD marketplace image: publisher, offer, sku')
param freebsdImage object
param Location string = resourceGroup().location
@sys.description('Availability zone of the VM (1, 2 or 3); empty = no zone (regional).')
param zone string = ''
@sys.description('Deploy the VM as an Azure Spot VM (evicted with Deallocate when Azure needs the capacity; no price cap).')
param useSpot bool = false
@sys.description('Tags per resource type, for example {"Microsoft.Compute/virtualMachines": {...}}.')
param tagsByType object = {}
@sys.description('OS disk type: Premium_LRS, StandardSSD_LRS or Standard_LRS.')
param osDiskType string = 'Premium_LRS'
@sys.description('Enable accelerated networking on both NICs (the VM size must support it).')
param acceleratedNetworking bool = false

var untrustedNicName = '${virtualMachineName}-Untrusted-NIC'
var trustedNicName = '${virtualMachineName}-Trusted-NIC'

resource trustedSubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = if (!empty(ShellScriptObj.TrustedSubnetName)){
  name: ShellScriptObj.TrustedSubnetName
}

resource windowsvmsubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = if (!empty(ShellScriptObj.WindowsSubnetName)) {
  name: ShellScriptObj.WindowsSubnetName
}

module untrustedNic '../vnet/nic.bicep' = {
  name: untrustedNicName
  params:{
    Location: Location
    nicName: untrustedNicName
    subnetId: untrustedSubnetId
    publicIPId: publicIPId
    enableIPForwarding: true
    nsgId: nsgId
    loadBalancerBackendAddressPoolId: ExternalLoadBalancerBackendAddressPoolId
    loadBalancerInboundNatRules: ExternalloadBalancerInboundNatRulesId
    tags: tagsByType[?'Microsoft.Network/networkInterfaces'] ?? {}
    enableAcceleratedNetworking: acceleratedNetworking
  }
}

module trustedNic '../vnet/nic.bicep' = if(multiNicSupport){
  name: trustedNicName
  params:{
    Location: Location
    nicName: trustedNicName
    subnetId: trustedSubnetId
    enableIPForwarding: true
    nsgId: nsgId
    loadBalancerBackendAddressPoolId: InternalLoadBalancerBackendAddressPoolId
    privateIPAddress: trustedNicPrivateIP
    tags: tagsByType[?'Microsoft.Network/networkInterfaces'] ?? {}
    enableAcceleratedNetworking: acceleratedNetworking
  }
}

resource OPNsense 'Microsoft.Compute/virtualMachines@2023-07-01' = {
  name: virtualMachineName
  location: Location
  tags: tagsByType[?'Microsoft.Compute/virtualMachines'] ?? {}
  zones: empty(zone) ? null : [
    zone
  ]
  properties: {
    priority: useSpot ? 'Spot' : null
    evictionPolicy: useSpot ? 'Deallocate' : null
    billingProfile: useSpot ? {
      maxPrice: -1
    } : null
    osProfile: {
      computerName: virtualMachineName
      adminUsername: TempUsername
      adminPassword: TempPassword
    }
    hardwareProfile: {
      vmSize: virtualMachineSize
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true // managed storage; required for Serial Console
      }
    }
    storageProfile: {
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: osDiskType
        }
      }
      imageReference: {
        publisher: freebsdImage.publisher
        offer: freebsdImage.offer
        sku: freebsdImage.sku
        version: 'latest'
      }
    }
    networkProfile: {
      networkInterfaces: multiNicSupport == true ?[
        {
          id: untrustedNic.outputs.nicId
          properties:{
            primary: true
          }
        }
        {
          id: trustedNic.outputs.nicId
          properties:{
            primary: false
          }
        }
      ]:[
        {
          id: untrustedNic.outputs.nicId
          properties:{
            primary: true
          }
        }
      ]
    }
  }
  plan: {
    name: freebsdImage.sku
    publisher: freebsdImage.publisher
    product: freebsdImage.offer
  }
}

// Script arguments 10-15, appended after the password (argument 9):
// - 10-12 (GLB local VXLAN endpoint, GLB frontend IP, test app rules 1/0) for
//   the Gateway Load Balancer roles.
// - 13 (OpnConfigURI, base URI of the config XMLs) when set.
// - 14 (Run Command support 1/0) when it is turned off: the script
//   defaults to 1, so the command line of a default deployment is unchanged.
// - 15 (InboundDNATTarget, Active-Active example inbound DNAT target IP) when set.
// An argument is passed when it or a later one is needed; earlier arguments
// that aren't needed are passed empty (14 as its value) to keep the positions.
var glbScriptArgs = empty(ShellScriptObj.?GLBIP ?? '') ? '' : ' "${ShellScriptObj.?LocalIP ?? ''}" "${ShellScriptObj.?GLBIP ?? ''}" "${ShellScriptObj.?GLBTestApp ?? '0'}"'
var runCommandOff = (ShellScriptObj.?RunCommand ?? '1') == '0'
var configUri = ShellScriptObj.?OpnConfigURI ?? ''
var inboundDnatTarget = ShellScriptObj.?InboundDNATTarget ?? ''
var passArg15 = !empty(inboundDnatTarget)
var passArg14 = runCommandOff || passArg15
var passArg13 = !empty(configUri) || passArg14
var passArg10 = !empty(glbScriptArgs) || passArg13
var extraScriptArgs = '${passArg10 ? (empty(glbScriptArgs) ? ' "" "" ""' : glbScriptArgs) : ''}${passArg13 ? ' "${configUri}"' : ''}${passArg14 ? ' "${runCommandOff ? '0' : '1'}"' : ''}${passArg15 ? ' "${inboundDnatTarget}"' : ''}'

resource vmext 'Microsoft.Compute/virtualMachines/extensions@2023-07-01' = {
  parent: OPNsense
  name: 'CustomScript'
  location: Location
  tags: tagsByType[?'Microsoft.Compute/virtualMachines'] ?? {}
  properties: {
    publisher: 'Microsoft.OSTCExtensions'
    type: 'CustomScriptForLinux'
    typeHandlerVersion: '1.5'
    autoUpgradeMinorVersion: false
    // No fileUris: CustomScriptForLinux 1.x (the only version supported on
    // FreeBSD) crashes on Python >= 3.11 when post-processing downloaded files
    // (open(..., 'rU')). The command downloads the script itself instead.
    // The extension runs the command without a shell, hence the sh -c wrapper.
    // Every argument is quoted so empty ones (e.g. ELB IP for TwoNics) keep
    // their position; otherwise later arguments such as the password shift.
    // Arguments 10-15 come from extraScriptArgs (see there).
    settings: {}
    protectedSettings: {
      commandToExecute: '/bin/sh -c \'fetch -q "${OPNScriptURI}${ShellScriptName}" && exec sh "${ShellScriptName}" "${ShellScriptObj.OpnScriptURI}" "${ShellScriptObj.OpnVersion}" "${ShellScriptObj.WALinuxVersion}" "${ShellScriptObj.OpnType}" "${!empty(ShellScriptObj.TrustedSubnetName) ? cidrHost(contains(trustedSubnet.properties, 'addressPrefixes') ? trustedSubnet.properties.addressPrefixes[0] : trustedSubnet.properties.addressPrefix, 0) : ''}" "${!empty(ShellScriptObj.WindowsSubnetName) ? contains(windowsvmsubnet.properties, 'addressPrefixes') ? windowsvmsubnet.properties.addressPrefixes[0] : windowsvmsubnet.properties.addressPrefix : '1.1.1.1/32'}" "${ShellScriptObj.publicIPAddress}" "${ShellScriptObj.opnSenseSecondarytrustedNicIP}" "${OpnSensePasswordB64}"${extraScriptArgs}\''
    }
  }
}

output untrustedNicIP string = untrustedNic.outputs.nicIP
output trustedNicIP string = multiNicSupport == true ? trustedNic.outputs.nicIP : ''
output untrustedNicProfileId string = untrustedNic.outputs.nicIpConfigurationId
