param nsgName string
param securityRules array = []
param Location string = resourceGroup().location
@sys.description('Tags for the resource.')
param tags object = {}

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-05-01' = {
  name: nsgName
  location: Location
  tags: tags
  properties: {
    securityRules: securityRules
  }
}
output nsgID string = nsg.id
