param subnetId string
param publicIPId string = ''
param enableIPForwarding bool = false
param nicName string
param nsgId string = ''
param loadBalancerBackendAddressPoolId string = ''
param loadBalancerInboundNatRules string = ''
param Location string = resourceGroup().location
@sys.description('Static private IP address. Empty (default) = dynamic.')
param privateIPAddress string = ''
@sys.description('Tags for the NIC.')
param tags object = {}
@sys.description('Enable accelerated networking (the VM size must support it).')
param enableAcceleratedNetworking bool = false

resource nic 'Microsoft.Network/networkInterfaces@2023-05-01' = {
  name: nicName
  location: Location
  tags: tags
  properties: {
    enableAcceleratedNetworking: enableAcceleratedNetworking
    enableIPForwarding: enableIPForwarding
    networkSecurityGroup:{
      id: nsgId
    }
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: subnetId
          }
          privateIPAllocationMethod: empty(privateIPAddress) ? 'Dynamic' : 'Static'
          privateIPAddress: empty(privateIPAddress) ? null : privateIPAddress
          publicIPAddress: first(publicIPId) == '/' ? {
            id: publicIPId
          }:null
          loadBalancerBackendAddressPools: first(loadBalancerBackendAddressPoolId) == '/' ? [
            {
              id: loadBalancerBackendAddressPoolId
            }
          ]:null
          loadBalancerInboundNatRules: first(loadBalancerInboundNatRules) == '/' ? [
            {
              id: loadBalancerInboundNatRules
            }
          ]:null
        }
      }
    ]
  }
}

output nicName string = nic.name
output nicId string = nic.id
output nicIP string = nic.properties.ipConfigurations[0].properties.privateIPAddress
output nicIpConfigurationId string = nic.properties.ipConfigurations[0].id
