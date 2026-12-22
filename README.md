# Tontine

<p align="center">
  <em>Trustless rotating savings circles on BNB Chain — the pot is held by a<br>smart contract, contributions are encrypted, and winners are picked by verifiable randomness.</em>
</p>

---

## The problem

Rotating savings circles — **tontine** in francophone Africa, **susu/ajo** in West
Africa, **cundina/tanda** in Latin America, **hui** in East Asia, **gamaiya** in
the Middle East, **arisan** in Indonesia — are one of the world's oldest and most
widely used financial tools. An estimated **1 billion+ people** participate in
one every week.

They all share the same three failure modes:

| Failure | Consequence |
|---|---|
| The organizer holds the cash | One person can run away with the entire pot |
| The ledger is a notebook or spreadsheet | Records get lost, disputed, or manipulated |
| Turn order is decided by the organizer | Favoritism, and no way to prove fairness |

Digital versions exist, but they still keep the money inside a company's bank
account — you trust the company instead of the organizer.

## The solution

Tontine moves the whole circle onchain:

- **The contract holds the pot.** There is no admin key, no withdrawal
  function, nothing to drain. Funds only ever move to a round's winner.
- **Contributions are encrypted end-to-end.** Deposits use ERC-7984
  confidential transfers (Zama FHE). The chain only ever sees ciphertext —
  not who paid how much.
- **Wrong-sized contributions are rejected mathematically.** Each deposit is
  compared homomorphically against the circle rule (`FHE.eq` + `FHE.select`):
  a contribution that doesn't match contributes zero to the pot.
- **Winner selection is verifiable randomness.** A pluggable picker
  (Chainlink VRF in production) chooses among members who haven't won yet —
  the circle bounds-checks the result, so the picker cannot cheat.
- **Defaulting is enforced, not negotiated.** Miss a round past the deadline
  and you are kicked at settlement: your deposits are forfeited, the circle
  continues with the remaining members.

## How it works

```
Creator opens a circle        N members, per-period amount A, period length P
        ↓
Members join via invite link  (per-circle pseudonymous wallet — fresh keys)
        ↓
FOR EACH ROUND r = 1..N:
  every member deposits A     (ERC-7984 confidential transfer — encrypted)
        ↓
  pot = encrypted sum of      (FHE.add accumulator; wrong amounts → zeroed)
  valid contributions
        ↓
  VRF picks the winner        (uniform among members who haven't won yet)
        ↓
  pot transfers to winner     (encrypted payout; only the winner can decrypt)
        ↓
NEXT ROUND — until every member has won exactly once
```

The user experience is deliberately identical to a WhatsApp-group savings
circle — except the "organizer" is a smart contract and the cash box is
encrypted.

## Privacy model

| What's hidden | How |
|---|---|
| Contribution amounts | ERC-7984 encrypted transfers — the chain sees ciphertext |
| Wrong contributions | Homomorphically zeroed (`FHE.eq` + `FHE.select`) — never revealed |
| The pot, until payout | Encrypted accumulator (`encPotOf`); only the round's winner gets ACL to decrypt their payout |
| Member identity | App generates a fresh pseudonymous wallet per circle — accounts are unlinkable across circles |

**Honest limitations (we're transparent about these):**

- Wrapping/unwrapping between regular USDC and the confidential token are
  public onchain events and may be correlatable — a documented property of
  the ERC-7984 model.
- A member who deposits a wrong amount is still marked "paid" (they can win a
  short pot); the deposit is forfeited but full prevention needs an async
  KMS-decrypt verification pass — the production path, documented in
  [DESIGN.md](DESIGN.md).
- The pot's *size* is inferable by insiders (they know N × A); privacy here
  protects against chain observers, not circle members.
- The Chainlink VRF adapter (`VrfWinnerPicker`) is built and tested against a
  mock coordinator; wiring it to a funded BNB Chain subscription at deploy
  time is the remaining step.

## Contract interface

| Function | Who | What it does |
|---|---|---|
| `TontineCircle(asset, amount, period, memberCount, picker)` | creator | Deploy a circle with fixed rules |
| `join()` | members | Fill the circle; starts round 1 when full |
| `deposit(encAmount, proof)` | members | Pay this round's contribution (confidential) |
| `settleRound(round)` | anyone | Kick defaulters past the deadline, then request the winner from the picker |
| `receiveWinner(round, index)` | picker only | Completes settlement: clamps the VRF word, releases the encrypted pot |
| `winnerOf(round)` / `hasWon(addr)` / `kicked(addr)` | anyone | Public circle state (no amounts) |

Randomness is pluggable via `IWinnerPicker` — a two-phase request/fulfill
handshake. Tests use deterministic stubs; production uses the Chainlink VRF
adapter (`VrfWinnerPicker`).

## Architecture

Each component does one job and hands its output to the next:

| # | Component | Job | Receives from | Hands off to | Data flowing |
|---|-----------|-----|---------------|--------------|--------------|
| 1 | **Web app** (Next.js + embedded wallet) | Onboarding without seed phrases; creates a pseudonymous wallet per circle | User (browser) | Relayer SDK | Identity, circle choice, deposit intents |
| 2 | **Zama Relayer SDK** (client-side encryption) | Encrypts the deposit amount into ciphertext before it leaves the user's device | Web app (#1) | TontineCircle (#3) | `externalEuint64` + input proof (unreadable to the chain) |
| 3 | **TontineCircle** (BSC) | Custodies all member funds; accepts confidential deposits; runs rounds | Relayer SDK (#2) | IWinnerPicker (#4) | Encrypted pot balance (`encPotOf`), eligible member list |
| 4 | **IWinnerPicker → Chainlink VRF V2** | Receives the randomness request (`requestWinner`), forwards it to the Chainlink coordinator | TontineCircle (#3) | VRF Coordinator | `requestRandomWords` + LINK subscription |
| 5 | **VRF Coordinator → callback** | Returns verified randomness via `rawFulfillRandomWords` → adapter → `TontineCircle.receiveWinner` (modulo-clamped) | VRF Coordinator | TontineCircle (#3) | Verified random `winnerIndex` |
| 6 | **Circle funds → winner** | Transfers the pot (ciphertext) and grants decrypt ACL to the winner | VRF callback (#4) | Winner | Encrypted payout; only the winner can open it |

Full flow: **(1) Web app → (2) Encryption → (3) Contract custodies → (4) VRF
selects → (5) Contract pays the winner** — no step requires trust in a human
or a team.

## Tech stack

- **Zama fhEVM** — `@fhevm/solidity` FHE library + ERC-7984 confidential
  token standard (contracts), `@zama-fhe/sdk` client-side encryption (web)
- **Solidity 0.8.27** + Foundry (soldeer dependencies, FHE runs in-test)
- **Chainlink VRF V2** — winner selection on BNB Chain
- **BNB Smart Chain testnet** — deployment target
- **23 tests** (14 unit + 8 VRF end-to-end + 1 fuzz invariant suite), GitHub
  Actions CI, verified via a fresh-clone build

## Roadmap

Done:
- [x] Core contract: encrypted deposits, rule enforcement, rounds, kicks
- [x] Two-phase winner selection (`IWinnerPicker` request/fulfill handshake)
- [x] Chainlink VRF V2 adapter (`VrfWinnerPicker`) — tested end-to-end against a mock coordinator
- [x] 23 tests green + fuzz invariant suite (winner uniqueness, no stranded funds)
- [x] Security review pass (second-opinion LLM review, all findings triaged)

Next up (honest about what's not built yet):
- [ ] VRF end-to-end demo (needs LINK in subscription 3586 — [faucet](https://faucets.chain.link/bnb-chain-testnet))
- [ ] Web app with embedded wallet (email/social login — no seed phrase)
- [ ] Demo video
- [ ] Async KMS-verification pass for deposit amounts (closes the
      "wrong-size contribution counts as paid" limitation)

## Deployment — BSC testnet (chain 97)

All contracts verified **full match** on [Sourcify](https://sourcify.dev/#/contracts/chains/97).
Demo circle parameters: 5 members × 100 cUSDC per round × 1 h period.

| Contract | Address |
|---|---|
| TontineCircle (demo, SequentialPicker) | [`0x4fa2d67f4f1378f06da43f9488bc718e175a20cc`](https://sourcify.dev/contract/97/0x4fa2d67f4f1378f06da43f9488bc718e175a20cc) |
| SequentialPicker | [`0x180f9e2c6c625753640af7d0d96155c574cefdac`](https://sourcify.dev/contract/97/0x180f9e2c6c625753640af7d0d96155c574cefdac) |
| TontineCircle (VRF) | [`0xdb4b2c8fcbe4daa36160cd8611608ae892564eab`](https://sourcify.dev/contract/97/0xdb4b2c8fcbe4daa36160cd8611608ae892564eab) |
| VrfWinnerPicker (Chainlink subId 3586) | [`0xda8f14456743ced1afe0b286e267b5e6453b83c8`](https://sourcify.dev/contract/97/0xda8f14456743ced1afe0b286e267b5e6453b83c8) |
| Asset: cUSDCMock (Zama official) | `0xbD875FBC6048461f703691793049Da082CeF9e78` |

The **demo circle** is fully playable: wrap USDCMock → `join()` → confidential
`deposit()` → `settleRound()` → `fulfillWinner()` (second tx, two-phase). The
**VRF circle** is deployed and wired to a live Chainlink subscription; its
first settle needs LINK in sub 3586.

## Getting started

```bash
git clone https://github.com/chamatamu/Tontine.git
cd Tontine
forge soldeer install
forge install OpenZeppelin/openzeppelin-contracts --no-commit
forge test
```

Live demo and testnet deployment links land here as they ship.

## Privacy disclaimer

Tontine is a hackathon build. The confidential layer is real (Zama FHE on
BSC), and the VRF adapter is tested against a mock coordinator — the current
implementation still runs against testnet mocks, and the Chainlink
subscription wiring is pending. Wrapping tokens into the confidential
standard is a public onchain event. Tontine hides contribution amounts and
member identity from chain observers — it does not hide the circle's
existence or its rules.

## License

MIT

## Built for

BNB Privacy Hackathon 2026 → [HackQuest](https://www.hackquest.io/hackathons/BNB-Privacy-Hackathon) → Zama — Confidential Onchain Finance
