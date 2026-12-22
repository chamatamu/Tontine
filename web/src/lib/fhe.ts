/**
 * Zama SDK v3 integration (docs.zama.org/protocol/sdk — the SDK the hackathon
 * track links to). Client-side encryption only: the plaintext deposit amount
 * never leaves the browser. Chain preset `bscTestnet` (from @zama-fhe/sdk)
 * points at the Zama coprocessor on BSC testnet — the same ACL/KMS addresses
 * the contracts are compiled against.
 */
import { bscTestnet } from "@zama-fhe/sdk/chains";
import { ZamaSDK } from "@zama-fhe/sdk";
import { web } from "@zama-fhe/sdk/web";
import { createConfig } from "@zama-fhe/sdk/ethers";

let sdkPromise: Promise<ZamaSDK> | null = null;

/** Init the SDK once per page load. `ethereum` = window.ethereum (EIP-1193). */
export async function initZamaSdk(ethereum?: any): Promise<ZamaSDK> {
  if (sdkPromise) return sdkPromise;
  if (!ethereum) throw new Error("No wallet provider (window.ethereum) found");

  const config = createConfig({
    chains: [bscTestnet],
    ethereum,                       // EIP-1193 (window.ethereum)
    relayers: { [bscTestnet.id]: web() },
  });
  sdkPromise = Promise.resolve(new ZamaSDK(config));
  return sdkPromise;
}

/**
 * Client-side encryption of the deposit amount.
 * Returns (ciphertext, proof) ready for TontineCircle.deposit(bytes32, bytes).
 */
export async function encryptDeposit(
  amount: bigint,
  contractAddress: string,
  userAddress: string,
  ethereum?: any
): Promise<{ encAmount: string; inputProof: unknown }> {
  const sdk = await initZamaSdk(ethereum);
  const { encryptedValues, inputProof } = await sdk.encrypt({
    values: [{ value: amount, type: "euint64" }],
    contractAddress: contractAddress as `0x${string}`,
    userAddress: userAddress as `0x${string}`,
  });
  return {
    encAmount: encryptedValues[0] as string,
    inputProof,
  };
}

export { bscTestnet };
