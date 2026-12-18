// Reads the current marketplace agreement for a VM image plan (works even if not yet accepted).
targetScope = 'subscription'

param publisher string
param product string
param plan string

resource agreement 'Microsoft.MarketplaceOrdering/offerTypes/publishers/offers/plans/agreements@2021-01-01' existing = {
  name: 'virtualmachine/${publisher}/${product}/${plan}/current'
}

output properties object = agreement.properties
