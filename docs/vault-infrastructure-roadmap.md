# YieldNest vault infrastructure roadmap

**Engineering research · 20 December 2026 · Proposed build order**

The goal is to launch a vault from reviewed components without writing new Solidity for every deployment. An engineer should be able to describe the mandate once, simulate the launch, verify the deployed configuration and monitor it against the same specification.

**First milestone** — reproduce an existing YieldNest vault on a fork using a configurable rate provider, the bounded oracle and a configuration SDK. Record every manual step and every difference from the approved configuration.

[Priorities](#engineering-priorities) · [Component inventory](#component-inventory) · [Risk controls](#risk-controls) · [Launch workflow](#repeatable-launch-workflow) · [Vault templates](#vault-templates) · [Repository layout](#suggested-repository-layout)

[Worked example — curator permissions, portfolio limits and configuration SDK](curator-mandates.md)

## Engineering priorities

Rank reflects reuse across vaults and engineering dependencies. Effort is relative. Any control required by a particular mandate becomes a launch prerequisite regardless of rank. A leveraged vault, for example, needs position accounting and debt limits before it accepts capital.

| Rank | Component | Reusability | Importance | Effort | Acceptance check |
|---:|---|---|---|---|---|
| 1 | Universal rate provider | Very high | Critical | Medium | Add a supported asset through configuration and verify its rate in base units. |
| 2 | Declarative configuration SDK | Very high | Critical | Medium–high | Generate a deterministic plan, Safe batch and readable policy diff from one specification. |
| 3 | Deployment and configuration verifier | Very high | Critical | Medium | Independently detect an incorrect implementation, unexpected role or changed rule. |
| 4 | Accounting safety and freshness | Very high | Critical | Medium | Detect stale NAV, cumulative drift and unexpected fee dilution. |
| 5 | Capital and liquidity limits | Very high | Critical | Low–medium | All entry paths share caps and executable limits match the views. |
| 6 | Monitoring and reconciliation | Very high | Critical | Medium | Independently reconcile NAV, debt and liquid assets and alert on discrepancies. |
| 7 | Guard V2 | Very high | High | Medium | Different curators can use the same selector under distinct mandates. |
| 8 | Keeper framework | Very high | High | Medium | A second executor can resume overdue maintenance safely. |
| 9 | Emergency controller | High | High | Medium | Revoke a curator and unwind affected positions during a simulated incident. |
| 10 | Economic risk engine | Very high | High | High | Revert an authorized batch that breaches loss or allocation limits. |
| 11 | Position accounting adapters | Very high | High | High | Reconcile collateral, debt and in-flight claims without double counting. |
| 12 | Universal lens and registry | High | High | Medium | Report units, liquidity, policy, governance and price health consistently. |
| 13 | Generalized fee engine | High | Medium | Medium | Reconcile fee shares through deposits, losses, recovery and mode changes. |
| 14 | Institutional access policies | High | Product-dependent | Medium | Test eligibility, expiry, transfers and exit rights across all routes. |
| 15 | Safe execution adapter | High | Product-dependent | Medium | Apply equivalent mandates to a Safe and a vault with distinct custody contexts. |

## Component inventory

Based on the local vault checkout at `22da295`, sibling projects and referenced periphery. Existing components still require release-specific verification. This inventory does not establish deployed versions, audit coverage or production readiness.

| Capability | Existing foundation | Remaining work |
|---|---|---|
| Vault and strategy primitives | [BaseVault](../src/BaseVault.sol), [Vault](../src/Vault.sol), [BaseStrategy](../src/strategy/BaseStrategy.sol) | Define supported combinations and shared lifecycle tests. |
| Multi-asset NAV | [VaultLib](../src/library/VaultLib.sol) sums registered token balances and optional native assets | Add freshness enforcement and explicit accounting for non-token positions. |
| Asset valuation | [Provider](../src/module/Provider.sol) and [IProvider](../src/interface/IProvider.sol) | Move protocol-specific routing and unit conversion into configurable sources. |
| Rate protection | Sibling `asset-rate-oracle` at `86bcab7` | Development version, unaudited. Validate integrations and recovery before production. |
| Transaction authorization | [Guard](../src/module/Guard.sol), [IValidator](../src/interface/IValidator.sol) | Add per-curator policies, numeric bounds, additive validation and settlement checks. |
| Fees and hooks | [FeeHooks](../src/hooks/FeeHooks.sol), [LinearWithdrawalFee](../src/module/LinearWithdrawalFee.sol), periphery MetaHooks and accounting guard | Verify callback order, fee scales, recipients and accounting transitions. |
| Flexible yield | Sibling `yieldnest-flex-strategy` | Reconcile external accounting, rewards and losses against the vault. |
| Exits | [Buffer](buffer.md) and sibling `yieldnest-vault-withdrawals` | Verify executable liquidity, queue liabilities, fulfillment and settlement pricing. |
| Launch and upgrades | Factory, [verification helpers](../script/verification), [upgrade scripts](../script/upgrades) | Replace vault-specific assumptions with independent checks against manifests. |
| Operations | Existing contract events and individual maintenance calls | Standardize scheduling, monitoring, incident response and reporting. |

## Risk controls

### Valuation and accounting

The bounded oracle protects one input. The provider converts it into the vault's unit of account. Position adapters measure what the vault owns and owes. The accounting guard checks the resulting share price and supply.

| Layer | Responsibility | Failure to test |
|---|---|---|
| Source | Read the underlying exchange rate, check freshness where applicable and document its scale | Stale, zero, reverting or mis-scaled price |
| Bounded oracle | Configure growth, margins, roll interval and independent upper and lower actions | Breach, missed snapshot, source replacement and guardian recovery |
| Rate provider | Route assets, normalize decimals, compose rates and define cross-check or fallback behavior | Circular dependencies, correlated fallback feeds and mismatched base assets |
| Position adapter | Report gross assets, liabilities, available liquidity, exposure and observation time | Hidden debt, overlapping collateral and a claim counted again after settlement |
| Accounting guard | Check per-update and cumulative NAV movement, accounting age, supply changes and expected fees | Small repeated deviations, stale cached exits and fees charged on principal |

The oracle exposes `getPrice(asset)` in source units. The vault consumes `getRate(asset)` in base-asset units per whole token. For a share worth 1.05 USDC with six-decimal USDC as base, the provider should return `1_050_000` regardless of share precision. Test this conversion separately from share issuance.

Track source freshness, the oracle checkpoint and the last successful vault accounting update independently. Reading a price does not roll the oracle snapshot. At the reviewed vault revision, [ProcessorStorage](../src/interface/IVault.sol) declares timestamps but the core accounting path does not maintain them.

### Execution and portfolio limits

The [production call study](vault-policy-study/results.md) supports starting with approvals, ERC-4626 operations, lending and swaps. See the [Guard V2 proposal](https://yieldnest-vault-call-explorer.calmradish.chatgpt.site/guard-v2/) for the authorization model.

| Boundary | Controls |
|---|---|
| Entry | Global and per-asset caps across deposit, mint and multi-asset entry. Reflect capacity in [ERC-4626](https://eips.ethereum.org/EIPS/eip-4626) limit views. |
| Before each call | Authenticate the strategist, target, selector and ETH value. Check fixed words with ANY, EQ, IN, RANGE and SELF. Require specialized validation for dynamic instructions. |
| Settlement | Measure actual input and output against independent prices, including decimals and rounding. Enforce allowance cleanup where required. |
| Portfolio | Check protocol and asset concentration, gross exposure, leverage, health factor, minimum liquid reserves and outstanding claims. |
| Batch | Verify final debt, repayments and aggregate loss. Preserve immediate checks on recipients and unsafe intermediate actions. |

### Operations and recovery

| Condition | Detect | Planned response |
|---|---|---|
| Overdue maintenance | Monitor snapshot age, accounting age and failed jobs | Retry through redundant executors. Restrict inflows and new risk when stale. |
| Oracle breach or outage | Compare raw, bounded and independent rates | Isolate affected routes. Review the source and reconcile NAV before resuming. |
| Liquidity shortfall | Compare executable reserves with outstanding claims | Refill the buffer or use the approved queue. Avoid settling against stale NAV. |
| Curator incident | Watch roles, approvals, rule changes and exposure | Disable the affected operator, review residual allowances and allow reviewed unwinds. |
| Unexpected upgrade or fee mint | Compare code hashes, governance state and independent share accounting | Escalate to the guardian and verify the recovery plan before reopening. |

These are proposed responses. The current [processor and accounting entry points](../src/BaseVault.sol) are separate from the pause on ordinary user flows. Test the actual permissions of every incident mode.

## Repeatable launch workflow

Keep versioned files for vault identity, assets, oracles, policies, risk limits, governance and withdrawals. The SDK should resolve chain-specific addresses, pin dependency versions and normalize human-readable quantities into contract units. An independent verifier should read the resulting chain state.

| Step | Evidence required |
|---|---|
| Validate | Supported template, asset ordering, decimals, rate dependencies, fee scales, withdrawal policy and approved limits |
| Plan | Deterministic deployment manifest, role matrix, effective permission diff and Safe or timelock transactions |
| Simulate | Fork execution covering initialization, fees, deposits, allocation, accounting, partial withdrawals, losses and recovery |
| Deploy | Atomic proxy initialization, correct upgrade authority, verified configuration and controlled bootstrap |
| Verify | Check implementations, proxy owners, timelocks, hook order, permissions, seed value and ownership. Confirm temporary privileges are gone. |
| Operate | Enable keepers, independent reconciliation, alert routing, dashboards and tested recovery procedures |
| Upgrade | Review ABI and storage changes, simulate against existing proxies, verify preserved state and publish release evidence |

Use the [repository configuration checklist](../AGENTS.md) for role and seeding details. For each template, require pinned builds, unit and fuzz tests, accounting invariants, fork tests, storage compatibility, gas regression checks and audit coverage mapped to the exact release. Follow [OpenZeppelin upgrade guidance](https://docs.openzeppelin.com/upgrades-plugins/writing-upgradeable).

## Vault templates

| Template | Components beyond shared deployment, governance and monitoring |
|---|---|
| Simple yield vault | Core, provider, accounting guard, fees and capacity limits |
| ERC-4626 aggregator | Bounded share rates, Guard, allocation caps and liquidity checks |
| Lending allocator | Position adapters, market permissions and exposure limits |
| Leveraged strategy | Lending stack, debt reconciliation, health factor and leverage enforcement |
| Multi-asset ETH vault | Composite rates, per-asset limits and buffer management |
| RWA vault | Flex accounting, eligibility, reporting cadence and asynchronous settlement |
| Institutional vault | Transfer and access policies, eligibility expiry, fee policy and investor reporting |
| Treasury | Safe adapter, operator policies and settlement checks |

## Suggested repository layout

Split packages where releases, audits or consumers differ. These names describe ownership boundaries. Several components can initially share a repository.

| Package | Responsibility | Direction |
|---|---|---|
| `yieldnest-vault` | Vault and strategy primitives | Retain |
| `asset-rate-oracle` | Rate sources and bounds | Harden and review |
| `yieldnest-rate-provider` | Routing, composition and normalization | Extract |
| `yieldnest-guard` | Transaction authorization | Extract and extend |
| `yieldnest-risk` | Economic checks and position adapters | New |
| `yieldnest-vault-periphery` | Fees, hooks, limits and lifecycle extensions | Extend |
| `yieldnest-vault-withdrawals` | Asynchronous redemptions | Integrate |
| `yieldnest-flex-strategy` | External accounting and yield | Integrate |
| `vault-factory` | Deployment orchestration | Extend |
| `yieldnest-sdk` | Configuration, CLI, transaction generation and verification | New |
| `yieldnest-operations` | Keepers, monitoring, reconciliation and incident response | New |
| `yieldnest-integrations` | Reusable protocol blueprints and vault templates | New |
| `yieldnest-lens` | Read-only discovery, governance and risk reporting | New or periphery |

**Definition of done** — a second engineer can reproduce a supported vault on a fork from the approved specification, verify the full lifecycle, detect an injected configuration mismatch and exercise recovery without writing new Solidity.
