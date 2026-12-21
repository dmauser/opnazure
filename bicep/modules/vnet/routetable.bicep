param rtName string
param location string = resourceGroup().location

@sys.description('Tags for the resource.')
param tags object = {}

resource rt 'Microsoft.Network/routeTables@2023-05-01' = {
  name: rtName
  location: location
  tags: tags
}
output routetableID string = rt.id
