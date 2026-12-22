import { ethers } from 'ethers';

export const BSC_TESTNET = {
  chainId: 97,
  name: 'BNB Smart Chain Testnet',
  rpc: 'https://data-seed-prebsc-1-s1.binance.org:8545',
  explorer: 'https://testnet.bscscan.com',
};

export const CONFIG = {
  tontineAddress: import.meta.env.VITE_TONTINE_ADDRESS as string,
  tokenAddress: import.meta.env.VITE_TOKEN_ADDRESS as string,
  vrfAdapter: import.meta.env.VITE_VRF_ADAPTER as string,
};

export const isLive = () => !!CONFIG.tontineAddress;

export const TONTINE_ABI = [
  'function join() external',
  'function deposit(bytes32 encAmount, bytes calldata proof) external',
  'function settleRound(uint64 round) external',
  'function memberCount() view returns (uint8)',
  'function amount() view returns (uint64)',
  'function period() view returns (uint256)',
  'function round() view returns (uint64)',
  'function isMember(address) view returns (bool)',
  'function hasWon(address) view returns (bool)',
  'function kicked(address) view returns (bool)',
  'function deposited(uint64, address) view returns (bool)',
  'function winnerOf(uint64) view returns (address)',
  'function winnerPending(uint64) view returns (bool)',
  'function encPotOf(uint64) view returns (bytes32)',
];

export function getProvider(): ethers.BrowserProvider {
  const eth = (window as any).ethereum;
  if (!eth) throw new Error('No wallet provider found');
  return new ethers.BrowserProvider(eth);
}
