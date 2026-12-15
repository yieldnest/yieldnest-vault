# ZK proofs in the YieldNest stack

Engineering reference · 14 December 2026 · `yieldnest-vault` at `5f46950` · Design options under evaluation

**Start with a read-only report of the vault's underlying exposures.** A parent vault can price three different strategies while all three depend on the same lending protocol. Proving the combined exposure gives depositors and curators information that a share price alone cannot convey. A reporting prototype can run alongside current accounting without permission to move funds, issue shares or change NAV.

For instruction allowlists, start with ordinary Merkle proofs. For cheap checks on current balances, keep using Solidity. Use a validity proof when the work spans many contracts, historical observations or chains, or when some inputs need to stay private.

[Use cases](#use-cases) · [First prototype](#first-prototype) · [Execution](#execution) · [Accounting](#accounting) · [Settlement and privacy](#settlement-and-privacy) · [Tools](#tools) · [Standards](#standards) · [Release criteria](#release-criteria)

## What a proof establishes

| Mechanism | Claim a verifier can check | Remaining assumption |
|---|---|---|
| Direct Solidity check | A current balance or parameter satisfies a bound | The contract being queried has the intended semantics |
| Merkle membership proof | A specific instruction or entitlement belongs to a committed set | Whoever chose the root included the right entries |
| Account or storage proof | A value existed at a particular state root | The root is authentic and sufficiently recent, and the storage layout is understood |
| Validity proof from a circuit or zkVM | An approved program produced the claimed output from inputs satisfying its checks | The program, input authentication, coverage and verifier are correct |
| Zero knowledge | The proof can conceal designated witnesses while establishing the claim | Public inputs, transactions and metadata can still reveal information |
| Fully homomorphic encryption (FHE) | A system can compute on encrypted values | Decryption permissions, availability and integrity depend on the implementation |

A zkVM executes a program inside a proof system. A coprocessor combines off-chain computation with data access and verification. Neither automatically establishes that the program included every position, that the oracle price was fair, or that a historical result still applies.

## Use cases

Priorities reflect expected value for this repository and the consequences of an incorrect proof. They are recommendations, not implementation status.

| Order | Application | What to verify | Integration and simpler alternative |
|---|---|---|---|
| 1 | Nested strategy exposure | Aggregate assets, debt, leverage and protocol concentration across wrappers | Read-only companion to [Provider](../src/module/Provider.sol) and [BaseStrategy](../src/strategy/BaseStrategy.sol). Start with an ordinary indexer as a reference |
| 2 | Instruction permissions | Each operation belongs to the strategist's approved set | Merkle adapter in front of [BaseVault.processor](../src/BaseVault.sol#L959). Keep current rules for small sets |
| 3 | NAV second opinion | Reconcile positions, liabilities, prices and supply at one snapshot | Compare against [VaultLib](../src/library/VaultLib.sol#L420) independently. Alert first |
| 4 | Oracle methodology | Approved sources, sampling windows, decimals, median or time-weighted average | Separate verified feed consumed by Provider. Simple freshness and movement bounds belong on-chain |
| 5 | Historical reporting and rewards | Time-weighted balances, fee-adjusted returns, drawdowns and Seeds allocations | Prove complete event ranges and publish a distribution root. Merkle claims alone trust the publisher |
| 6 | Portfolio risk and execution quality | A proposed batch meets leverage, liquidity, concentration and routing constraints | Bind the batch and starting state, then enforce realized outputs and risk bounds atomically |
| 7 | Cross-chain accounting | Remote ownership, debt and funds in transit at accepted source blocks | Extend the state relay with authenticated roots and reconciliation. Define finality separately for each chain |
| 8 | Withdrawal settlement | Eligible requests, ordering, fees, rounding and total payouts for an epoch | Prove allocation once, then use individual Merkle claims. A future queue feature |
| 9 | Fee attribution | Separate flows, investment income, revaluation, recoveries and costs under a declared policy | Use [FeeHooks](../src/hooks/FeeHooks.sol#L80) for current arithmetic. Historical attribution needs additional records |
| 10 | Deployment and governance | Configuration, role history and proposed changes match a versioned policy | Begin with [roles](../script/verification/RolesVerification.sol), [rules](../script/verification/RulesVerification.sol) and [vault checks](../script/verification/VaultVerification.sol) |
| 11 | Private shares and eligibility | Ownership, conservation, authorization, eligibility and unique spends | Optional shielded share pool with separate entry and exit adapters |

**Scope limits.** A reserve report needs liabilities and a complete position universe to support a solvency claim. A buffer balance at a past block cannot guarantee today's exit liquidity. Daily samples cannot prove continuous risk compliance. A route comparison only establishes the best result among the routes modeled. The same execution constraints can apply to human and AI operators without proving how an operator made its decision.

## First prototype

### Prove aggregate exposure at one block

Suppose a vault has $100m of net assets with no leverage. Each strategy holds a mix of positions.

| Strategy | Parent allocation | Fraction deployed to Morpho | Parent exposure to Morpho |
|---|---:|---:|---:|
| A | $40m | 50% | $20m |
| B | $35m | 100% | $35m |
| C | $25m | 40% | $10m |
| **Total** | **$100m** | | **$65m** |

A 50% protocol limit would be breached even though no individual strategy exceeds 40% of NAV. The [current rate provider](../src/module/Provider.sol#L46) uses `convertToAssets` for several positions. That gives a conversion rate but does not describe the underlying allocation.

1. Select one Ethereum vault, one finalized block and two supported strategy types. Start with spot assets and transparent ERC-4626 positions. Exclude unused Curve and legacy Withdrawer routes from the initial integration. If either actually holds value, report incomplete coverage.
2. Authenticate the block against an accepted chain anchor. Read [getAssets](../src/BaseVault.sol#L402), token balances, native-asset policy, child holdings, supply, debt and pricing inputs at that block.
3. Derive the position universe from authenticated registries and approved adapters. Reject cycles, unknown implementations and unsupported liabilities. Count the parent's proportional claim on a child exactly once. Keep gross exposure separate from net value.
4. Calculate values in base-asset units, carry explicit decimals and define rounding. Report default-asset NAV separately. Record the age of cached child valuations even when their storage proofs are fresh.
5. Produce the report off-chain. A standalone contract verifies the proof, program identity and block commitment, then publishes the report digest. Give this contract no vault roles.
6. Recompute the same block independently with a Foundry fork and an indexer. Compare against both cached and recomputed vault totals. Explain differences before considering enforcement.

Suggested public statement, with the full exposure breakdown available separately for inspection:

```solidity
struct PortfolioReport {
    uint256 chainId;
    address vault;
    uint256 blockNumber;
    bytes32 blockHash;
    bytes32 policyHash;
    bytes32 registryHash;
    bytes32 exposureRoot;
    uint256 grossAssetsBase;
    uint256 liabilitiesBase;
    uint256 totalSupply;
    uint256 liquidAssetsBase;
}
```

The verifier must check the approved program and authenticate the snapshot independently of the submitter. Bind the report encoding and units to a version. Publish the data needed to reconstruct the exposure root. A root alone does not tell a depositor what the vault holds.

**First milestone:** demonstrate the $65m result, reject an omitted child, stale block, changed policy and double-counted wrapper, and measure proving time, memory, cost, calldata and verification gas. Compare with direct reads and an indexer. Stop at reporting if on-chain verification offers no practical benefit.

## Execution

[Veda's Manager](https://docs.veda.tech/architecture-and-flow-of-funds/core-components) and [Makina's Caliber](https://docs.makina.finance/contracts/core/caliber/contract.Caliber) use Merkle membership for permitted instructions. This is a useful baseline before implementing a zkVM policy.

```text
Authorized strategist
    -> Proposed ProofProcessor adapter
        -> Verify policy, proof, nonce and deadline
        -> BaseVault.processor
            -> Guard.validateCall for each operation
            -> External calls
        -> Check realized postconditions or revert the transaction
```

- **Integration point.** [IValidator](../src/interface/IValidator.sol) receives only target, ETH value and target calldata. [Guard](../src/module/Guard.sol#L9) returns after the custom validator, skipping generic parameter checks. [VaultLib.processor](../src/library/VaultLib.sol#L492) forwards that same calldata to the target. An outer adapter gives a batch proof its own argument and preserves existing Guard behavior.
- **Authority.** In an opt-in deployment the adapter holds `PROCESSOR_ROLE`. Authenticate strategists at the adapter. Inventory other role holders, hooks and emergency paths. Any direct processor authority can bypass the adapter. Preserve required automation deliberately.
- **Binding.** Commit to chain, vault, adapter, strategist, ordered targets, values and full calldata, policy version, program identity, snapshot, nonce and expiry. Use unambiguous encoding, equal array lengths, single-use authorization and reentrancy protection.
- **Execution.** A proof of simulation can go stale. Enforce minimum output, authorized recipients, residual allowances and relevant final-state limits on-chain. Retain per-call restrictions for intermediate states. A timelocked policy update must invalidate obsolete proofs.
- **Failure.** An unavailable prover should halt proof-dependent allocations without disabling ordinary exits. Test that separation with actual hook and buffer configurations.

## Accounting

The current [accounting pipeline](../src/library/VaultLib.sol#L447) snapshots totals, runs hooks, refreshes the cache through the vault's virtual computation and then runs post-accounting hooks. Preserve these semantics during any experiment.

| Situation | What a proof can contribute | What must remain explicit |
|---|---|---|
| Live-to-cached transition | Reconcile the opening value | Keep the [existing baseline synchronization](../src/BaseVault.sol#L893). Live-mode principal and yield do not become fee-bearing on transition |
| Stale cached NAV | Establish the correct value at a past block | Reconcile subsequent flows, child updates and fee mints. Never overwrite today's cache with a past total |
| Oracle rises 50% | Establish the source and computation behind the move | Decide whether to accept, delay or review the valuation and whether appreciation counts as yield |
| Loss followed by recovery | Demonstrate the historical path | Preserve the chosen fee policy. A high-water mark would be a separate economic change |
| Remote assets | Establish balances against accepted roots | Deduplicate bridge messages and in-flight value, account for debt, bound snapshot skew and handle reorgs |

[Lido's second-opinion proposal](https://research.lido.fi/t/proposal-second-opinion-zk-oracle/10662) and [sanity checker](https://docs.lido.fi/contracts/oracle-report-sanity-checker/) illustrate independent corroboration for exceptional accounting reports. For YieldNest, avoid granting a reporting verifier the hook's privileged [mintShares](../src/BaseVault.sol#L973) authority.

## Settlement and privacy

For a future epoch queue, commit to the complete ordered request set before settlement. Prove eligibility, cancellations, available funding, fee and rounding policy, partial fills and carryover. Bind output totals and claim root to the epoch. Prevent duplicate claims and publish enough data for users to reconstruct their proofs. Test an unavailable operator and an underfunded epoch.

For private vaults, keep public ERC-4626 shares in a separate pool. Prove that outstanding notes remain backed, spends are unique and transfers meet the current policy. Distinguish deposit provenance from ongoing investor eligibility.

| Goal | Reference | What remains observable or trusted |
|---|---|---|
| Hide balances and individual batch amounts | [Zama on Morpho](https://www.zama.org/post/confidential-defi-at-scale) and [OpenZeppelin BatcherConfidential](https://docs.openzeppelin.com/confidential-contracts/api/finance) | Participation, aggregate flows, wrap amounts and sparse batches can reveal positions |
| Hide ownership links | [Privacy Pools yield shares](https://docs.privacypools.com/concepts/yield-shares) and [threat model](https://docs.privacypools.com/introduction/threat-model) | Entry and exit amounts, timing, association-set policy and proof availability |
| Execute public DeFi operations through a private wallet | [RAILGUN Cookbook](https://docs.railgun.org/developer-guide/cookbook/write/recipe) | The public adapter's calls remain observable |

A pooled adapter can change caller-specific withdrawal fees. Review referral events and fee overrides. Separate a public exit in vault shares from redemption into underlying assets, which still depends on vault pause state and buffer liquidity. Define recovery if the association provider stalls. Expiring disclosure access cannot revoke previously decrypted information. A verifier upgrade that authorizes arbitrary notes is a custody risk. Preserve nullifier history during migrations and obtain legal review before promising compliance.

## Tools

| Tool | What it supplies | What YieldNest still owns |
|---|---|---|
| [OpenZeppelin Merkle Tree](https://github.com/OpenZeppelin/merkle-tree) and [MerkleProof](https://docs.openzeppelin.com/contracts/5.x/api/utils/cryptography#MerkleProof) | TypeScript tree builder and Solidity verifier, already vendored on the Solidity side | Leaf schema, root governance, decoder correctness and tree publication |
| [Zodiac Roles](https://github.com/gnosisguild/zodiac-modifier-roles) | Smart-account transaction filtering and allowances | Adapter design and policy translation. Useful as a non-ZK alternative |
| [Steel](https://boundless-xyz.github.io/steel/risc0_steel/) on [RISC Zero](https://github.com/risc0/risc0-ethereum) | Authenticated EVM reads in a Rust guest, host tooling and an ERC-20 example | Portfolio program, input coverage, accepted block commitments and Solidity consumer. First prototype candidate |
| [Brevis Pico](https://github.com/brevis-network/Pico-zkCoprocessor) and [data access guide](https://coprocessor-docs.brevis.network/developer-guide/brevis-app-workflow/data-access-module.html) | Historical transaction, receipt and storage inputs | Range completeness, accounting methodology, supported networks and version compatibility. Check which SDK each example targets |
| [SP1](https://github.com/succinctlabs/sp1) | General Rust zkVM | Guest program, authenticated inputs, proving operations and verifier integration |
| [Herodotus Data Processor](https://docs.herodotus.dev/herodotus-docs/developers/data-processor) | Storage proofs and historical computation | Source-chain anchors, finality and cross-chain valuation rules |
| [Boundless ZK Price Feeds](https://github.com/boundless-xyz/zk-price-feeds) | Example of proven multi-block DEX pricing | Market selection, liquidity, freshness and fallback policy. Repository labels it unaudited alpha |
| [DIA ZK](https://www.diadata.org/zktls-oracle/) | Vendor integration for authenticated API data and selective disclosure | Custodian reliability and completeness. A genuine API response can still omit liabilities |
| [Noir](https://noir-lang.org/docs/) and [gnark](https://github.com/Consensys/gnark) | Custom circuit development | Constraints, witness generation, setup, audits and choice of verifier. Consider after the statement stabilizes |

None of these tools supplies a complete audited YieldNest portfolio model. Start with a pinned example, verify one historical balance, then add a second contract and compare the results with RPC reads at the same block.

### Cryptographic dependencies

The [Ethereum Foundation's BN254 warning](https://blog.ethereum.org/en/2026/12/06/bn254-security-warning) makes the final verifier a selection criterion. Avoid new production dependence on BN254. Inspect every stage, including recursion and final compression. The [RISC Zero Groth16 verifier](https://github.com/risc0/risc0-ethereum/blob/main/contracts/src/groth16/Groth16Verifier.sol) illustrates why a STARK-based guest computation alone cannot settle that question.

Evaluate a transparent STARK verification path or benchmark BLS12-381 where available. [gnark's BLS12-381 verifier code](https://github.com/Consensys/gnark/blob/master/backend/groth16/bls12-381/verify.go) is a research starting point. Groth16 still needs a trusted setup. Confirm chain support and use a separate Pectra-capable test environment for precompile experiments. The [repository default](../foundry.toml) targets Cancun.

## Standards

| Reference | Applicability |
|---|---|
| [ERC-4626](https://eips.ethereum.org/EIPS/eip-4626) · [ERC-7540](https://eips.ethereum.org/EIPS/eip-7540) · [ERC-7575](https://eips.ethereum.org/EIPS/eip-7575) | Public vault interface, asynchronous requests and multi-asset entry points. The existing multi-asset extension does not establish compliance with the latter two |
| [EIP-1186](https://eips.ethereum.org/EIPS/eip-1186) · [EIP-4788](https://eips.ethereum.org/EIPS/eip-4788) | RPC account and storage proofs, and beacon block roots accessible in the EVM. Neither supplies arbitrary remote-chain finality |
| [EIP-2537](https://eips.ethereum.org/EIPS/eip-2537) | BLS12-381 precompiles for compatible networks |
| [ERC-7984](https://eips.ethereum.org/EIPS/eip-7984) · [ERC-3643](https://eips.ethereum.org/EIPS/eip-3643) · [ERC-5564](https://eips.ethereum.org/EIPS/eip-5564) | Confidential amounts, permissioned transfers and stealth addresses address separate requirements |
| [EIP-8182](https://eips.ethereum.org/EIPS/eip-8182) · [ERC-8065](https://eips.ethereum.org/EIPS/eip-8065) | Research references for shielded assets and private token movement |
| [EIP-8288](https://eips.ethereum.org/EIPS/eip-8288) · [EIP-8141](https://eips.ethereum.org/EIPS/eip-8141) · [leanPCS proposal](https://github.com/leanEthereum/leanPCS/pull/15) | Track aggregation and proof frames. Gas, verifier details and availability remain uncertain. Budget for changes to proof submission and witness masking |

## Release criteria

1. **Define the claim.** Document public inputs, private witnesses, allowed data sources, units, rounding, inclusions, exclusions and the exact code version. Distinguish an unknown value from zero.
2. **Verify the trust chain.** Pin the guest binary, verifier, keys and dependencies. Verify the approved program and output digest on-chain. Authenticate the chain anchor and reject stale, conflicting and replayed reports.
3. **Run negative and differential tests.** Include missing debt, stale child rates, duplicate collateral, unsupported positions, mixed decimals, policy changes, mismatched calldata and a fork reorganization. Compare against an independently implemented calculation.
4. **Measure operational cost.** Record median and tail proving latency, p95 report age, cost per report, verification gas, proof size, failure rate and recovery time. Compare against the simplest implementation that meets the same trust requirements.
5. **Preserve availability.** Model prover outages, unavailable data, revoked policies and verifier replacement. Test emergency procedures without creating an unrestricted fallback. Publish reconstruction data for user claims.
6. **Separate rollout stages.** Begin with offline comparison, then publish read-only reports, then consider alerts or bounded enforcement. Require independent review before a proof can influence pricing, fees, execution or withdrawals. Timelock verifier and policy upgrades, separate pause authority and test migration.

**Decision after the pilot:** proceed only if the proof materially improves on an independently reproducible indexer or direct on-chain check. The first deliverable should explain where the vault's risk sits, how complete the analysis is and which block it describes.
