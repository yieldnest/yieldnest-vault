# IPOR and Veda in production

**YieldNest engineering brief · December 8–14, 2026 UTC · Configuration sampled December 15**

**Keep Guard and add two capabilities first.** Reuse Solidity validators for approvals, ERC-4626 operations and lending. Then give swaps an execution path that checks the value actually received. The median active IPOR vault used three fuse addresses, and three common selectors accounted for 74.2% of Veda instructions. Both findings favor starting with a small set of checks.

## Scope and activity

Across 18 networks, the primary lists produced **3,921 successful management batches**. A vault here means one chain and contract address. Active means at least one matching management event during the week. Some listed vaults were test deployments or held little capital.

| Measure | IPOR Fusion | Veda BoringVault |
|---|---:|---:|
| Listed vaults | 886 | 63 |
| Active vaults | 47 | 16 |
| Successful batches | 3,194 | 727 |
| Outer instructions | 7,552 | 5,490 |
| Additional actions counted | 925 in flash-loan callbacks | Router subcommands excluded |
| Activity concentration | Two vaults accounted for 61.1% of batches | One vault accounted for 88.3% of instructions |

IPOR can combine approval, execution and cleanup in one fuse. Veda can issue each as a separate instruction. The rankings measure frequency within each system. They do not measure capital moved or risk.

## IPOR · Which fuses did vaults use?

A fuse is a Solidity module that the vault runs in its own storage context. Of 138 distinct registry names installed at the snapshot, 37 appeared in successful executions. The table ranks the ten busiest by total actions. Installed and active columns count vaults.

| Fuse | Installed | Active | Outer | Callback | Total |
|---|---:|---:|---:|---:|---:|
| SupplyFuseMorpho | 115 | 8 | 1,533 | 0 | 1,533 |
| SupplyFuseErc4626Market1 | 148 | 18 | 1,437 | 15 | 1,452 |
| SwapFuseUniversalTokenSwapper | 141 | 10 | 932 | 50 | 982 |
| HyperCoreMultiMarketOrderFuse | 1 | 1 | 909 | 0 | 909 |
| SupplyFuseMorphoLiquidityInMarkets | 68 | 4 | 807 | 0 | 807 |
| BorrowFuseAaveV4 | 21 | 13 | 553 | 15 | 568 |
| SupplyFuseAaveV4 | 24 | 10 | 514 | 15 | 529 |
| CollateralFuseAaveV4 | 22 | 9 | 417 | 7 | 424 |
| CollateralFuseMorpho | 86 | 12 | 36 | 205 | 241 |
| BorrowFuseMorpho | 87 | 12 | 13 | 174 | 187 |

**Callbacks change the ranking.** Morpho flash loans carried 174 of 187 Morpho borrowing actions and 205 of 241 collateral actions. A review limited to outer calls would miss most leverage activity.

**The general exposure limit was rarely enabled.** At the snapshot, 49 of 886 vaults enabled IPOR’s market distribution check. None of the 139 app-listed vaults or 47 active vaults had it enabled. Other controls can still apply, and historical settings may differ.

**Use volume and breadth together.** One HyperCore installation generated 909 orders. ERC-4626 Market 1 reached 18 active vaults. The latter is a stronger candidate for a shared YieldNest validator.

[Full IPOR report](ipor.md) · [All fuse frequencies](ipor-frequency.csv) · [Per-vault breakdown](ipor-by-vault.csv)

## Veda · Which instructions did managers authorize?

The manager selects the strategist’s Merkle root. A decoder extracts fields from calldata. The proof binds the decoder, target, whether ETH is sent, selector and packed output. For example, sampled ERC-4626 withdrawals bound the receiver and owner. I reconstructed 71 sampled proofs from direct calls and all matched the corresponding current manager roots.

The MetaMask Money Account on Monad contributed 4,850 instructions, all in the final three days. The last column shows how the ranking changes without it.

| Candidate signature | Active vaults | Weekly calls | Outside Monad |
|---|---:|---:|---:|
| `approve(address,uint256)` | 15 | 2,736 | 242 |
| `withdraw(uint256,address,address)` | 4 | 966 | 17 |
| `deposit(uint256,address)` | 3 | 369 | 32 |
| `execute(bytes,bytes[],uint256)` | 1 | 339 | 0 |
| `approve(address,address,uint160,uint48)` | 1 | 334 | 0 |
| `supply(address,uint256,address,uint16)` | 3 | 244 | 3 |
| `withdraw(address,uint256,address)` | 5 | 153 | 8 |
| `receiveMessage(bytes,bytes)` | 4 | 103 | 103 |
| `depositForBurn(uint256,uint32,bytes32,address,bytes32,uint256,uint32)` | 4 | 102 | 102 |

Of 2,736 standard approvals, 1,270 set the allowance to zero. Outside Monad, CCTP-style sends and receives accounted for 205 of 640 instructions. That gives bridge policy greater importance for a cross-chain strategy than the overall ranking suggests.

[Full Veda report](veda.md) · [All selectors](veda-selectors.csv) · [Decoder samples](veda-decoders.csv)

## Where slippage protection lives

**IPOR checked the result.** The two Universal Token Swapper deployments behind 982 actions checked token and route permissions. When input balance fell, they compared the oracle value spent with the value received. Both required a 98% floor. For $100,000 spent, that amounts to about $98,000 received, subject to pricing and rounding.

**Veda authorized the route.** All 339 observed Monad router instructions supplied distinct positive output minima. Every proof reconstructed the same root without including the amounts in the leaf. The router enforces the chosen minimum. The evidence does not establish how the strategist selected it or whether another component independently checked fair value.

For YieldNest, the practical distinction is whether the curator can choose the entire tolerance. A vault-defined limit needs its own price reference and enforcement point. The 98% figure is an observed configuration, not a recommended default.

[IPOR deployments and versions](ipor-versions.csv) · [Veda router inputs and reconstructed roots](veda-router.csv)

## Recommended implementation order

1. **Typed validators.** Check spenders, recipients, owners, markets, amounts and native value. [Guard](../../src/module/Guard.sol) skips generic parameter checks when a custom validator is set, so preserve required allowlists in each validator.
2. **Swap outcomes.** Measure input and output deltas, normalize decimals and check price freshness. The current [validator interface](../../src/interface/IValidator.sol) runs before execution, so this needs an execution wrapper or a post-call check.
3. **Per-strategist mandates.** Pass authenticated processor identity into policy selection. Make independent revocation possible. Consider Merkle roots when a large permission catalog warrants them.
4. **Leveraged strategies.** Check debt, collateral and exposure after the batch completes and flash loans are repaid.
5. **Specialized integrations.** Add order, bridge and subaccount controls where an actual strategy requires them.

The sample gives little reason to prioritize a general policy language or ZK prover. Revisit that decision if a mandate requires private inputs or expensive off-chain computations that the vault must independently verify.

## Evidence and limits

The [methodology and dataset index](README.md) documents discovery, decoding and additional unlisted deployments. The study covers successful calls on the measured paths. It cannot establish how often checks rejected calls, all unused permissions, or a typical month. Of 8,477 IPOR actions, 49 remain unnamed. For Veda, 17 of 727 batches were inferred from embedded calldata. The snapshot does not reconstruct historical configurations.

[Network coverage](coverage.csv) · [Daily activity](daily.csv) · [Transaction ledger](batches.csv)
