param vnetAddressSpace array
param vnetName string
param subnets array
param location string = resourceGroup().location

@sys.description('Tags for the resource.')
param tags object = {}

resource vnet 'Microsoft.Network/virtualNetworks@2023-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace:{
      addressPrefixes: vnetAddressSpace
    }
    subnets: subnets
  }
}

output vnetId string = vnet.id
output vnetName string = vnet.name
output vnetSubnets array = vnet.properties.subnets
