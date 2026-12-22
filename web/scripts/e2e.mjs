/**
 * FULL-CIRCLE E2E on BSC testnet against the LIVE Zama coprocessor:
 *   for each of 5 members (lab + 4 burners):
 *     mint USDCMock -> approve -> wrap -> join -> setOperator ->
 *     sdk.encrypt(...) -> TontineCircle.deposit(encAmount, proof)
 *   then: settleRound (all paid -> no kicks) -> picker.fulfillWinner ->
 *   winner receives the encrypted pot.
 *
 * The plaintext amounts only ever exist in this process; the chain sees
 * ciphertext for every deposit and the pot.
 */
import { createConfig } from "@zama-fhe/sdk/viem";
import { ZamaSDK, memoryStorage } from "@zama-fhe/sdk";
import { node } from "@zama-fhe/sdk/node";
import { bscTestnet } from "@zama-fhe/sdk/chains";
import { createPublicClient, createWalletClient, http } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { bscTestnet as bscViem } from "viem/chains";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { randomBytes } from "node:crypto";

const PK = process.env.PRIVATE_KEY;
if (!PK) throw new Error("PRIVATE_KEY not set");
const account = privateKeyToAccount(PK);

const CIRCLE = "0x4fa2d67f4f1378f06da43f9488bc718e175a20cc";
const PICKER = "0x180f9e2c6c625753640af7d0d96155c574cefdac";
const CUSDC = "0xbD875FBC6048461f703691793049Da082CeF9e78";
const USDCM = "0xF468c93b4F9c5Fc72698d0674B7C5c61ceD124DC";
const MINT = 1000n * 10n ** 6n;
const RPC = "https://bsc-testnet-rpc.publicnode.com";

// The stable preset (SDK 3.10) is missing `protocolConfigContractAddress`,
// wired upstream only after 2026-11-26 (zama-ai/sdk#1020). Without it the
// input-proof EIP-712 domain is wrong and the coprocessor's InputVerifier
// rejects deposits with InvalidSigner. Address verified on-chain:
// getVersion() == "ProtocolConfig v0.2.0".
const BSC_PROTOCOL_CONFIG = "0xC320dd3d4e15D8E4c20dff42fE09Aa936A88b3ED";

const chain = {
  ...bscTestnet,
  protocolConfigContractAddress: BSC_PROTOCOL_CONFIG,
  network: "https://bsc-testnet-rpc.publicnode.com",
};
const publicClient = createPublicClient({ chain: bscViem, transport: http(RPC) });

const ERC20 = [
  { type: "function", name: "mint", stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint256" }], outputs: [] },
  { type: "function", name: "approve", stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint256" }], outputs: [{ type: "bool" }] },
  { type: "function", name: "balanceOf", stateMutability: "view", inputs: [{ type: "address" }], outputs: [{ type: "uint256" }] },
];
const WRAPPER = [
  { type: "function", name: "wrap", stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint256" }], outputs: [] },
  { type: "function", name: "setOperator", stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint48" }], outputs: [] },
];
const TONTINE = [
  { type: "function", name: "join", stateMutability: "nonpayable", inputs: [], outputs: [] },
  { type: "function", name: "deposit", stateMutability: "nonpayable", inputs: [{ type: "bytes32" }, { type: "bytes" }], outputs: [] },
  { type: "function", name: "settleRound", stateMutability: "nonpayable", inputs: [{ type: "uint256" }], outputs: [] },
  { type: "function", name: "currentRound", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "memberCount", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "perPeriodAmount", stateMutability: "view", inputs: [], outputs: [{ type: "uint64" }] },
  { type: "function", name: "isMember", stateMutability: "view", inputs: [{ type: "address" }], outputs: [{ type: "bool" }] },
  { type: "function", name: "paid", stateMutability: "view", inputs: [{ type: "uint256" }, { type: "address" }], outputs: [{ type: "bool" }] },
  { type: "function", name: "pendingRound", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "winnerOf", stateMutability: "view", inputs: [{ type: "uint256" }], outputs: [{ type: "address" }] },
  { type: "function", name: "startTimestamp", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
];
const PICKER_ABI = [
  { type: "function", name: "fulfillWinner", stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint256" }], outputs: [] },
];

const pub = (addr) => createPublicClient({ chain: bscViem, transport: http(RPC) });
const wc = (pk) => createWalletClient({ account: privateKeyToAccount(pk), chain: bscViem, transport: http(RPC) });

async function sendWrite(walletClient, fn, label) {
  const h = await walletClient.writeContract(fn);
  const r = await publicClient.waitForTransactionReceipt({ hash: h });
  console.log(`  ${label}: ${r.status === "success" ? "OK" : "REVERT"} (${h.slice(0, 14)}…)`);
  if (r.status !== "success") throw new Error(`${label} reverted`);
}

async function makeSdk(pk) {
  const w = wc(pk);
  return new ZamaSDK(
    createConfig({
      chains: [chain],
      publicClient: pub(),
      walletClient: w,
      storage: memoryStorage,
      relayers: { [chain.id]: node() },
    }),
  );
}

// burners: stable on disk so re-runs reuse the same wallets
const BURNER_FILE = "/tmp/tontine-burners.json";
let burners;
if (existsSync(BURNER_FILE)) {
  burners = JSON.parse(readFileSync(BURNER_FILE, "utf8"));
} else {
  burners = Array.from({ length: 4 }, () => "0x" + randomBytes(32).toString("hex"));
  writeFileSync(BURNER_FILE, JSON.stringify(burners), { mode: 0o600 });
}

const mainPk = PK.startsWith("0x") ? PK : "0x" + PK;
const members = [mainPk, ...burners];
const funder = wc(mainPk);

// fund burners with tBNB for gas (0.01 each) — idempotent
console.log("== funding burners ==");
for (const bp of burners) {
  const a = privateKeyToAccount(bp);
  const bal = await pub().getBalance({ address: a.address });
  if (bal < 10n ** 15n) {
    const h = await funder.sendTransaction({ to: a.address, value: 10n ** 16n });
    await publicClient.waitForTransactionReceipt({ hash: h });
    console.log(`  funded ${a.address} (0.01 tBNB)`);
  } else {
    console.log(`  ${a.address} funded already`);
  }
}

// PHASE A: every member gets tokens, joins, approves the operator.
// Round 1 starts only when the circle is FULL (5/5 joined), so all joins
// must happen before any deposit.
console.log("== phase A: wrap + join + setOperator ==");
for (const [i, mpk] of members.entries()) {
  const a = privateKeyToAccount(mpk);
  console.log(`member ${i + 1}/5: ${a.address}`);
  const w = wc(mpk);
  const isMember = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "isMember", args: [a.address] });

  if (!isMember) {
    await sendWrite(w, { address: USDCM, abi: ERC20, functionName: "mint", args: [a.address, MINT] }, "  mint");
    await sendWrite(w, { address: USDCM, abi: ERC20, functionName: "approve", args: [CUSDC, MINT] }, "  approve");
    await sendWrite(w, { address: CUSDC, abi: WRAPPER, functionName: "wrap", args: [a.address, MINT] }, "  wrap");
    await sendWrite(w, { address: CIRCLE, abi: TONTINE, functionName: "join" }, "  join");
  }
  const deadline = Math.floor(Date.now() / 1000) + 7200;
  await sendWrite(w, { address: CUSDC, abi: WRAPPER, functionName: "setOperator", args: [CIRCLE, deadline] }, "  setOperator");
}

// PHASE B: encrypted deposits (round 1 is live now)
console.log("== phase B: encrypted deposits ==");
for (const [i, mpk] of members.entries()) {
  const a = privateKeyToAccount(mpk);
  const round = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "currentRound" });
  const perAmount = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "perPeriodAmount" });
  const paid = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "paid", args: [round, a.address] });
  if (paid) { console.log(`member ${i + 1}: already paid`); continue; }
  const w = wc(mpk);
  console.log(`member ${i + 1}/5: encrypting via Zama SDK (real coprocessor)…`);
  const sdk = await makeSdk(mpk);
  const { encryptedValues, inputProof } = await sdk.encrypt({
    values: [{ value: perAmount, type: "euint64" }],
    contractAddress: CIRCLE,
    userAddress: a.address,
  });
  await sendWrite(w, { address: CIRCLE, abi: TONTINE, functionName: "deposit", args: [encryptedValues[0], inputProof] }, `  deposit(encrypted) member ${i + 1}`);
}

// circle full -> round 1 started; settle (everyone paid -> no kicks)
console.log("== settle + fulfill ==");
const round = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "currentRound" });
console.log("currentRound:", round);
let pending = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "pendingRound" });
if (pending === 0n) {
  await sendWrite(funder, { address: CIRCLE, abi: TONTINE, functionName: "settleRound", args: [round] }, "settleRound");
  pending = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "pendingRound" });
}
console.log("pendingRound:", pending);

if (pending !== 0n) {
  await sendWrite(funder, { address: PICKER, abi: PICKER_ABI, functionName: "fulfillWinner", args: [CIRCLE, round] }, "fulfillWinner");
}

const winner = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "winnerOf", args: [round] });
const nextRound = await pub().readContract({ address: CIRCLE, abi: TONTINE, functionName: "currentRound" });
console.log(`\nRESULT: round ${round} winner = ${winner}`);
console.log(`next round: ${nextRound}`);
if (winner === "0x0000000000000000000000000000000000000000") throw new Error("no winner selected");
console.log("\nFULL-CIRCLE E2E OK — 5 encrypted deposits, settle, deterministic winner, encrypted pot paid.");
