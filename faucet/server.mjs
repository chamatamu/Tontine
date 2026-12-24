// Tontine faucet — BNB Chain testnet (chain 97)
// GET /api/faucet?address=0x... → { ok, txHash } | { ok: false, error }
// Rate limit: 1 klaim / address / 6 jam, 0.001 tBNB per klaim (cukup ~50 tx deposit).
// CORS: GET-only dari GitHub Pages origin.
import http from 'node:http';
import fs from 'node:fs';
import { ethers } from 'ethers';

const PORT = 8900;
const AMOUNT = '0.001';
const RATE_LIMIT_MS = 6 * 60 * 60 * 1000; // 6 jam per address
const ALLOWED_ORIGIN = 'https://chamatamu.github.io';
const CHAIN_ID = 97;

// ---- credentials ----
const env = fs.readFileSync('/root/.hermes/credentials/tontine/faucet.env', 'utf8');
const FAUCET_PRIVATE_KEY = env.match(/FAUCET_PRIVATE_KEY=(\S+)/)[1];
if (!FAUCET_PRIVATE_KEY) throw new Error('FAUCET_PRIVATE_KEY missing');

const provider = new ethers.JsonRpcProvider('https://bsc-testnet-rpc.publicnode.com');
const wallet = new ethers.Wallet(FAUCET_PRIVATE_KEY, provider);

// ---- state (in-memory; restart = reset, acceptable for testnet) ----
const lastClaim = new Map(); // address(lower) -> timestamp

const log = (...a) => console.log(new Date().toISOString(), ...a);

function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', ALLOWED_ORIGIN);
  res.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
  res.setHeader('Access-Control-Max-Age', '86400');
}

function json(res, code, obj) {
  cors(res);
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(obj));
}

async function handleClaim(req, res, url) {
  const addrParam = url.searchParams.get('address') || '';
  if (!/^0x[0-9a-fA-F]{40}$/.test(addrParam)) {
    return json(res, 400, { ok: false, error: 'address tidak valid' });
  }
  const addr = addrParam.toLowerCase();

  // rate limit per address
  const now = Date.now();
  const prev = lastClaim.get(addr) || 0;
  if (now - prev < RATE_LIMIT_MS) {
    const waitH = ((RATE_LIMIT_MS - (now - prev)) / 3600000).toFixed(1);
    return json(res, 429, { ok: false, error: `sudah klaim, coba lagi dalam ${waitH} jam` });
  }

  try {
    const bal = await provider.getBalance(wallet.address);
    if (bal < ethers.parseEther(AMOUNT)) {
      log('FAUCET KOSONG:', ethers.formatEther(bal), 'tBNB — top-up perlu');
      return json(res, 503, { ok: false, error: 'faucet kosong, coba lagi nanti' });
    }

    const tx = await wallet.sendTransaction({
      to: addr,
      value: ethers.parseEther(AMOUNT),
      gasLimit: 21000,
    });
    log(`klaim ${addr} → tx ${tx.hash}`);
    await tx.wait(); // konfirmasi 1 blok sebelum dianggap sukses

    lastClaim.set(addr, now);
    return json(res, 200, { ok: true, txHash: tx.hash, amount: AMOUNT });
  } catch (err) {
    log('error:', err.message?.slice(0, 120));
    return json(res, 500, { ok: false, error: 'gagal kirim, coba lagi' });
  }
}

async function handleStatus(res) {
  try {
    const bal = await provider.getBalance(wallet.address);
    return json(res, 200, {
      ok: true,
      address: wallet.address,
      balance: ethers.formatEther(bal),
      chainId: CHAIN_ID,
      amount: AMOUNT,
    });
  } catch (err) {
    return json(res, 500, { ok: false, error: err.message?.slice(0, 120) });
  }
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host}`);

  if (req.method === 'OPTIONS') {
    cors(res);
    res.writeHead(204);
    return res.end();
  }

  if (req.method !== 'GET') {
    return json(res, 405, { ok: false, error: 'GET only' });
  }

  if (url.pathname === '/api/faucet/status') return handleStatus(res);
  if (url.pathname === '/api/faucet') return handleClaim(req, res, url);

  json(res, 404, { ok: false, error: 'not found' });
});

server.listen(PORT, '127.0.0.1', () => {
  log(`faucet listening on :${PORT} (wallet ${wallet.address})`);
});
