// Static addresses in the trusted subnet for the Gateway Load Balancer scenario.
// The OPNsense configs need them at deploy time (VXLAN local/remote endpoints, HA
// sync peer), so the GLB frontend and both NVA trusted NICs are pinned instead of
// relying on DHCP allocation order. Looked up in a module (not in main.bicep) so the
// subnet is read after a new VNet has been created.
// cidrHost(prefix, 0) is Azure's gateway (.1); Azure reserves .1-.3, so the first
// assignable address is cidrHost(prefix, 3).
// Example 10.0.1.0/24: gateway 10.0.1.1, GLB 10.0.1.4, Primary 10.0.1.5, Secondary 10.0.1.6.

@sys.description('Trusted subnet as <vnet>/<subnet>.')
param trustedSubnetName string

resource trustedSubnet 'Microsoft.Network/virtualNetworks/subnets@2023-05-01' existing = {
  name: trustedSubnetName
}

var prefix = contains(trustedSubnet.properties, 'addressPrefixes') ? trustedSubnet.properties.addressPrefixes[0] : trustedSubnet.properties.addressPrefix

output trustedGateway string = cidrHost(prefix, 0)
output glbFrontendIP string = cidrHost(prefix, 3)
output primaryTrustedIP string = cidrHost(prefix, 4)
output secondaryTrustedIP string = cidrHost(prefix, 5)
