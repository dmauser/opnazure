// Attaches a route table to an existing subnet, keeping the subnet's other
// properties (prefix, NSG, delegations, service endpoints, NAT gateway, ...).
// A subnet PUT replaces the whole subnet, so the current properties (read by the
// caller from an `existing` reference) are sent back, minus the read-only ones.
// A route table the subnet already has (one that is not ours) is kept.

@sys.description('Subnet name as <vnet>/<subnet>.')
param subnetName string

@sys.description('Current properties of the subnet (existing resource .properties).')
param subnetProperties object

@sys.description('Resource ID of the route table to attach.')
param routeTableId string

var readOnlyProperties = [
  'provisioningState'
  'ipConfigurations'
  'ipConfigurationProfiles'
  'privateEndpoints'
  'resourceNavigationLinks'
  'serviceAssociationLinks'
  'purpose'
]
var writableProperties = toObject(filter(items(subnetProperties), p => !contains(readOnlyProperties, p.key)), p => p.key, p => p.value)
var hasOtherRouteTable = contains(subnetProperties, 'routeTable') && toLower(subnetProperties.routeTable.id) != toLower(routeTableId)

resource subnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' = {
  name: subnetName
  properties: union(writableProperties, {
    routeTable: hasOtherRouteTable ? subnetProperties.routeTable : {
      id: routeTableId
    }
  })
}

@sys.description('True when the subnet uses the given route table (false: it kept its own).')
output attached bool = !hasOtherRouteTable
@sys.description('Route table the subnet uses after the deployment.')
output routeTableId string = hasOtherRouteTable ? subnetProperties.routeTable.id : routeTableId
