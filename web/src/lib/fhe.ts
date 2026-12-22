import type { FhevmInstance } from "fhevmjs";
import { createInstance } from "fhevmjs";

// Zama coprocessor deployment for the target network.
// These land in .env when contracts are deployed; until then the UI runs in
// demo mode (onchain calls are wired, encryption stays client-side).
const CFG = {
  chainId: Number(import.meta.env.VITE_CHAIN_ID ?? 97),
  gatewayUrl: import.meta.env.VITE_GATEWAY_URL ?? "",
  kmsContractAddress: import.meta.env.VITE_KMS_ADDRESS ?? "",
  aclContractAddress: import.meta.env.VITE_ACL_ADDRESS ?? "",
};

export const fheConfigured = () => !!(CFG.kmsContractAddress && CFG.aclContractAddress);

let fhevmInstance: FhevmInstance | null = null;
let initPromise: Promise<FhevmInstance> | null = null;

/** Minimal EIP-1193 adapter over an ethers BrowserProvider. */
function asEip1193(provider: any) {
  return {
    request: async (req: { method: string; params?: any[] }) =>
      provider.send(req.method, req.params ?? []),
  };
}

export async function initFhevm(provider?: any): Promise<FhevmInstance> {
  if (fhevmInstance) return fhevmInstance;
  if (initPromise) return initPromise;
  if (!fheConfigured()) {
    throw new Error(
      "FHE not configured — set VITE_KMS_ADDRESS / VITE_ACL_ADDRESS after contract deployment."
    );
  }
  const args: Record<string, unknown> = {
    chainId: CFG.chainId,
    kmsContractAddress: CFG.kmsContractAddress,
    aclContractAddress: CFG.aclContractAddress,
    gatewayUrl: CFG.gatewayUrl || undefined,
  };
  if (provider) args.network = asEip1193(provider);
  initPromise = createInstance(args as any).then((inst) => {
    fhevmInstance = inst;
    return inst;
  });
  return initPromise;
}

/**
 * Client-side encryption: the plaintext amount never leaves the browser.
 * Returns ciphertext handle + Zama input proof for the contract call.
 */
export async function encryptDeposit(
  amount: bigint,
  contractAddress: string,
  userAddress: string,
  provider?: any
): Promise<{ encAmount: string; inputProof: string }> {
  const instance = await initFhevm(provider);
  const enc = instance.createEncryptedInput(contractAddress, userAddress);
  enc.add64(amount);
  const result = await enc.encrypt();
  const toHex = (b: Uint8Array) =>
    Array.from(b).map((x) => x.toString(16).padStart(2, "0")).join("");
  return {
    encAmount: "0x" + toHex(result.handles[0]),
    inputProof: "0x" + toHex(result.inputProof),
  };
}
