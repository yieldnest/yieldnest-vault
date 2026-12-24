# From curator mandate to vault configuration

**Design proposal · 24 December 2026** · [Infrastructure roadmap](vault-infrastructure-roadmap.md)

A curator can have permission to supply up to 10 million USDC per call and still be unable to supply 10 million today. If a $100 million vault already has $25 million in Aave and caps Aave at 30%, only $5 million of headroom remains at par.

| Component | Question | Where the decision belongs |
|---|---|---|
| Advanced curator policies | Can this caller supply this asset on behalf of this vault? | Onchain before each call |
| Portfolio risk limits | Would the resulting allocation leave the vault within its mandate? | Onchain during execution, before the batch commits |
| Declarative configuration SDK | What transactions implement the mandate, and what would change? | Offchain during setup, review and ongoing verification |

Today [Guard.sol](../src/module/Guard.sol) shares target and selector rules across processors. A custom validator replaces the generic address checks. [VaultLib.sol](../src/library/VaultLib.sol) checks calls individually. The following example describes proposed capabilities. The YAML is illustrative and cannot be deployed directly.

## Advanced curator policies

Assign permissions to the caller authenticated by the vault. If two teams use one Safe, the vault sees one caller. Separate policies need distinct authenticated identities. Deny unlisted calls by default.

Under [Guard V2](https://github.com/yieldnest/tx-guard/blob/8274b11370f95fcad20e8e44c6b5dee4ad3f1a1c/docs/specification.md), a lending curator could supply USDC while a recovery operator could only withdraw it to the vault. A supply rule pins the pool, asset, beneficiary, referral code and native value. A separate bounded approval rule would be needed if the vault lacks allowance. For swaps, a custom validator can check the route and quoted minimum output. A settlement check measures what the vault actually received.

## Portfolio risk limits

Apply limits across all curators sharing the vault. Measure fresh exposure and net asset value (NAV) in the same unit after executing the batch. A stale cached NAV can give the wrong denominator. This example assumes direct holdings, no debt, USDC at par and no transaction loss. Only idle USDC counts as reserves here.

Start each row with $100 million NAV, $25 million supplied and $20 million idle. Other holdings account for $55 million.

| Proposed action | Call policy | Resulting Aave / idle | Outcome |
|---|---|---|---|
| Lending curator supplies $5m | Pass | 30% / 15% | Accept at the inclusive cap |
| Lending curator supplies $10m | Pass | 35% / 10% | Revert the whole batch |
| Lending curator supplies $3m twice | Both pass | 31% / 14% | Revert both calls together |
| Recovery operator supplies $1m | Deny | Unchanged | Reject before execution |

Check recipients and approvals immediately. Check aggregate exposure at batch end so a rebalance can move between markets. If market moves already put exposure above the cap, define an explicit recovery policy that permits reductions while preserving other safeguards. A processor check alone cannot prevent passive drift or changes caused by user flows.

## Declarative configuration SDK

A proposed configuration fragment for the lending curator follows. Names resolve through a versioned chain address book. Amounts are whole-token decimal strings and 10,000 basis points equal 100%.

```yaml
chainId: 1
curator: lendingSafe
calls:
  - target: aavePool
    signature: "supply(address,uint256,address,uint16)"
    maxValueWei: "0"
    asset: USDC
    maxAmount: "10000000"
    beneficiary: SELF
    referralCode: 0
portfolio:
  maxExposureBps: { Aave: 3000 }
  minIdleBps: { USDC: 1000 }
```

1. **Resolve and validate.** Pin the chain, addresses, ABIs, token decimals and implementation versions. Reject unsupported rules or missing exposure measurements. A shared Guard rule cannot silently stand in for curator-specific authorization.
2. **Compile and review.** For six-decimal USDC, emit the amount range `[1, 10000000000000]` in raw units. Produce a deterministic manifest, permission diff and ordered Safe or timelock transactions. Show the reviewer when a change raises a cap or adds a spender.
3. **Simulate.** Run the table above on a pinned fork. Separately test a reserve breach with Aave at 20% and idle USDC at 12%. Supplying 3% leaves Aave within its cap but only 9% idle. Assert that rejection rolls back balances and approvals.
4. **Verify.** Independently read back roles, effective rules, validators and risk settings after execution. Compare them with the mandate and report drift. Simulation alone cannot enforce future allocations.

**First deliverable.** Generate a read-only diff for one existing vault. List unsupported controls explicitly before adding transaction generation. See the [launch workflow](vault-infrastructure-roadmap.md#repeatable-launch-workflow) for deployment checks.
