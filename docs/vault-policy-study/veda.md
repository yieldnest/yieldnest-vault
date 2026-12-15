# Veda BoringVault in production

**8–14 December 2026 UTC · [Methods and dataset](README.md) · [IPOR](ipor.md)**

**The busiest strategy is a poor proxy for the whole population.** MetaMask Money Account on Monad produced 4,850 of 5,490 decoded instructions (88.3%) and 397 of 727 management batches. Outside Monad, 205 of 640 instructions were CCTP-style sends or receives. On Monad, 2,494 were standard approvals and 949 were ERC-4626-style withdrawals. Deciding which controls to build depends on the strategies YieldNest actually wants to support.

## Scope

I used 63 chain–vault pairs from the [DefiLlama Veda adapter](https://github.com/DefiLlama/DefiLlama-Adapters/blob/b03bb8000a7b4dee5020a2f8a6d85b4caf256912/projects/veda/index.js) including its [Ethereum constants](https://github.com/DefiLlama/DefiLlama-Adapters/blob/b03bb8000a7b4dee5020a2f8a6d85b4caf256912/projects/veda/ethereum_constants.js). These represent 42 distinct address strings on 13 networks. A chain–address pair is the counting unit. The adapter's separate legacy Ethereum entry uses a different schema and is excluded.

Sixteen pairs emitted manager activity through **16 chain-specific managers, 36 decoder addresses and 77 targets**, counting each chain independently. I decoded 710 batches directly and inferred another 17 containing 79 actions from embedded calldata. All counts reconcile to the events. The 47 remaining pairs had no matching management event. This window does not measure deposits, redemptions, passive yield, or all possible manager implementations.

A separate [compatible cohort](compatible-selectors.csv) covers other managers found by scanning all 18 chains. It includes clones and independently operated deployments. A `vault()` response and matching event signature establish a technical relationship, without establishing Veda as the operator. See [all vaults and managers](veda-vaults.csv).

## What the proof actually checks

The [reference manager](https://github.com/Se7en-Seas/boring-vault/blob/0e23e7fd3a9a7735bd3fea61dd33c1700e75c528/src/base/Roles/ManagerWithMerkleVerification.sol) authorizes the caller, checks the pause flag and array lengths, selects the caller's root and verifies each instruction. A static call to a decoder can reject malformed or prohibited inputs and returns packed fields. The manager includes any recognized Drone target, verifies the Merkle branch and asks the vault to make the external call. It also checks that total share supply is unchanged across the batch. See [Veda's architecture](https://docs.veda.tech/architecture-and-flow-of-funds).

```text
leaf = keccak256(pack(decoder, target, value > 0, selector, decoderOutput [, droneTarget]))
```

This is a conventional Merkle membership proof. The ETH flag distinguishes zero from positive value. The generic leaf commits to whatever the decoder returns. The root alone cannot enumerate approved but unused routes, reveal all per-strategist policies or establish a portfolio limit.

### Live decoder checks

I replayed a representative input per chain, manager, decoder and selector with the manager as caller. **102 of 104** combinations returned decodable bytes. Two position-related calls reverted at snapshot state. I also reconstructed the proof root from one direct example per available combination. **71 of 71** matched the manager's current `manageRoot(transaction.from)`. These samples overlap the router study below. The [decoder ledger](veda-decoders.csv) contains sample transaction hashes and action indices. A returned byte count is specific to the sample.

| Action | Observed in the returned bytes | Interpretation |
|---|---|---|
| ERC-20 approve | Spender, 20 bytes, across 25 sampled combinations | The amount is absent from the returned bytes. 1,270 of 2,736 calls set the allowance to zero. Counting every approval as new spending authority overstates use. |
| Permit2-style approve | Token and spender, 40 bytes | The amount and expiration are separate calldata fields. |
| ERC-4626 deposit | Receiver, 20 bytes | The target vault is already part of the leaf. |
| ERC-4626 withdraw | Receiver and owner, 40 bytes | The asset amount varies independently of those addresses. |
| Aave-style supply or withdraw | Asset and beneficiary or recipient, 40 bytes | Market identity also depends on the target. |
| CCTP-style depositForBurn | 80 bytes sampled | Four packed 20-byte units. Determining their exact meanings requires the decoder version. |
| CCTP-style receiveMessage | Empty bytes sampled | Target, decoder, selector and ETH flag remain bound. The bridge has its own message and attestation checks. |
| Universal Router | 140 bytes on basic V4 routes, 180 with a sweep | The decoder handles a nested command language. The extra sweep fields include the recipient vault. |

I compared bytes against actual calldata for approvals, ERC-4626 and Aave samples. The [reference ERC-4626](https://github.com/Se7en-Seas/boring-vault/blob/0e23e7fd3a9a7735bd3fea61dd33c1700e75c528/src/base/DecodersAndSanitizers/Protocols/ERC4626DecoderAndSanitizer.sol) and [Aave](https://github.com/Se7en-Seas/boring-vault/blob/0e23e7fd3a9a7735bd3fea61dd33c1700e75c528/src/base/DecodersAndSanitizers/Protocols/AaveV3DecoderAndSanitizer.sol) decoders illustrate those layouts. A decoder can also enforce conditions internally before it returns. A successful replay cannot reveal every such condition.

## Case study — where slippage lives

The Monad vault used one router target for 339 `execute(bytes,bytes[],uint256)` instructions. I decoded 334 command streams as `0x10` and five as `0x1004`. Every first command carried V4 actions `0x060c0f`. Under the observed [V4 exact-input single swap layout](https://github.com/Uniswap/v4-periphery/blob/main/src/interfaces/IV4Router.sol), all 339 had positive minimum outputs, with 339 distinct input amounts and 339 distinct output minima.

For the 334 simple calls I used the observed packing of the five pool key fields followed by the settle and take currencies. For the other five I replayed their decoders and included the extra 40 bytes for the sweep. Folding each leaf through its supplied proof produced the same root for all 339. I compared that root with the current manager root for a direct caller from each command pattern. See [the full router table](veda-router.csv), [basic route](https://monadscan.com/tx/0x1d808c37ac7fe083ce3a2bbd6a862ea46b151191a5d6312d1daf740659d3de26) and [route with sweep](https://monadscan.com/tx/0x227a15bc5fc5f45eb66dd8b2c40c72cac935e9676e19490beb86fbc2d6933e97).

**The Merkle leaf authorizes a route.** The router receives the chosen minimum and checks execution against it. Neither the input amount nor the minimum was required to reconstruct those leaves. This does not establish how the strategist selected a minimum or whether a separate component compared it with a fair price. A positive minimum by itself says nothing about the acceptable loss in basis points. The [reference DexSwapperUManager](https://github.com/Se7en-Seas/boring-vault/blob/0e23e7fd3a9a7735bd3fea61dd33c1700e75c528/src/micro-managers/DexSwapperUManager.sol) has price-based checks for specific routes. I did not establish its use for these V4 calls.

## Action frequency

The first 20 selectors are below. [All 41 selectors](veda-selectors.csv) include full candidate signatures. The same method name can have different arguments. The denominator is individual manager instructions, and a batch can contain many. Per day is the arithmetic mean across seven days. The last column removes the one Monad vault.

| Selector | Candidate action | Calls | Per day | Batches | Vaults | Ex Monad |
|---|---|---|---|---|---|---|
| 0x095ea7b3 | approve | 2736 | 390.9 | 561 | 15 | 242 |
| 0xb460af94 | withdraw | 966 | 138.0 | 402 | 4 | 17 |
| 0x6e553f65 | deposit | 369 | 52.7 | 364 | 3 | 32 |
| 0x3593564c | execute | 339 | 48.4 | 339 | 1 | 0 |
| 0x87517c45 | approve | 334 | 47.7 | 334 | 1 | 0 |
| 0x617ba037 | supply | 244 | 34.9 | 244 | 3 | 3 |
| 0x69328dec | withdraw | 153 | 21.9 | 153 | 5 | 8 |
| 0x57ecfd28 | receiveMessage | 103 | 14.7 | 103 | 4 | 103 |
| 0x8e0250ee | depositForBurn | 102 | 14.6 | 102 | 4 | 102 |
| 0x0efe6a8b | deposit | 24 | 3.4 | 24 | 1 | 24 |
| 0xc7c7f5b3 | send | 18 | 2.6 | 18 | 4 | 18 |
| 0x05921740 | bridge | 16 | 2.3 | 16 | 2 | 16 |
| 0x2e1a7d4d | withdraw | 10 | 1.4 | 10 | 3 | 5 |
| 0x9d574420 | bulkDeposit | 9 | 1.3 | 9 | 3 | 9 |
| 0x15a0ea6a | claimFees | 9 | 1.3 | 9 | 9 | 8 |
| 0xba087652 | redeem | 6 | 0.9 | 6 | 2 | 6 |
| 0xd0e30db0 | deposit | 6 | 0.9 | 6 | 3 | 6 |
| 0x71ee95c0 | claim | 5 | 0.7 | 5 | 1 | 0 |
| 0xa9059cbb | transfer | 4 | 0.6 | 3 | 1 | 4 |
| 0x573ade81 | repay | 3 | 0.4 | 3 | 1 | 3 |

Combined, the two approval selectors represent 3,070 instructions (55.9%). The two ERC-4626-style deposit and withdraw selectors represent another 1,335 (24.3%). There were 53 positive native-value instructions. Proof depths ranged from 4 to 13 siblings, with depth 6 accounting for 5,038 actions.

## Active vaults

| Chain | Vault | Batches | Actions |
|---|---|---|---|
| Monad | MetaMask Money Account | 397 | 4850 |
| Ethereum | Liquid USD | 139 | 239 |
| Optimism | Liquid USD | 106 | 175 |
| Ethereum | Liquid BTC | 41 | 80 |
| Ethereum | Liquid ETH | 16 | 63 |
| Ink | Advanced Strategies BTC | 3 | 19 |
| HyperEVM | KHYPE | 3 | 13 |
| Ink | Balanced Yield USDC | 5 | 12 |
| Ink | Boosted Yield USDC | 3 | 8 |
| Sonic | Sonic LBTC Vault | 3 | 7 |
| Optimism | Liquid ETH | 3 | 6 |
| Ink | Advanced Strategies USDC | 4 | 6 |
| Ethereum | LBTCv | 1 | 3 |
| Optimism | Liquid BTC | 1 | 3 |
| Bnb | Lombard BTC | 1 | 3 |
| Base | Lombard BTC | 1 | 3 |

See the [action ledger](veda-actions.csv) to filter by target, decoder, selector or transaction. The broader compatible cohort includes orders, rewards, bridges and other application-specific actions. Including those flows in the main rankings would change the product mix.

**YieldNest priority.** Keep simple recipient and spender checks inexpensive. Use a typed validator for a nested router. If different curators need independent mandates, key permissions by strategist or policy ID. A Merkle root becomes useful when the route catalog is large and sharing or administering on-chain rules gets expensive. A separate economic check is still needed for a curator-independent execution floor.
