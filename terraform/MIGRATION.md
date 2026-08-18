# Bicep → Terraform migration notes

This document lives next to the generated Terraform so the four points from
the task brief can be checked off directly against the code:

1. Clean module boundaries (a)
2. `dependsOn` → Terraform implicit graph mapping, with the remaining
   explicit `depends_on` calls flagged (b)
3. `param` / `@allowed` / `@secure` → `variable` blocks with `validation` (c)
4. Bicep declarative-deploy vs. Terraform plan/apply/state reconciliation (d)

---

## 1. Module boundaries

The Terraform tree mirrors `bicep/modules/*` one-for-one and adds two things
the Bicep didn't need:

| Bicep module                            | Terraform module              |
|-----------------------------------------|-------------------------------|
| `bicep/modules/vnet/nsg.bicep`          | `terraform/modules/nsg`       |
| `bicep/modules/vnet/vnet.bicep` + `subnet.bicep` | `terraform/modules/vnet` |
| `bicep/modules/vnet/publicip.bicep`     | `terraform/modules/publicip`  |
| `bicep/modules/vnet/nic.bicep`          | `terraform/modules/nic`       |
| `bicep/modules/vnet/lb.bicep`           | `terraform/modules/lb`        |
| `bicep/modules/vnet/routetable.bicep` + `routetableroutes.bicep` | `terraform/modules/routetable` |
| `bicep/modules/VM/opnsense.bicep`       | `terraform/modules/opnsense-vm` |
| `bicep/modules/resource-group/rg.bicep` | inline `azurerm_resource_group` at root |
| `bicep/modules/VM/windows11-vm.bicep`   | *not ported* — gated by `var.deploy_windows` with a validation that forbids `true` for now |

Each module has its own `main.tf`, `variables.tf`, `outputs.tf`, and
`versions.tf` (matching provider constraints to the root). No cross-module
value is passed through a global — everything flows through module inputs and
outputs, which is what gives us the dependency guarantees below.

---

## 2. `dependsOn` → implicit graph, and where explicit `depends_on` remains

### The rule

**Bicep** requires `dependsOn` any time an implicit reference (a
`resourceId(...)` / `.id` / `.outputs.foo` interpolation) is missing but the
Azure Resource Manager provisioning order still matters.

**Terraform** builds the DAG automatically from every attribute reference. A
reference to `module.foo.bar` or `azurerm_x.y.id` is an edge — there is no
need to restate that edge with `depends_on`.

You still need `depends_on` in Terraform when:
- A resource has a *runtime* dependency on another resource that isn't
  encoded in any attribute (e.g. "this VM cannot be created until a
  marketplace agreement exists"), OR
- A resource depends on the *existence* of another whose value it doesn't
  reference (e.g. side-effect resources like role assignments needed before
  data plane calls).

### Line-by-line mapping from `bicep/main.bicep`

| Bicep block | Bicep `dependsOn` entries | Terraform equivalent | Explicit `depends_on` still needed? |
|-------------|---------------------------|----------------------|--------------------------------------|
| `module vnet` | *(none, but referenced by everything)* | `module "vnet"` | No — every consumer reads `local.trusted_subnet_id` / `local.untrusted_subnet_id`, both derived from `module.vnet[0].subnets[...]`. |
| `module elb` | `[vnet, nsgopnsense, publicip]` | `module "elb"` reads `module.publicip.id` and `local.trusted_subnet_id`. `nsgopnsense` was noise (elb doesn't need NSG). | No. |
| `module ilb` | `[vnet, nsgopnsense, publicip]` | `module "ilb"` reads `local.trusted_subnet_id`. `nsgopnsense`/`publicip` were noise. | No. |
| `module opnSenseSecondary` | `[vnet, untrustedSubnet, trustedSubnet, windowsvmsubnet]` | `module "opnsense_secondary"` reads subnet IDs, LB pool IDs, LB NAT IDs, NSG ID. All become graph edges. | Yes — only for `azurerm_marketplace_agreement.freebsd` (see below). |
| `module opnSensePrimary` | `[vnet]` | `module "opnsense_primary"` reads Secondary's `trusted_nic_private_ip`, which forces Secondary → Primary ordering implicitly. | Yes — only for `azurerm_marketplace_agreement.freebsd`. |
| `module opnSenseTwoNics` | `[vnet, trustedSubnet]` | Same story — reads subnet IDs and public IP ID. | Yes — only for `azurerm_marketplace_agreement.freebsd`. |
| `nic` inline LB / NSG / PIP refs | Encoded inside `ipConfigurations` | Split into `azurerm_network_interface_security_group_association`, `..._backend_address_pool_association`, `..._nat_rule_association`. Each association resource references both endpoints, so the graph has edges NIC → association → LB/NSG/PIP with correct destroy ordering. | No. |
| `resource vmext` (CustomScriptForLinux) | Implicit (child of VM) | `azurerm_virtual_machine_extension.custom_script` references `azurerm_linux_virtual_machine.this.id`. | No. |

### The (small) list of explicit `depends_on` blocks in the code

```156:157:terraform/main.tf
  # See EXPLICIT depends_on FLAG for marketplace agreement above.
  depends_on = [azurerm_marketplace_agreement.freebsd]
```

```286:287:terraform/main.tf
  depends_on = [azurerm_marketplace_agreement.freebsd]
```

```322:325:terraform/main.tf
  # Secondary NIC IP is already an implicit input above, so no extra
  # depends_on is needed for that ordering — kept only for the marketplace
  # agreement.
  depends_on = [azurerm_marketplace_agreement.freebsd]
```

All three point to the same target and same reason:
`azurerm_marketplace_agreement.freebsd` doesn't appear anywhere in the VM
resource's arguments, but the VM creation call to ARM will fail with
`MarketplacePurchaseEligibilityFailed` if the agreement isn't already
accepted. This is the single class of "runtime-only" dependency in this
project, and it's flagged with a comment.

### Explicit `depends_on` blocks we consciously *avoided*

The Bicep template has three route-table / windows-vm modules chained by
`dependsOn: [opnSenseSecondary, opnSensePrimary, opnSenseTwoNics]`. That
Bicep chain is a false ordering — those resources have no ARM-level
dependency on the VMs; the author added it to make the deployment slot in
after the VMs settle. In Terraform we do not carry this over: the Windows VM
isn't ported, and if you re-add it later, its dependency graph should be
driven by the subnet ID it needs, not by the OPNsense VM lifecycle.

---

## 3. Parameters → `variable` blocks with validation

Every Bicep `param` in `bicep/main.bicep` (and each module) has a Terraform
equivalent in `terraform/variables.tf` or the corresponding module's
`variables.tf`. Bicep decorators map like this:

| Bicep decorator | Terraform equivalent |
|-----------------|----------------------|
| `@allowed([...])` | `validation { condition = contains([...], var.x) }` |
| `@secure()` | `sensitive = true` |
| `@sys.description(...)` | `description = "..."` |
| implied type (`string`, `array`, `bool`, `object`) | explicit `type = string / list(...) / bool / object({...})` |
| default value `= x` | `default = x` |
| implicit "must be a CIDR" from Bicep intent | `validation { condition = can(cidrnetmask(var.x)) }` |

Concrete examples:

- `scenarioOption` (Bicep `@allowed(['Active-Active','TwoNics'])`) →
  ```hcl
  validation {
    condition     = contains(["Active-Active", "TwoNics"], var.scenario)
    error_message = "scenario must be one of: Active-Active, TwoNics (matches Bicep @allowed)."
  }
  ```
- `PublicIPAddressSku` (Bicep `@allowed(['Basic','Standard'])`) → same pattern.
- `WinPassword` (Bicep `@secure()`) — the field survives in the OPNsense VM
  module's `admin_password` as `sensitive = true`. Root-level Win user/password
  are omitted because the Windows VM path isn't ported.
- `VNETAddress`, `UntrustedSubnetCIDR`, `TrustedSubnetCIDR`, `DeployWindowsSubnet`
  — get `can(cidrnetmask(...))` validators.
- `virtualMachineSize` — validator `can(regex("^Standard_", var.virtual_machine_size))`.

`var.deploy_windows` is intentionally validated to only accept `false` so a
future contributor gets a clear error message rather than a silent no-op
until the module is built.

---

## 4. Bicep declarative-deploy vs. Terraform plan/apply/state

The two systems disagree in three practical ways that this migration reconciles.

### 4.1 `guid()` and other stateless-deterministic Bicep functions

Bicep can call `guid(subscription().id, resourceGroup().id)` for a
per-subscription, per-RG stable value on every deploy — no state needed.

Terraform has no equivalent. We use `random_password` with a `keepers` map
tied to `var.virtual_machine_name`:

```66:79:terraform/main.tf
resource "random_password" "opnsense" {
  length      = 32
  special     = true
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
  min_special = 2

  keepers = {
    # Regenerate only when the VM name changes (i.e. a new deployment).
    virtual_machine_name = var.virtual_machine_name
  }
}
```

Idempotency contract: as long as `var.virtual_machine_name` doesn't change,
`terraform plan` will show `random_password.opnsense` unchanged. Losing state
regenerates it, which would trigger a VM replacement — the same failure mode
you'd have losing a Key Vault reference in Bicep, so this is acceptable.

### 4.2 CustomScript extension re-runs on parameter drift

Bicep re-emits `CustomScriptForLinux` on every deploy. If any input changes,
ARM re-runs the script. This is fine for a fresh VM but destructive on an
existing one.

Terraform stores the full `settings` JSON in state. `terraform plan` will
show a diff on this exact field whenever any bootstrap variable (`opn_type`,
`opn_version`, subnet CIDRs, etc.) changes, and `apply` will re-run the
script the same way Bicep would.

We treat the extension as *replaceable* rather than adding
`lifecycle { ignore_changes = [settings] }`, because that would silently
break `terraform apply` after upgrading `opn_version`. If you want to freeze
it after the first apply, add:

```hcl
lifecycle { ignore_changes = [settings, protected_settings] }
```
to `azurerm_virtual_machine_extension.custom_script` in
`terraform/modules/opnsense-vm/main.tf`.

### 4.3 The `existing` resource pattern

Bicep uses `resource untrustedSubnet '...' existing = { ... }` to reference
a subnet in an existing VNet without creating it. Terraform uses `data`
sources; those are read at plan time, so if the subnet doesn't yet exist,
`terraform plan` fails with a clear error (whereas Bicep would happily
compile). This is a *feature* — you want the failure at plan time.

Wired in `terraform/main.tf`:

```168:184:terraform/main.tf
data "azurerm_virtual_network" "existing" {
  count               = local.use_existing_virtual_network ? 1 : 0
  name                = var.virtual_network_name
  resource_group_name = local.existing_vnet_rg
}

data "azurerm_subnet" "untrusted" {
  count                = local.use_existing_virtual_network ? 1 : 0
  name                 = var.existing_untrusted_subnet_name
  virtual_network_name = data.azurerm_virtual_network.existing[0].name
  resource_group_name  = local.existing_vnet_rg
}

data "azurerm_subnet" "trusted" {
  count                = local.use_existing_virtual_network ? 1 : 0
  name                 = var.existing_trusted_subnet_name
  virtual_network_name = data.azurerm_virtual_network.existing[0].name
  resource_group_name  = local.existing_vnet_rg
}
```

### 4.4 Resource group ownership

Bicep expects the RG to already exist (deployment scope is
`resourceGroup()`). This Terraform config *creates* the RG so a first-time
apply works from an empty subscription. If you already have an RG, either:
- change `azurerm_resource_group.this` to a `data "azurerm_resource_group" "this"` block, or
- `terraform import azurerm_resource_group.this /subscriptions/.../resourceGroups/<name>` before the first apply.

### 4.5 Marketplace agreement idempotency

`azurerm_marketplace_agreement` is idempotent server-side; running `apply`
against an already-accepted agreement is a no-op that also *imports* it into
state on second plan. If you already accepted it via `az vm image terms
accept`, either:
- let Terraform "adopt" it on the first apply (safe, agreement is
  subscription-scoped and terminating it just re-opens the popup for the
  next deploy), or
- `terraform import azurerm_marketplace_agreement.freebsd /subscriptions/<sub>/providers/Microsoft.MarketplaceOrdering/agreements/default/publishers/thefreebsdfoundation/offers/freebsd-14_1/plans/14_1-release-amd64-gen2-zfs` if you want to be explicit.

---

## Green-plan checklist

### Offline (mocked, already green)

```bash
cd terraform
terraform init
terraform validate
terraform test    # runs tests/mock.tftest.hcl
```

`tests/mock.tftest.hcl` uses Terraform's built-in `mock_provider` (the moral
equivalent of an "azapi mock" for the azurerm provider) and asserts:

1. `TwoNics` scenario plans cleanly and creates exactly the expected module
   set: `opnsense_twonics` present, no LBs, no Primary/Secondary.
2. `Active-Active` scenario plans cleanly and creates both LBs plus
   `opnsense_primary` and `opnsense_secondary`.
3. `scenario = "SomethingElse"` is rejected by the `@allowed`-equivalent
   validation block on `var.scenario`.

Latest run: `Success! 3 passed, 0 failed.`

### Real subscription

Same three commands as above, minus the `-mock-provider` machinery, and:

1. Azure CLI is installed and `az login` has run (`az account show` returns
   the intended subscription).
2. `terraform.tfvars` exists with at least `virtual_machine_name` set.
3. Your subscription has quota for one (`TwoNics`) or two
   (`Active-Active`) `Standard_B2s` VMs in the target region.
4. The FreeBSD marketplace agreement is either accepted already (Terraform
   will adopt it) or will be accepted by
   `azurerm_marketplace_agreement.freebsd` on first apply.
