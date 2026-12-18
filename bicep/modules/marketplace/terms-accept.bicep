// Accepts the marketplace terms for a VM image plan in the current subscription
// (same as `az vm image terms accept`: send back the current agreement with accepted = true).
targetScope = 'subscription'

param publisher string
param product string
param plan string

@sys.description('Current agreement properties, from terms-read.bicep')
param current object

resource agreement 'Microsoft.MarketplaceOrdering/offerTypes/publishers/offers/plans/agreements@2021-01-01' = {
  name: 'virtualmachine/${publisher}/${product}/${plan}/current'
  properties: union(current, {
    accepted: true
  })
}
