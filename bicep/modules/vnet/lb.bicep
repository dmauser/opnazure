param lbName string
param frontendIPConfigurations array = []
param backendAddressPools array = []
param loadBalancingRules array = []
param outboundRules array = []
param inboundNatRules array = []
param probe array = []
param Location string = resourceGroup().location
@sys.description('Load balancer SKU: Standard, or Gateway for the Gateway Load Balancer scenario.')
@allowed([
  'Standard'
  'Gateway'
])
param skuName string = 'Standard'

@sys.description('Tags for the resource.')
param tags object = {}

resource lb 'Microsoft.Network/loadBalancers@2023-05-01' = {
  name: lbName
  location: Location
  tags: tags
  sku: {
    name: skuName
    tier: 'Regional'
  }
  properties:{
    frontendIPConfigurations: frontendIPConfigurations
    backendAddressPools: backendAddressPools
    loadBalancingRules: loadBalancingRules
    inboundNatRules: inboundNatRules
    probes: probe
    outboundRules: outboundRules
  }
}

output backendAddressPools array = lb.properties.backendAddressPools
output frontendIP object = lb.properties.frontendIPConfigurations[0].properties
output inboundNatRules array = lb.properties.inboundNatRules
