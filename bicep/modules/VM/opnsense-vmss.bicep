// OPNsense Active-Active as a scale set (UseScaleSet): Flexible orchestration,
// identical instances, each with an untrusted NIC (external LB pools) and a
// trusted NIC (internal LB pool). Every instance runs configureopnsense.sh with
// role VMSS and keeps its config in step through the config-sync blob.
// The NIC and extension settings follow modules/VM/opnsense.bicep: keep them in step.
param vmssName string
@minValue(1)
param instanceCount int = 2
param virtualMachineSize string
@sys.description('Computer name prefix of the instances (Azure appends 6 characters).')
param computerNamePrefix string
param untrustedSubnetId string
param trustedSubnetId string
param nsgId string = ''
@sys.description('External LB backend pools of the untrusted NIC (traffic pool and WebGUI NAT pool).')
param externalBackendPoolIds array
param internalBackendPoolId string
param TempUsername string
@secure()
param TempPassword string
param OPNScriptURI string
param ShellScriptName string
param ShellScriptObj object
@sys.description('Base64 of the OPNsense root password (script argument 9).')
@secure()
param OpnSensePasswordB64 string = ''
@sys.description('Config-sync storage account and container (modules/storage/configsync.bicep).')
param configSyncStorageAccountName string
param configSyncContainerName string
@sys.description('Expiry of the config-sync SAS token (ISO 8601).')
param configSyncSasExpiry string
param freebsdImage object
param Location string = resourceGroup().location
@sys.description('Spread the instances over availability zones 1-3.')
param useZones bool = false
param useSpot bool = false
param tagsByType object = {}
param osDiskType string = 'Premium_LRS'
param acceleratedNetworking bool = false

resource trustedSubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = {
  name: ShellScriptObj.TrustedSubnetName
}

resource windowsvmsubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = if (!empty(ShellScriptObj.WindowsSubnetName)) {
  name: ShellScriptObj.WindowsSubnetName
}

resource configSyncStorage 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: configSyncStorageAccountName
}

// Service SAS on the container: read, create, write (no list, no delete).
var configSyncSas = configSyncStorage.listServiceSas('2023-05-01', {
  canonicalizedResource: '/blob/${configSyncStorageAccountName}/${configSyncContainerName}'
  signedResource: 'c'
  signedPermission: 'rcw'
  signedExpiry: configSyncSasExpiry
  signedProtocol: 'https'
}).serviceSasToken
var configSyncUrl = '${configSyncStorage.properties.primaryEndpoints.blob}${configSyncContainerName}?${configSyncSas}'

var trustedGateway = cidrHost(contains(trustedSubnet.properties, 'addressPrefixes') ? trustedSubnet.properties.addressPrefixes[0] : trustedSubnet.properties.addressPrefix, 0)
var windowsPrefix = !empty(ShellScriptObj.WindowsSubnetName) ? (contains(windowsvmsubnet.properties, 'addressPrefixes') ? windowsvmsubnet.properties.addressPrefixes[0] : windowsvmsubnet.properties.addressPrefix) : '1.1.1.1/32'

// Arguments 1-9 as for the VMs, then 10-12 empty (GLB only), 13 config URI,
// 14 Run Command, 15 inbound DNAT target, 16 config-sync container URL + SAS.
var scriptArgs = '"${ShellScriptObj.OpnScriptURI}" "${ShellScriptObj.OpnVersion}" "${ShellScriptObj.WALinuxVersion}" "VMSS" "${trustedGateway}" "${windowsPrefix}" "${ShellScriptObj.publicIPAddress}" "" "${OpnSensePasswordB64}" "" "" "" "${ShellScriptObj.?OpnConfigURI ?? ''}" "${ShellScriptObj.?RunCommand ?? '1'}" "${ShellScriptObj.?InboundDNATTarget ?? ''}" "${configSyncUrl}"'

resource vmss 'Microsoft.Compute/virtualMachineScaleSets@2024-07-01' = {
  name: vmssName
  location: Location
  tags: tagsByType[?'Microsoft.Compute/virtualMachineScaleSets'] ?? {}
  zones: useZones ? [
    '1'
    '2'
    '3'
  ] : null
  sku: {
    name: virtualMachineSize
    tier: 'Standard'
    capacity: instanceCount
  }
  plan: {
    name: freebsdImage.sku
    publisher: freebsdImage.publisher
    product: freebsdImage.offer
  }
  properties: {
    orchestrationMode: 'Flexible'
    platformFaultDomainCount: 1
    zoneBalance: useZones ? false : null
    upgradePolicy: {
      mode: 'Manual'
    }
    virtualMachineProfile: {
      priority: useSpot ? 'Spot' : null
      evictionPolicy: useSpot ? 'Deallocate' : null
      billingProfile: useSpot ? {
        maxPrice: -1
      } : null
      osProfile: {
        computerNamePrefix: computerNamePrefix
        adminUsername: TempUsername
        adminPassword: TempPassword
      }
      diagnosticsProfile: {
        bootDiagnostics: {
          enabled: true
        }
      }
      storageProfile: {
        osDisk: {
          createOption: 'FromImage'
          deleteOption: 'Delete'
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
        networkApiVersion: '2022-11-01'
        networkInterfaceConfigurations: [
          {
            name: '${vmssName}-Untrusted-NIC'
            properties: {
              primary: true
              enableIPForwarding: true
              enableAcceleratedNetworking: acceleratedNetworking
              deleteOption: 'Delete'
              networkSecurityGroup: empty(nsgId) ? null : {
                id: nsgId
              }
              ipConfigurations: [
                {
                  name: 'ipconfig1'
                  properties: {
                    primary: true
                    privateIPAddressVersion: 'IPv4'
                    subnet: {
                      id: untrustedSubnetId
                    }
                    loadBalancerBackendAddressPools: [for id in externalBackendPoolIds: {
                      id: id
                    }]
                  }
                }
              ]
            }
          }
          {
            name: '${vmssName}-Trusted-NIC'
            properties: {
              primary: false
              enableIPForwarding: true
              enableAcceleratedNetworking: acceleratedNetworking
              deleteOption: 'Delete'
              networkSecurityGroup: empty(nsgId) ? null : {
                id: nsgId
              }
              ipConfigurations: [
                {
                  name: 'ipconfig1'
                  properties: {
                    primary: true
                    privateIPAddressVersion: 'IPv4'
                    subnet: {
                      id: trustedSubnetId
                    }
                    loadBalancerBackendAddressPools: [
                      {
                        id: internalBackendPoolId
                      }
                    ]
                  }
                }
              ]
            }
          }
        ]
      }
      extensionProfile: {
        extensions: [
          {
            name: 'CustomScript'
            properties: {
              publisher: 'Microsoft.OSTCExtensions'
              type: 'CustomScriptForLinux'
              typeHandlerVersion: '1.5'
              autoUpgradeMinorVersion: false
              // As in opnsense.bicep: no fileUris (CustomScriptForLinux 1.x breaks
              // on Python >= 3.11), sh -c wrapper, every argument quoted.
              settings: {}
              protectedSettings: {
                commandToExecute: '/bin/sh -c \'fetch -q "${OPNScriptURI}${ShellScriptName}" && exec sh "${ShellScriptName}" ${scriptArgs}\''
              }
            }
          }
        ]
      }
    }
  }
}

output vmssName string = vmss.name
output vmssId string = vmss.id
