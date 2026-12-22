# Tontine — Trustless Savings Circles on BNB Chain + Zama FHE

Target: BNB Privacy Hackathon → Track Zama (Confidential Onchain Finance)
Prize: $10,000 cUSDT · 5 winners · Deadline: Jan 15, 2027, 23:59 UTC

## 1. One-liner

The world's oldest savings method (1B+ ROSCA/tontine users worldwide) — now
trustless: the pot is held by a smart contract, the winner is picked by VRF,
and every contribution amount is encrypted end-to-end (FHE).

## 2. Why it wins (judging criteria mapping)

- Originality: tontine/savings-circle on FHE has no working product; the
  obvious Zama-track ideas (private payroll, DCA, sealed auctions) are crowded.
- Real-world applicability: ROSCAs are used by 1B+ people weekly across West
  Africa (susu/ajo), francophone Africa (tontine), LatAm (cundina/tanda),
  China/Asia (hui), Middle East (gamaiya), Indonesia (arisan). Pain is
  universal: the admin holds the money, keeps the ledger, and can run away.
- Production readiness: deployed on BSC testnet, live web app, tests + CI,
  docs, honest limitation section.

## 3. Product spec (MVP)

Circle lifecycle:
1. Creator opens a circle: member count N, per-period amount A, period length
   P (e.g. 5 members × $20 × weekly), asset = confidential USDC (ERC-7984).
2. Members join via invite link before round 1 starts (embedded wallet —
   email/social login, no seed phrase).
3. Each period: every member deposits A (encrypted amount, euint). The
   contract homomorphically verifies "paid" without revealing values.
4. When all N deposits land, VRF picks the round winner (uniform among
   members who have not won yet). The pot (N × A) transfers to the winner.
5. Repeat N rounds. Every member contributes exactly N×A total and wins
   exactly once — order randomized, contributions private.

Privacy model:
- Contribution amounts: encrypted (FHE) — outsiders see "deposit happened",
  not how much. Members see only their own amounts.
- Winner selection: VRF proof is public and verifiable, but the mapping
  member→wallet can stay pseudonymous if the group wants (member aliases).
- Circle membership can be private (link-gated) — public chain observers
  cannot enumerate members from the contract (member list as encrypted
  registry or off-chain mapping with only commitments on-chain).
- Honest limitation: deposits/withdrawals of the underlying token into the
  confidential wrapper are public on-chain events.

Safety rails (this is where trustless beats a human admin):
- Contract holds funds — admin has NO withdrawal power, ever.
- A member who fails to deposit in a round: circle rule chosen at creation —
  (a) kick + refund their past deposits minus penalty, or (b) their pending
  win is deferred to last. Refunds are computed in FHE and revealed only to
  the affected member.
- Late-deposit grace window per period (configurable).

## 4. Architecture

- Chain: BNB Smart Chain testnet (chainId 97), mainnet-ready.
- Contracts (Solidity + Zama fhEVM / `@fhevm/solidity`):
  - CircleFactory — create/join circles, fee-less entry.
  - TontineCircle — per-circle logic: encrypted deposits (ERC-7984
    confidential transfers), round bookkeeping, penalty/refund rules.
  - WinnerPicker — Chainlink VRF V2 subscription on BNB Chain; uniform pick
    among not-yet-won members; VRF proof emitted as public event.
  - Uses Zama official cUSDCMock (ERC-7984) for demo asset.
- Backend/light: none — pure contract + frontend for MVP.
- Frontend: Next.js (static export ok) + embedded wallet (Particle/Turnkey)
  + Zama Relayer SDK for encrypting amounts client-side.
- Testing: Hardhat + @fhevm/solidity mocks; CI on every push; Sourcify
  verification; red-team checklist (reentrancy on pot payout, VRF overrun,
  deposit-race at round edge, integer rounding on refunds).

## 5. Deliverables for the submission

1. Live web app (GitHub Pages / Vercel) on BSC testnet.
2. Verified contracts (Sourcify exact-match) + architecture doc.
3. 3-minute demo video: create circle → invite → deposits (amounts hidden)
   → VRF winner reveal → payout → next round.
4. Repo: clean, tests green, honest limitation section.
5. X thread + YouTube (same pipeline as IntentsPay).

## 6. Timeline (to Jan 15)

- Dec 22–24: Zama office hours (Dec 22!) + fhEVM template study; contract
  skeleton (factory + circle + VRF stub).
- Dec 25–31: core contracts — encrypted deposits, round state machine,
  penalty/refund logic; unit tests with FHE mocks.
- Jan 1–5: VRF integration on BNB + winner flow; edge-case tests.
- Jan 6–10: web app — create/join/deposit/claim flows + embedded wallet.
- Jan 11–13: deploy testnet, Sourcify, red-team pass, docs, demo video.
- Jan 14–15: buffer, polish, submit.

## 7. Risks & mitigations

- Zama FHE gas costs: keep per-tx FHE ops minimal (one euint per member per
  round); batch verification where possible. Document HCU usage.
- VRF subscription setup on BNB testnet takes time — do it early (Day 1).
- "Why FHE, not just hide amounts off-chain?" — because settlement itself
  (who paid what) must be verifiable on-chain without revealing values;
  commit-reveal leaks on reveal; FHE doesn't. This is THE Zama-track answer.
- Scope creep: no lending/yield on the pot in MVP — savings circle only.
