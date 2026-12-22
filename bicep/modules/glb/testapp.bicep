// GatewayLoadBalancer scenario: optional test application (the "consumer").
//
// An Ubuntu VM serving a small web page on TCP 80 behind its own Standard public
// load balancer, in its own VNet. The load balancer frontend is chained to the
// Gateway Load Balancer, so every packet to and from the app goes through the
// OPNsense pair in VXLAN. The firewalls get pass rules for it (TCP 80 in on
// glbext, any in on glbint), so the app answers right after deployment.
//
// The web server is Python's http.server started by cloud-init: nothing is
// downloaded at deployment. The load balancer's outbound rule gives the VM
// internet access through the same chained frontend, so outbound traffic also
// goes through the firewalls (it arrives on glbint).

param Location string = resourceGroup().location
@sys.description('Frontend IP configuration ID of the Gateway Load Balancer to chain to.')
param gatewayLoadBalancerFrontendId string
@sys.description('Admin password of the Ubuntu VM (no SSH is exposed: the VM has no public IP and the NSG only allows TCP 80).')
@secure()
param adminPassword string
param namePrefix string = 'GLB-TestApp'
@sys.description('Address space of the test app VNet (/8 to /29).')
param vnetAddress string = '10.100.0.0/16'
param vmSize string = 'Standard_B1s'
@sys.description('Tags per resource type, for example {"Microsoft.Compute/virtualMachines": {...}}.')
param tagsByType object = {}

// Normalize the VNet prefix (10.100.1.0/16 -> 10.100.0.0/16); the app subnet is
// its first /24, or the whole VNet when that is a /24 or smaller.
var vnetCidr = parseCidr(vnetAddress)
var vnetPrefix = '${vnetCidr.network}/${vnetCidr.cidr}'
var subnetAddress = vnetCidr.cidr >= 24 ? vnetPrefix : cidrSubnet(vnetPrefix, 24, 0)

var lbName = '${namePrefix}-LoadBalance'

var cloudInit = '''#cloud-config
write_files:
  - path: /etc/systemd/system/testapp.service
    content: |
      [Unit]
      Description=OPNsense Gateway Load Balancer test app
      After=network-online.target
      [Service]
      ExecStart=/usr/bin/python3 -m http.server 80 --directory /var/www/testapp
      Restart=always
      [Install]
      WantedBy=multi-user.target
runcmd:
  - mkdir -p /var/www/testapp
  - echo "<html><body><h1>OPNsense Gateway Load Balancer test app</h1><p>Served by $(hostname). This request passed through the OPNsense firewalls in VXLAN.</p></body></html>" > /var/www/testapp/index.html
  - systemctl daemon-reload
  - systemctl enable --now testapp.service
'''

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-05-01' = {
  name: '${namePrefix}-NSG'
  location: Location
  tags: tagsByType[?'Microsoft.Network/networkSecurityGroups'] ?? {}
  properties: {
    securityRules: [
      {
        name: 'Allow-HTTP'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'Internet'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '80'
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-05-01' = {
  name: '${namePrefix}-VNET'
  location: Location
  tags: tagsByType[?'Microsoft.Network/virtualNetworks'] ?? {}
  properties: {
    addressSpace: {
      addressPrefixes: [
        vnetPrefix
      ]
    }
    subnets: [
      {
        name: 'App-Subnet'
        properties: {
          addressPrefix: subnetAddress
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

resource pip 'Microsoft.Network/publicIPAddresses@2023-05-01' = {
  name: '${namePrefix}-PublicIP'
  location: Location
  tags: tagsByType[?'Microsoft.Network/publicIPAddresses'] ?? {}
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

resource lb 'Microsoft.Network/loadBalancers@2023-05-01' = {
  name: lbName
  location: Location
  tags: tagsByType[?'Microsoft.Network/loadBalancers'] ?? {}
  sku: {
    name: 'Standard'
  }
  properties: {
    frontendIPConfigurations: [
      {
        name: 'frontend'
        properties: {
          publicIPAddress: {
            id: pip.id
          }
          // Chaining: traffic to and from this frontend goes through the Gateway LB.
          gatewayLoadBalancer: {
            id: gatewayLoadBalancerFrontendId
          }
        }
      }
    ]
    backendAddressPools: [
      {
        name: 'app'
      }
    ]
    probes: [
      {
        name: 'http'
        properties: {
          protocol: 'Tcp'
          port: 80
          intervalInSeconds: 5
          numberOfProbes: 2
        }
      }
    ]
    loadBalancingRules: [
      {
        name: 'http'
        properties: {
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', lbName, 'frontend')
          }
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', lbName, 'app')
          }
          probe: {
            id: resourceId('Microsoft.Network/loadBalancers/probes', lbName, 'http')
          }
          protocol: 'Tcp'
          frontendPort: 80
          backendPort: 80
          // Required: the outbound rule below uses the same frontend.
          disableOutboundSnat: true
        }
      }
    ]
    // Outbound internet access for the VM (it has no public IP). SNAT uses the
    // chained frontend, so the traffic goes through the Gateway LB as well.
    outboundRules: [
      {
        name: 'outbound'
        properties: {
          protocol: 'All'
          frontendIPConfigurations: [
            {
              id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', lbName, 'frontend')
            }
          ]
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', lbName, 'app')
          }
        }
      }
    ]
  }
}

resource nic 'Microsoft.Network/networkInterfaces@2023-05-01' = {
  name: '${namePrefix}-NIC'
  location: Location
  tags: tagsByType[?'Microsoft.Network/networkInterfaces'] ?? {}
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: vnet.properties.subnets[0].id
          }
          privateIPAllocationMethod: 'Dynamic'
          loadBalancerBackendAddressPools: [
            {
              id: lb.properties.backendAddressPools[0].id
            }
          ]
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2023-07-01' = {
  name: '${namePrefix}-VM'
  location: Location
  tags: tagsByType[?'Microsoft.Compute/virtualMachines'] ?? {}
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: toLower('${namePrefix}-VM')
      adminUsername: 'azureuser'
      adminPassword: adminPassword
      customData: base64(cloudInit)
      linuxConfiguration: {
        disablePasswordAuthentication: false
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: 'ubuntu-24_04-lts'
        sku: 'server'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

output url string = 'http://${pip.properties.ipAddress}/'
output publicIPAddress string = pip.properties.ipAddress
output vnetAddress string = vnetPrefix
output subnetAddress string = subnetAddress
