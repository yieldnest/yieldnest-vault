# IPOR Fusion in production

**8–14 December 2026 UTC · [Methods and dataset](README.md) · [Veda](veda.md)**

The practical starting point for YieldNest is a small set of typed Solidity validators and a way to check actual results after execution. The median active IPOR vault used **three distinct fuse addresses** this week. A minority had complex workflows. One vault used 15 addresses, and 146 flash loans carried another 925 actions.

## How much of the catalog sees traffic?

| Population | Vaults | With an execution | Batches | Actions incl. callbacks | Market limits on at snapshot |
|---|---:|---:|---:|---:|---:|
| Union of IPOR lists | 886 | 47 | 3,194 | 8,477 | 49 |
| App list | 139 | 32 | 2,454 | 6,124 | 0 |
| API TVL at least $10,000 | 72 | 36 | 3,087 | 8,237 | 0 |

The populations overlap. The last row is a sensitivity check for development, dormant and tiny vaults. TVL is from the discovery snapshot. The broad list includes test deployments. Calling 47/886 a production adoption rate would be misleading. The $10k cohort accounts for **97.2%** of actions. Base alone supplied 6,690 actions including callbacks, followed by HyperEVM with 976, Ethereum with 806 and Katana with 5.

Of 3,763 vault–fuse registrations, 3,231 matched an address in the [IPOR version registry](https://github.com/IPOR-Labs/ipor-abi/blob/ad11adb82dcbac449af3ea304654c0803da03be8/mainnet/addresses.json). Across 138 distinct registry names, 37 names appeared in a successful execution. I identified 8,428 of 8,477 actions by registry name. The 49 unmatched calls retain addresses and selectors. Eight outer actions referenced an address absent from that vault's later configuration. Configuration can change.

**Installed frequency can invert the ranking.** BurnRequestFeeFuse was present in 434 vaults with zero observed outer or callback actions. BurnRequestFeeFuseV2 had 418 installations and 21 actions. One installation of HyperCoreMultiMarketOrderFuse accounted for 909 actions. Fee operations can run outside the measured path.

## What the code checks

Fusion separates the caller's authority, the permitted module, its allowed markets or assets (called *substrates*), and the final balance check. The [reference execution loop](https://github.com/IPOR-Labs/ipor-fusion/blob/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/vaults/PlasmaVault.sol#L413-L446) restricts the caller, checks registration before each delegatecall, refreshes affected markets including callbacks and accounts for fees. The vault trusts the module's code to execute in vault storage. [Substrate configuration](https://ipor.io/docs/build-on-fusion/atomists/vault-configuration-step-by-step/substrates) scopes each integration separately.

The [market distribution check](https://github.com/IPOR-Labs/ipor-fusion/blob/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/libraries/AssetDistributionProtectionLib.sol#L236-L256) compares each checked market balance with its configured fraction of the total vault balance. All 47 active vaults returned false for `isMarketsLimitsActivated()` on December 15. This says little about historical settings, independent hooks, venue limits or off-chain policy. It does show why generic percentage caps deserve a separate adoption question.

### Checks with production evidence

| Operation | Evidence and scope | What the check buys |
|---|---|---|
| Universal token swaps | [Base deployment](https://repo.sourcify.dev/8453/0xdbc5f9962ce85749f1b3c51ba0473909229e3807) had 890 actions in one vault. [Ethereum deployment](https://repo.sourcify.dev/1/0x08dfdbb6ecf19f1fc974e0675783e1150b2b650f) had 92 including 50 in callbacks. | Both check the input token, output token and route targets against grants. When input balance falls, both read balance changes and oracle prices, then compare USD received with USD spent. Both returned `SLIPPAGE_REVERSE() = 980000000000000000`. At $100,000 spent the test requires about $98,000 received, subject to rounding and oracle quality. This is a relative outcome check. |
| ERC-4626 Market1 | The [reference fuse](https://github.com/IPOR-Labs/ipor-fusion/blob/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/fuses/erc4626/Erc4626SupplyFuse.sol) grants specific vaults, caps execution by availability and supports share bounds. Of 1,187 three-field entries, 790 carried a positive minimum and 397 carried zero. All 192 four-field exits had a positive maximum share burn and zero minimum assets out. | The operator can supply bounds. The four-field minimum applies to full redemption. Older two-field versions should be treated separately. These field interpretations use matching selectors and the reference ABI. |
| Morpho supply and liquidity | [Matched supply code](https://repo.sourcify.dev/8453/0xd4254b16d21205572e060a20cccdcfc616d5ab79) checks a granted Morpho market ID on entry and exit. The two registry families accounted for 2,340 actions across 921 entries and 1,419 exits. | A market ID identifies the market configuration. The observed two-field inputs contain a market ID and amount. A grant alone gives no percentage cap. |
| Aave V4 | [Borrow](https://repo.sourcify.dev/8453/0x7f59b45ea6d504024567969446fe0f7713c31331) and [collateral](https://repo.sourcify.dev/8453/0x30873e897e78947a6834dc784fc7c5a0abd7b0fc) check spoke and reserve permissions for the action. Borrowing checks the underlying asset and returned debt shares. All 427 borrow and 141 repayment inputs had a zero minimum share field. All 424 supply entries had zero minima. | A reserve allowlist and an economic floor are separate controls. Aave handles position health. Eight of 105 supply exits had a nonzero fifth field. |
| Morpho flash loan | [Deployed code](https://repo.sourcify.dev/8453/0x20f305ce4fc12f9171fcd7c2fbcd7d11f6119265) checks the token, sets the allowance for the loan and clears it afterward. The [callback handler](https://github.com/IPOR-Labs/ipor-fusion/blob/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/libraries/CallbackHandlerLib.sol#L107) decodes more fuse actions. | 205 of 241 Morpho collateral actions and 174 of 187 Morpho borrow actions came through these callbacks. Reviewing only the outer targets misses most leverage activity. |
| Euler V2 | [Matched supply implementation](https://repo.sourcify.dev/8453/0x598326fcede2c1b8e9023a20c18fff6dea5306a4) scopes the Euler vault and subaccount, and checks whether the action is allowed. Separate fuses manage collateral, borrowing and controller settings. | A token allowlist cannot describe which subaccount may assume debt. |
| HyperCore orders | [Reference multi-market logic](https://github.com/IPOR-Labs/ipor-fusion/blob/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/fuses/hypercore/HyperCoreMultiMarketOrderFuse.sol#L135-L184) checks activation, market grants, time in force, client ID, size, price, lot and notional. Position caps depend on configuration. 120 of 909 orders set reduce-only. | This is specialized trading policy. The 909 actions came from one vault. The selector and registry match, but the exact deployed implementation and cap values were not verified. |

The distinction matters for swaps. The [current source](https://github.com/IPOR-Labs/ipor-fusion/blob/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/fuses/universal_token_swapper/UniversalTokenSwapperFuse.sol) has a 1% default and configurable slippage. Applying that default to the 982 calls above would give the wrong answer. [Example swap transaction](https://etherscan.io/tx/0x1834dba193a1107e1ff1b8b8b74b54370e1cb45bc9ce9474a27bd6124a10d134).

### Smaller integrations

These are review pointers from the [integration source tree](https://github.com/IPOR-Labs/ipor-fusion/tree/4c880218ce363033d52d0544d51cb4308f84a67f/contracts/fuses). Version-specific thresholds were not inferred.

- Aave V3, Spark and Compound supply modules scope permitted reserves or markets. Lending, collateral selection and debt management require different permissions. Morpho collateral and borrowing also check market grants.
- HyperCore transfers have separate token, destination, amount and cap checks. Margin and order actions have their own permissions. The CCIP command and supply modules separate permitted routes and remote instructions from token movement.
- Euler controllers, Uniswap V4 position changes and fee collection illustrate cases where the position or account matters alongside the token. The external-state module validates executor operations and targets. Burn-request fees depend on withdrawal-manager configuration.
- ETH swap variants and V2 implementations have their own code. The measured 98% threshold applies only to the two deployments linked above. See [versions and selectors](ipor-versions.csv) for the full split.

## Frequency by fuse

Each row counts distinct vaults currently configured, distinct vaults observed, distinct successful outer batches containing the fuse, and individual actions. A batch can use several fuses. Callback counts come from decoding the one nested level of Morpho flash-loan payloads. Daily rates divide total actions by seven. The [full table](ipor-frequency.csv) includes idle fuses and app-only counts.

| Registry name | Installed | Active | Batches | Outer | Callback | Total | Per day |
|---|---|---|---|---|---|---|---|
| SupplyFuseMorpho | 115 | 8 | 1061 | 1533 | 0 | 1533 | 219.0 |
| SupplyFuseErc4626Market1 | 148 | 18 | 1452 | 1437 | 15 | 1452 | 207.4 |
| SwapFuseUniversalTokenSwapper | 141 | 10 | 969 | 932 | 50 | 982 | 140.3 |
| HyperCoreMultiMarketOrderFuse | 1 | 1 | 909 | 909 | 0 | 909 | 129.9 |
| SupplyFuseMorphoLiquidityInMarkets | 68 | 4 | 152 | 807 | 0 | 807 | 115.3 |
| BorrowFuseAaveV4 | 21 | 13 | 561 | 553 | 15 | 568 | 81.1 |
| SupplyFuseAaveV4 | 24 | 10 | 522 | 514 | 15 | 529 | 75.6 |
| CollateralFuseAaveV4 | 22 | 9 | 423 | 417 | 7 | 424 | 60.6 |
| CollateralFuseMorpho | 86 | 12 | 180 | 36 | 205 | 241 | 34.4 |
| BorrowFuseMorpho | 87 | 12 | 156 | 13 | 174 | 187 | 26.7 |
| FlashloanFuseMorpho | 93 | 8 | 146 | 146 | 0 | 146 | 20.9 |
| SupplyFuseAaveV3 | 222 | 11 | 126 | 22 | 104 | 126 | 18.0 |
| SupplyFuseEulerV2 | 187 | 5 | 113 | 47 | 79 | 126 | 18.0 |
| BorrowFuseAaveV3 | 68 | 5 | 115 | 12 | 103 | 115 | 16.4 |
| Unknown | 143 | 3 | 48 | 49 | 0 | 49 | 7.0 |
| SwapFuseUniversalTokenSwapperEth | 7 | 2 | 44 | 0 | 44 | 44 | 6.3 |
| CollateralFuseEulerV2 | 41 | 2 | 38 | 0 | 40 | 40 | 5.7 |
| SupplyFuseErc4626Market3 | 37 | 3 | 38 | 23 | 15 | 38 | 5.4 |
| BorrowFuseEulerV2 | 41 | 2 | 26 | 0 | 26 | 26 | 3.7 |
| BurnRequestFeeFuseV2 | 416 | 4 | 21 | 21 | 0 | 21 | 3.0 |
| HyperCoreSendFuse | 25 | 3 | 15 | 15 | 0 | 15 | 2.1 |
| ControllerFuseEulerV2 | 70 | 2 | 12 | 0 | 12 | 12 | 1.7 |
| HyperCoreDepositFuse | 25 | 2 | 10 | 10 | 0 | 10 | 1.4 |
| CcipCrosschainCommandFuse | 34 | 1 | 9 | 9 | 0 | 9 | 1.3 |
| CcipCrosschainSupplyFuse | 34 | 1 | 9 | 9 | 0 | 9 | 1.3 |
| HyperCoreOrderFuse | 24 | 2 | 9 | 9 | 0 | 9 | 1.3 |
| SparkLendBorrowFuse | 4 | 1 | 7 | 0 | 7 | 7 | 1.0 |
| SparkLendSupplyFuse | 5 | 1 | 7 | 0 | 7 | 7 | 1.0 |
| UniversalTokenSwapperEthFuseV2 | 3 | 1 | 7 | 0 | 7 | 7 | 1.0 |
| SupplyFuseCompoundV3Usdc | 28 | 2 | 6 | 6 | 0 | 6 | 0.9 |
| SupplyFuseErc4626Market2 | 54 | 2 | 5 | 5 | 0 | 5 | 0.7 |
| HyperCoreMarginFuse | 4 | 1 | 4 | 4 | 0 | 4 | 0.6 |
| CollectFuseUniswapV4 | 5 | 1 | 3 | 3 | 0 | 3 | 0.4 |
| ExternalStateOperationFuse | 8 | 3 | 3 | 3 | 0 | 3 | 0.4 |
| ModifyPositionFuseUniswapV4 | 5 | 1 | 2 | 2 | 0 | 2 | 0.3 |
| SupplyFuseErc4626Market5 | 18 | 1 | 2 | 2 | 0 | 2 | 0.3 |
| UniversalTokenSwapperFuse | 18 | 1 | 2 | 2 | 0 | 2 | 0.3 |
| UniversalTokenSwapperFuseV2 | 14 | 1 | 2 | 2 | 0 | 2 | 0.3 |

## Busiest vaults

Ranked by outer actions. The callback column is additional. Repeated names correspond to different addresses in the [vault inventory](ipor-vaults.csv). The [installed addresses](ipor-installed.csv) and [action ledger](ipor-actions.csv) support per-vault comparisons.

| Chain | Vault | Batches | Actions | Callbacks |
|---|---|---|---|---|
| Base | Tokenized Stocks Yield | 1029 | 2659 | 0 |
| HyperEVM | TAU Labs TSYV Basis Leg | 921 | 921 | 0 |
| Base | Google Carry Trade | 175 | 638 | 0 |
| Base | Base USDC Lending Optimizer | 122 | 534 | 0 |
| Base | Meta Carry Trade | 137 | 471 | 0 |
| Base | Nvidia Carry Trade | 119 | 391 | 0 |
| Base | USDC Lending Optimizer | 115 | 354 | 0 |
| Base | Apple Carry Trade | 83 | 319 | 0 |
| Ethereum | Ensuro IPOR Vault | 15 | 207 | 0 |
| Base | USDC Lending Optimizer Tezos | 24 | 144 | 0 |
| Ethereum | Bitcoin Dollar USDC | 33 | 83 | 39 |
| Base | Nvidia Carry Trade | 24 | 83 | 0 |
| Base | Meta Carry Trade | 27 | 80 | 0 |
| Base | TAU cbETH Dynamic Looping | 65 | 73 | 447 |
| Ethereum | TESS USDC Lending Optimiser | 6 | 68 | 0 |

**YieldNest priority.** Keep target and selector grants in Guard. Add reusable validators for receiver, market and subaccount restrictions. Add a tightly scoped swap execution path that measures actual balance deltas at a consistent price basis and reverts on poor execution. For strategies with leverage, check final debt and collateral after the whole batch and its callbacks. Only adopt the specialized order and cross-chain logic where a strategy needs it.
