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

The user experience is deliberately identical to a WhatsApp-group arisan —
except the "organizer" is a smart contract and the cash box is encrypted.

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
- Winner selection in the current build uses a picker stub; the Chainlink VRF
  adapter for BNB Chain is the next milestone before mainnet claims.

## Contract interface

| Function | Who | What it does |
|---|---|---|
| `TontineCircle(asset, amount, period, memberCount, picker)` | creator | Deploy a circle with fixed rules |
| `join()` | members | Fill the circle; starts round 1 when full |
| `deposit(encAmount, proof)` | members | Pay this round's contribution (confidential) |
| `settleRound(round)` | anyone | After full payment or past deadline: kick defaulters, pick winner, release pot |
| `winnerOf(round)` / `hasWon(addr)` / `kicked(addr)` | anyone | Public circle state (no amounts) |

Randomness is pluggable via `IWinnerPicker` — tests use a deterministic stub,
production uses a Chainlink VRF adapter.

## Tech stack

- **Zama fhEVM** — `@fhevm/solidity` FHE library, ERC-7984 confidential token
  standard, Relayer SDK (client-side encryption)
- **Solidity 0.8.27** + Foundry (soldeer dependencies, FHE runs in-test)
- **Chainlink VRF V2** — winner selection on BNB Chain (adapter in progress)
- **BNB Smart Chain testnet** — deployment target
- **17 tests** covering the full lifecycle, GitHub Actions CI, verified via a
  fresh-clone build

## Architecture

Setiap komponen mengerjakan satu tugas lalu meneruskan hasilnya ke komponen berikutnya:

| # | Komponen | Tugas | Diterima dari | Diteruskan ke | Data yang mengalir |
|---|----------|-------|---------------|---------------|--------------------|
| 1 | **Web app** (Next.js + embedded wallet) | Onboarding user tanpa seed phrase; buat wallet pseudonymous per circle | User (browser) | Relayer SDK | Identitas, pilihan circle, perintah deposit |
| 2 | **Zama Relayer SDK** (client-side encryption) | Enkripsi nominal deposit jadi ciphertext sebelum keluar dari perangkat user | Web app (#1) | TontineCircle (#3) | `externalEuint64` + input proof (nominal tak terbaca chain) |
| 3 | **TontineCircle** (BSC) | Kunci uang semua member; terima deposit confidential; jalankan round | Relayer SDK (#2) | IWinnerPicker (#4) | Saldo pot terenkripsi (`encPotOf`), daftar member eligible |
| 4 | **IWinnerPicker → Chainlink VRF V2** | Terima permintaan angka acak (`requestWinner`), teruskan ke koordinator Chainlink | TontineCircle (#3) | VRF Coordinator | `requestRandomWords` + subscription LINK |
| 5 | **VRF Coordinator → callback** | Kirim angka acak terverifikasi kembali via `rawFulfillRandomWords` → adapter → `TontineCircle.receiveWinner` (clamp modulo kandidat) | VRF Coordinator | TontineCircle (#3) | `winnerIndex` acak terverifikasi |
| 6 | **Circle funds → winner** | Transfer pot (ciphertext) + beri ACL dekrip ke pemenang | VRF callback (#4) | Winner | Payout terenkripsi; hanya pemenang yang bisa membukanya |

Alur lengkapnya: **(1) Web app → (2) Enkripsi → (3) Kontrak menyimpan → (4) VRF memilih → (5) Kontrak membayar pemenang** — tidak ada satu langkah pun yang butuh kepercayaan ke manusia atau tim.

## Roadmap

Done:
- [x] Core contract: encrypted deposits, rule enforcement, rounds, kicks
- [x] 17 tests green, fresh-clone verified
- [x] Pluggable winner-picker architecture
- [x] Security review pass (second-opinion LLM review, all findings triaged)

Next up (honest about what's not built yet):
- [x] Chainlink VRF V2 adapter (`VrfWinnerPicker`) — two-phase request/fulfill handshake, tested end-to-end against a mock coordinator
- [ ] BSC testnet deployment + Sourcify verification (adapter needs a funded Chainlink subscription)
- [ ] Web app with embedded wallet (email/social login — no seed phrase)
- [ ] Demo video
- [ ] Async KMS-verification pass for deposit amounts (closes the
      "wrong-size contribution counts as paid" limitation)

## Getting started

```bash
git clone https://github.com/chamatamu/Tontine.git
cd Tontine
forge soldeer install
forge install OpenZeppelin/openzeppelin-contracts --no-commit
forge test
```

Try the live bot-style demo and the deployed testnet instance — links added
here as they ship.

## Privacy disclaimer

Tontine is a hackathon build. The confidential layer is real (Zama FHE on
BSC), but the current implementation runs against testnet mocks and a stub
randomness source. Wrapping tokens into the confidential standard is a public
onchain event. Tontine hides contribution amounts and member identity from
chain observers — it does not hide the circle's existence or its rules.

## License

MIT

## Built for

BNB Privacy Hackathon 2026 → [HackQuest](https://www.hackquest.io/hackathons/BNB-Privacy-Hackathon) → Zama — Confidential Onchain Finance
