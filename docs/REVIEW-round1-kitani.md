# Security Review: TontineCircle

## Findings

**1. CRITICAL — `settleRound`: Duplicated state-transition block causes `currentRound` to advance twice per round**

The `if (round == memberCount) { settled = true; … } else { currentRound = round + 1; … }` block appears **twice** in `settleRound` — once before the pot transfer and once after. On the first execution, `currentRound` is incremented to `round + 1`. On the second execution, it is incremented *again* to `round + 2`. This skips an entire round: members can never deposit into the skipped round (the `deposit` function reads `currentRound` which is now two ahead), `paidCount` for the skipped round stays at 0, and `settleRound` for that round will revert with `RoundNotFull` forever. The circle permanently stalls, locking all funds.

---

**2. CRITICAL — `settleRound`: No validation that `winnerIndex < members.length`**

`winnerPicker.pickWinner` returns a `uint256`. The interface docstring says it may return `type(uint256).max` when no member is eligible, but `settleRound` does `address winner = members[winnerIndex]` with no bounds check. If the picker returns an out-of-range index (malicious picker, bug, or the documented sentinel value), the Solidity array access reverts — but more critically, a compromised or buggy picker could return any index, giving it arbitrary control over who receives the pot. A pluggable oracle should not be trusted blindly; add `if (winnerIndex >= members.length) revert …`.

---

**3. CRITICAL — `settleRound`: `confidentialTransfer` to a non-member winner without prior ACL grant**

`asset.confidentialTransfer(winner, …)` is called on the ERC-7984 token. The token's `confidentialTransfer` typically requires the *sender* (this contract) to have an ACL grant on the handle for the *recipient*, and the contract must have been granted the handle by the FHE coprocessor. The code does `FHE.allow(encPot, winner)` but never calls `FHE.allowThis(encPot)` *before* the transfer in a way that the token contract can verify — more importantly, the token contract itself needs ACL access to the handle to process the transfer. The `""` empty `inputProof` is also suspicious; most ERC-7984 implementations require a valid proof for the external handle. This will likely revert, locking the pot.

---

**4. HIGH — `deposit`: No verification that the encrypted amount equals `perPeriodAmount`**

The comment says "the contract enforces the confidential token received the full amount" but no such enforcement exists in the code. `deposit` accepts any `externalEuint64 encAmount` and passes it straight to `confidentialTransferFrom`. A member could deposit a smaller amount (e.g., 1 wei encrypted) and still be marked as `paid[round][msg.sender] = true`. The pot calculation in `settleRound` uses `perPeriodAmount * memberCount` regardless of actual deposits, so the winner receives more than was deposited, and the contract accumulates a deficit — draining funds from later rounds or locking them.

---

**5. HIGH — `markDefault`: Double grace-period delay and wrong error semantics**

The deadline check `block.timestamp <= roundDeadline[round]` already includes the grace period (set in `join`/`settleRound` as `periodLength + gracePeriod`). Then the second check `block.timestamp <= roundDeadline[round] + gracePeriod` adds *another* grace period on top, making the effective default window `2 × gracePeriod` past `periodLength`. Additionally, `markDefault` reverts with `RoundNotFull` and `CircleNotStarted` — semantically wrong errors that will confuse integrators and front-ends.

---

**6. HIGH — `markDefault`: No check that `member` is actually a circle member**

`markDefault` accepts any `address member` argument. A caller can pass an address that never joined, incrementing `paidCount[round]` for a phantom member. Since `paidCount` is the gate for `settleRound`, this lets anyone artificially close rounds by calling `markDefault` with arbitrary addresses after the deadline, bypassing real deposits.

---

**7. HIGH — `markDefault`: No cap on how many defaults can be marked per round**

`paidCount[round]` is incremented once per `markDefault` call with no bound. After the deadline, a griefing caller can call `markDefault` repeatedly with different addresses (or the same address — there's no `paid[round][member]` guard for non-members since `paid` is only set in `deposit`). This inflates `paidCount` past `memberCount`, and since `settleRound` checks `paidCount[round] != memberCount` (strict equality), the round can never be settled — permanently locking funds.

---

**8. MEDIUM — `nonReentrant` reverts with `CircleNotStarted` instead of a reentrancy-specific error**

The `nonReentrant` modifier reverts with `CircleNotStarted()` on reentry. This is semantically misleading and will cause confusion during debugging and integration. It also means a legitimate call to `deposit` or `settleRound` before the circle starts (which already has its own `CircleNotStarted` check) is indistinguishable from a reentrancy attempt.

---

**9. MEDIUM — `settleRound`: Pot amount `perPeriodAmount * memberCount` ignores defaults**

The pot is always `perPeriodAmount * memberCount`, but if members defaulted, fewer actual deposits were made. The contract transfers more to the winner than was collected, creating an underfunded state. Subsequent rounds will fail to pay out, or the token contract will revert on insufficient balance.

---

**10. LOW — `join`: No mechanism to prevent griefing via sybil joins before circle starts**

Since `join` is permissionless and the circle starts when `members.length == memberCount`, a single actor can join all slots with fresh addresses (the privacy note says "fresh wallet per circle"), then `markDefault` every member after the deadline, and the circle completes with zero real deposits but the contract still tries to transfer `perPeriodAmount * memberCount` to a winner — draining any pre-funded balance or reverting.
---
## Disposition (all findings addressed)

1. CRITICAL duplicated state block — FIXED (block removed; consequence was idempotent re-set of currentRound, not a skip, but removed anyway).
2. CRITICAL winnerIndex unbounded — FIXED (bounds check + exact-size trimmed array handed to the picker).
3. CRITICAL ACL/proof on payout — PARTIAL: FHE.allowThis + FHE.allow(pot, winner) present; empty inputProof on an on-chain-created handle must be verified on a live Zama network (testnet deploy next). Tracked.
4. HIGH deposit amount unverified — FIXED (homomorphic FHE.eq + FHE.select zeroes non-exact contributions into the pot). Known limitation: an under-paying member is still marked "paid" (eligible to win a short pot); full fix = async oracle count verification — documented, next iteration.
5. HIGH double grace period — FIXED (markDefault removed entirely; single hard deadline).
6. HIGH markDefault non-member — FIXED (removed with markDefault; auto-default inside settle only touches actual members).
7. HIGH markDefault uncapped — FIXED (auto-default happens once per unpaid member inside settle; kicked members blocked from depositing).
8. MEDIUM reentrancy error semantics — FIXED (dedicated ReentrantCall() error).
9. MEDIUM pot ignores defaults — FIXED (pot = encrypted sum of valid contributions; kicked members contribute/forfeit nothing).
10. LOW sybil joins — MITIGATED (with finding 9 fixed, a sybil-filled circle has an empty pot; nothing to drain).
