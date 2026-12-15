# What production vaults authorize

**YieldNest engineering research · 8–14 December 2026 UTC · configuration snapshot December 15**

[Combined results brief](results.md) · [IPOR report and full fuse ranking](ipor.md) · [Veda report and decoder study](veda.md) · [Coverage by network](coverage.csv)

**Recommendation for YieldNest.** Keep Guard, build reusable Solidity checks for the recurring calls, and add outcome checks where price or position risk matters. Veda's most useful idea here is assigning mandates per strategist. IPOR's most useful idea is checking actual results inside a protocol-specific execution path. The sampled workflows do not establish a need for a general policy language or a ZK prover.

| Measurement | IPOR Fusion | Veda BoringVault |
|---|---:|---:|
| Listed chain–vault pairs | 886 across 11 chains | 63 across 13 chains |
| Pairs with matching events | 47 | 16 |
| Successful batches | 3,194 | 727 |
| Outer instructions | 7,552 | 5,490 |
| Additional nested actions counted | 925 Morpho callback actions | Router subcommands excluded |
| Most frequent outer action | Morpho supply and withdrawal, 1,533 | Standard token approvals, 2,736 |
| Concentration | Two vaults produced 61.1% of batches | One vault produced 88.3% of instructions |

These counts measure **frequency**, with each instruction weighted equally. An IPOR fuse can encapsulate approvals, a protocol call and cleanup. Veda can issue each as a separate instruction. Comparing the totals as units of capital, risk or transaction cost would mislead.

## What to build first

| Priority | YieldNest change | Production evidence | Acceptance check |
|---|---|---|---|
| 1 | Typed approvals, ERC-4626 and lending validators | Standard approval plus ERC-4626 deposit and withdrawal selectors made up 74.2% of Veda instructions. IPOR used multiple versions of ERC-4626 and Morpho modules. | Scope spender, receiver, owner, market, value and permitted amount. Cover zero-amount resets and finite approvals. |
| 2 | Measured swap outcome | Two IPOR contracts used a 98% value floor. In 339 Veda router instructions, minimum outputs varied under one root. | Check assets spent and received against a suitable independent price, with decimals, freshness and route-specific tolerances. Test underfills and stale prices. |
| 3 | Strategist-specific policy | Veda keys roots by caller. IPOR's median active vault used three fuse addresses. | Two curators can use the same target under different mandates. Revoking one leaves the other working. |
| 4 | Final exposure checks for leveraged strategies | IPOR flash loans contained 925 callback instructions. Its general market-limit switch was off at snapshot on every active listed vault. | Check debt, collateral, exposure and NAV after repayment. Account for all changed markets. |
| 5 | Specialist modules on demand | All 909 multi-market HyperCore orders came from one vault. | Add order limits, bridging or subaccount policy only for a strategy with those needs. |

[Guard.validateCall](../../src/module/Guard.sol) already supports typed checks via [IValidator](../../src/interface/IValidator.sol). A custom validator replaces generic parameter validation and receives target, value and calldata. Preserve the existing address restrictions in each validator. The interface lacks an explicit strategist argument and a post-execution observation point. For caller-specific policy, pass authenticated processor identity from the vault. For outcome checks, capture before and after balances in a dedicated execution path or batch boundary. A discovery snapshot alone cannot establish the right limits for YieldNest.

## Timing

| UTC | IPOR batches | Outer | Callbacks | Veda batches | Instructions | Ex Monad |
|---|---|---|---|---|---|---|
| 2026-12-08 | 136 | 302 | 125 | 40 | 80 | 80 |
| 2026-12-09 | 192 | 479 | 193 | 81 | 173 | 173 |
| 2026-12-10 | 441 | 1047 | 150 | 74 | 138 | 138 |
| 2026-12-11 | 1593 | 3688 | 182 | 46 | 85 | 85 |
| 2026-12-12 | 82 | 227 | 77 | 119 | 1296 | 37 |
| 2026-12-13 | 79 | 225 | 83 | 155 | 1725 | 11 |
| 2026-12-14 | 671 | 1584 | 115 | 212 | 1993 | 116 |

December 11 alone contributed 49.9% of IPOR batches. The Monad account generated all its observed activity in the final three days. A single seven-day sample is useful for selecting initial integrations. It offers little evidence about rare exits, emergency operations or a typical month.

## Data and method

1. **Inventory.** Combined the [Fusion API](https://api.ipor.io/v2/fusion/vaults) (868) and [app list](https://api.ipor.io/dapp/plasma-vaults-list) (139), deduplicating 121 shared pairs. Read `getFuses()` and `isMarketsLimitsActivated()` on each of the 886 contracts. Used the [IPOR registry](https://github.com/IPOR-Labs/ipor-abi/blob/ad11adb82dcbac449af3ea304654c0803da03be8/mainnet/addresses.json) including historical addresses. A version column is a registry label. For Veda, used the [adapter list](https://github.com/DefiLlama/DefiLlama-Adapters/tree/b03bb8000a7b4dee5020a2f8a6d85b4caf256912/projects/veda) and queried `vault()` on emitting managers. Snapshots used latest available state per query. No assumption of identical deployments across chains.
2. **Discovery beyond lists.** Scanned both event topics across the union of 18 networks with public JSON-RPC and the [SQD Portal](https://portal.sqd.dev/datasets). Queried block ranges starting December 8 00:00 UTC and ending before December 15 00:00 UTC. [Network bounds](coverage.csv) and [daily cutoffs](day-blocks.csv) use exclusive ends. Only networks with primary activity require daily cutoffs. The event scan can discover active unlisted deployments. It cannot discover every inactive or modified implementation.
3. **Decode.** Paired `ExecuteFinished(address,uint256,uint256[])` with `execute((address,bytes)[])`, and `BoringVaultManaged(uint256)` with `manageVaultWithMerkleVerification(bytes32[][],address[],address[],bytes[],uint256[])`. Checked target, array lengths and event action count. Direct means the outer transaction targets the emitter with the expected selector. Embedded means a matching payload was found in a wrapper transaction with the manager address, using the specific packed call when multiple payloads appeared. Embedded attribution is inferred from calldata without internal call traces. Opaque means no unambiguous decode. Decoded one level of Morpho flash-loan action arrays separately. Counts describe instructions submitted in successful batches. An instruction can return early or perform several downstream calls.
4. **Interpretation.** Matched selectors against protocol ABIs and [Sourcify's signature database](https://api.4byte.sourcify.dev/). Selector names are candidates and may collide. Used [Sourcify](https://sourcify.dev/) for selected deployment source matches, supplemented with pinned reference implementations. Empty source fields mean no match recorded in this study. Replayed sample Veda decoders via read-only calls and folded sorted Keccak proof pairs offline. Root checks use current state. Historical policy changes were outside scope.
5. **Limits.** The scan excludes failed attempts, routes without these events, ordinary share operations, passive balance reads, automatic withdrawals outside execution and unexecuted permissions. Frequency cannot tell how often a check rejected a call. Configuration includes inactive and test deployments. Names, TVL and public listings are snapshots. The study evaluates usage. Security assurance requires a separate audit.

## Additional deployments

Beyond the primary lists, 22 additional IPOR-style vault pairs emitted 272 batches with 429 reported instructions. I decoded 377 of those instructions. They appear in the ledgers under `other`.

Beyond the primary lists, 73 additional BoringVault-style vault pairs emitted 1,859 batches with 3,145 reported instructions. I decoded 3,110 of those instructions. They appear in the ledgers under `compatible`.

## Files

| Question | Data |
|---|---|
| What was configured on each vault? | [IPOR vaults](ipor-vaults.csv), [registered fuses](ipor-installed.csv), [Veda vaults and observed managers](veda-vaults.csv) |
| What did each vault actually use? | [IPOR by vault and fuse](ipor-by-vault.csv), [Veda by vault and selector](veda-by-vault.csv), [daily counts](daily.csv) |
| How frequent was each integration? | [IPOR frequency](ipor-frequency.csv), [versions](ipor-versions.csv), [IPOR selectors](ipor-selectors.csv), [Veda selectors](veda-selectors.csv), [compatible selectors](compatible-selectors.csv) |
| Can I inspect the evidence? | [Batches](batches.csv), [IPOR actions](ipor-actions.csv), [Veda actions](veda-actions.csv), [decoder samples](veda-decoders.csv), [339 router proofs](veda-router.csv) |

For transaction-level joins use chain, transaction hash and log index. Log indices retain provider formatting. Action indices start at zero. On callback rows the action index identifies the outer flash loan and callback index identifies its child. Filter the action ledgers to group `ipor` or `veda` to reproduce the primary reports. All address counts use chain plus address. Registry names aggregate versions unless explicitly split.
