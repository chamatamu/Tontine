import { ethers } from 'ethers';

export const BSC_TESTNET = {
  chainId: 97,
  name: 'BNB Smart Chain Testnet',
  rpc: 'https://bsc-testnet-rpc.publicnode.com',
  explorer: 'https://testnet.bscscan.com',
};

// LIVE BSC testnet deployment (2026-12-22) — Sourcify full-match verified.
const env = (k: string) => (import.meta as any).env?.[k] as string | undefined;

export const CONFIG = {
  // Demo circle (SequentialPicker) — fully playable without LINK
  tontineAddress: (env('VITE_TONTINE_ADDRESS') || '0x020b7a99e6fa4dd7e98fffd55aaa811377431c37'),
  pickerAddress: (env('VITE_SEQUENTIAL_PICKER') || '0x0fbb32b1c435990365d1a9d756246f0c588c6e4e'),
  // VRF circle (settle needs a funded Chainlink subscription — subId 3586)
  vrfTontineAddress: (env('VITE_VRF_TONTINE_ADDRESS') || '0xdb4b2c8fcbe4daa36160cd8611608ae892564eab'),
  vrfAdapter: (env('VITE_VRF_ADAPTER') || '0xda8f14456743ced1afe0b286e267b5e6453b83c8'),
  // Zama official confidential USDC mock + its underlying public token
  tokenAddress: (env('VITE_TOKEN_ADDRESS') || '0xbD875FBC6048461f703691793049Da082CeF9e78'),
  underlyingAddress: (env('VITE_UNDERLYING_TOKEN_ADDRESS') || '0xF468c93b4F9c5Fc72698d0674B7C5c61ceD124DC'),
};

export const isLive = () =>
  CONFIG.tontineAddress.startsWith('0x') && CONFIG.tontineAddress.length === 42;

export const TONTINE_ABI = [
  'function join() external',
  'function deposit(bytes32 encAmount, bytes calldata inputProof) external',
  'function settleRound(uint256 round) external',
  'function currentRound() view returns (uint256)',
  'function memberCount() view returns (uint256)',
  'function perPeriodAmount() view returns (uint64)',
  'function periodLength() view returns (uint256)',
  'function paid(uint256, address) view returns (bool)',
  'function winnerOf(uint256) view returns (address)',
  'function pendingRound() view returns (uint256)',
  'function hasWon(address) view returns (bool)',
  'function kicked(address) view returns (bool)',
  'function isMember(address) view returns (bool)',
  'function members(uint256) view returns (address)',
];

export const ERC20_ABI = [
  'function mint(address to, uint256 amount) external',
  'function approve(address spender, uint256 amount) external returns (bool)',
  'function balanceOf(address) view returns (uint256)',
  'function symbol() view returns (string)',
  'function decimals() view returns (uint8)',
];

// Zama confidential wrapper (cUSDCMock, ERC-7984)
export const WRAPPER_ABI = [
  'function wrap(address to, uint256 amount) external',
  'function setOperator(address operator, uint48 deadline) external',
  'function confidentialBalanceOf(address) view returns (bytes32)',
  'function underlying() view returns (address)',
];

// Demo winner picker (two-phase: settleRound -> fulfillWinner)
export const PICKER_ABI = ['function fulfillWinner(address circle, uint256 round) external'];

export function getProvider(): ethers.BrowserProvider {
  const eth = (window as any).ethereum;
  if (!eth) throw new Error('No wallet provider found');
  return new ethers.BrowserProvider(eth);
}
