# Tontine

**Trustless rotating savings circles on BNB Chain.** The pot is held by a smart
contract — never a human — contributions are **fully encrypted** (Zama FHE /
ERC-7984), and each round's winner is selected by verifiable randomness.

Built for the **BNB Privacy Hackathon 2026 → Zama track (Confidential Onchain
Finance)**.

## The product

Rotating savings circles (tontine / susu / arisan / cundina / hui) are used by
**1B+ people weekly**. The classic failure modes are always the same: the
organizer holds the money, keeps the ledger, and can run away with it.

Tontine removes the trusted party:

- **Contract holds the pot.** No admin, no withdrawal key, nothing to drain.
- **Contributions are encrypted end-to-end.** The chain only sees ciphertext;
  even wrong-sized contributions are homomorphically zeroed out of the pot.
- **Winner selection is verifiable.** A pluggable picker (Chainlink VRF in
  production, deterministic stub in tests) chooses among eligible members;
  the circle bounds-checks the result.
- **Defaulting is enforced, not negotiated.** Miss a round after the deadline
  and you are kicked at settlement — your deposits are forfeited, the circle
  continues without you.

## Contract

`src/TontineCircle.sol` — lifecycle: `join` → per-round `deposit` (confidential
ERC-7984 transfer, amount verified homomorphically via `FHE.eq` + `FHE.select`)
→ `settleRound` (auto-kick past the deadline, VRF winner, encrypted pot payout).

Privacy model and honest limitations are documented in [DESIGN.md](DESIGN.md).

## Build & test

Requires [Foundry](https://getfoundry.sh) (tested with 1.5.x).

```bash
forge soldeer install                                        # fhevm deps
forge install OpenZeppelin/openzeppelin-contracts --no-commit
forge test                                                   # FHE runs in-test
```

17 tests cover the full lifecycle: creation, membership, encrypted deposits,
rule enforcement, deadline kicks, winner selection, pot payouts, and
redeposit-by-kicked-member rejection.

## Deploy

```bash
forge script script/Deploy.s.sol --rpc-url $BSC_TESTNET_RPC --broadcast
```

Testnet deployments and the demo app land here before the submission deadline
(Jan 15, 2027).

## License

MIT
