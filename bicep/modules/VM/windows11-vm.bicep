param trustedSubnetId string
param publicIPId string
param virtualMachineName string
@sys.description('Windows computer name (15 characters at most).')
param computerName string = 'win11-mgmt'
param TempUsername string
@secure()
param TempPassword string
param virtualMachineSize string
param nsgId string
param Location string = resourceGroup().location
@sys.description('Tags per resource type, for example {"Microsoft.Compute/virtualMachines": {...}}.')
param tagsByType object = {}

var trustedNicName = '${virtualMachineName}-NIC'

module trustedNic '../vnet/nic.bicep' = {
  name: trustedNicName
  params:{
    Location: Location
    nicName: trustedNicName
    subnetId: trustedSubnetId
    publicIPId: publicIPId
    enableIPForwarding: false
    nsgId: nsgId
    tags: tagsByType[?'Microsoft.Network/networkInterfaces'] ?? {}
  }
}

resource windows11 'Microsoft.Compute/virtualMachines@2023-07-01' = {
  name: virtualMachineName
  location: Location
  tags: tagsByType[?'Microsoft.Compute/virtualMachines'] ?? {}
  properties: {
    osProfile: {
      computerName: computerName
      adminUsername: TempUsername
      adminPassword: TempPassword
    }
    hardwareProfile: {
      vmSize: virtualMachineSize
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
    storageProfile: {
      osDisk: {
        createOption: 'FromImage'
      }
      imageReference: {
        publisher: 'MicrosoftWindowsDesktop'
        offer: 'windows-11'
        sku: 'win11-25h2-pro'
        version: 'latest'
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: trustedNic.outputs.nicId
          properties:{
            primary: true
          }
        }
      ]
    }
  }
}

output untrustedNicIP string = trustedNic.outputs.nicIP
