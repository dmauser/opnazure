// Storage for the scale-set config sync (UseScaleSet): one private container
// that holds the shared OPNsense config.xml. Blob versioning keeps every
// uploaded config, so a bad change can be rolled back from the portal.
param storageAccountName string
param containerName string = 'opnsense-config'
param Location string = resourceGroup().location
@sys.description('Tags for the storage account.')
param tags object = {}

resource sa 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageAccountName
  location: Location
  tags: tags
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    allowBlobPublicAccess: false
    // The instances authenticate with a service SAS signed by the account key.
    allowSharedKeyAccess: true
    accessTier: 'Hot'
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: sa
  name: 'default'
  properties: {
    isVersioningEnabled: true
  }
}

resource container 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = {
  parent: blobService
  name: containerName
  properties: {
    publicAccess: 'None'
  }
}

output storageAccountName string = sa.name
output containerName string = container.name
output containerUrl string = '${sa.properties.primaryEndpoints.blob}${container.name}'
