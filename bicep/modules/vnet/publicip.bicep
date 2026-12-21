param publicipName string
param publicipsku object
param publicipproperties object
param location string = resourceGroup().location
@sys.description('Availability zones of the public IP; [\'1\', \'2\', \'3\'] = zone-redundant. Empty = the platform default.')
param zones array = []

@sys.description('Tags for the resource.')
param tags object = {}

resource publicip 'Microsoft.Network/publicIPAddresses@2023-05-01' = {
  name: publicipName
  location: location
  tags: tags
  sku: publicipsku
  zones: empty(zones) ? null : zones
  properties: publicipproperties
}
output publicipId string = publicip.id
output publicipAddress string = publicip.properties.ipAddress
