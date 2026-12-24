import { useState, useEffect, useCallback } from 'react';
import { ethers } from 'ethers';
import {
  CONFIG, isLive, TONTINE_ABI, ERC20_ABI, WRAPPER_ABI, PICKER_ABI, BSC_TESTNET,
} from './lib/chain';
import { encryptDeposit } from './lib/fhe';

const DEMO_MINT = 1000n * 10n ** 6n; // 1000 cUSDC demo tokens

export default function App() {
  const [addr, setAddr] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState('');
  const [state, setState] = useState<{
    round: bigint; members: bigint; amount: bigint;
    deposited: boolean; winner: string; pending: boolean;
  } | null>(null);

  const provider = useCallback(
    () => new ethers.BrowserProvider((window as any).ethereum), []
  );

  // Wallet extensions inject `window.ethereum` asynchronously — a page opened
  // before injection sees null. Ask for EIP-6963 providers, then poll briefly.
  const waitWallet = (): Promise<any> => {
    const eth = (window as any).ethereum;
    if (eth) return Promise.resolve(eth);
    return new Promise((resolve, reject) => {
      let done = false;
      const finish = (p: any) => {
        if (done) return;
        done = true;
        window.removeEventListener('eip6963:announceProvider', onAnnounce);
        resolve(p);
      };
      const onAnnounce = (e: any) => finish(e.detail?.provider || e.provider);
      window.addEventListener('eip6963:announceProvider', onAnnounce);
      window.dispatchEvent(new Event('eip6963:requestProvider'));
      setTimeout(() => {
        const late = (window as any).ethereum;
        if (late) finish(late);
        else {
          done = true;
          window.removeEventListener('eip6963:announceProvider', onAnnounce);
          reject(new Error('No wallet extension found. Install MetaMask (https://metamask.io) and reload this page.'));
        }
      }, 1500);
    });
  };

  // All contract calls are on BSC testnet — prompt a switch if the wallet sits elsewhere.
  const ensureChain = async (p: ethers.BrowserProvider) => {
    const net = await p.getNetwork();
    if (net.chainId === 97n) return;
    try {
      await p.send('wallet_switchEthereumChain', [{ chainId: '0x61' }]);
    } catch (e: any) {
      if (e?.code === 4902 || e?.data?.originalError?.code === 4902) {
        await p.send('wallet_addEthereumChain', [{
          chainId: '0x61',
          chainName: 'BNB Smart Chain Testnet',
          nativeCurrency: { name: 'tBNB', symbol: 'tBNB', decimals: 18 },
          rpcUrls: ['https://bsc-testnet-rpc.publicnode.com'],
          blockExplorerUrls: ['https://testnet.bscscan.com'],
        }]);
      } else throw e;
    }
  };

  const connect = async () => {
    try {
      const eth = await waitWallet();
      const p = new ethers.BrowserProvider(eth);
      await ensureChain(p);
      const accounts = await p.send('eth_requestAccounts', []);
      setAddr(accounts[0]);
      await loadState(p);
    } catch (e: any) { setError(e?.message || String(e)); }
  };

  const loadState = async (p?: ethers.BrowserProvider) => {
    if (!isLive()) return;
    try {
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, p || provider());
      const round = await c.currentRound();
      const [members, perAmount, pending] = await Promise.all([
        c.memberCount(), c.perPeriodAmount(), c.pendingRound(),
      ]);
      const winner = await c.winnerOf(round);
      const paid = addr ? await c.paid(round, addr) : false;
      setState({ round, members, amount: perAmount, deposited: paid, winner, pending: pending !== 0n });
    } catch (e: any) { setError(e.message); }
  };

  // 1. Get demo confidential tokens: mint USDCMock -> approve -> wrap into cUSDCMock
  const wrap = async () => {
    setBusy('wrap');
    try {
      const signer = await provider().getSigner();
      const me = await signer.getAddress();
      const usdc = new ethers.Contract(CONFIG.underlyingAddress, ERC20_ABI, signer);
      await (await usdc.mint(me, DEMO_MINT)).wait();
      await (await usdc.approve(CONFIG.tokenAddress, DEMO_MINT)).wait();
      const w = new ethers.Contract(CONFIG.tokenAddress, WRAPPER_ABI, signer);
      await (await w.wrap(me, DEMO_MINT)).wait();
      await loadState();
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  const join = async () => {
    setBusy('join');
    try {
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, await provider().getSigner());
      await (await c.join()).wait();
      await loadState();
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  // Testnet gas dari faucet kami (0.001 tBNB, 1 klaim / address / 6 jam).
  const claimGas = async () => {
    setBusy('gas');
    try {
      const r = await fetch(`https://77.216.167.149.nip.io/api/faucet?address=${addr}`);
      const j = await r.json();
      if (!j.ok) throw new Error(j.error || 'faucet gagal');
      setError(''); // sukses: tampilkan info via err line hijau di bawah
      alert(`0.001 tBNB terkirim! tx: ${j.txHash}`);
      await loadState();
    } catch (e: any) { setError(`Faucet: ${e.message}`); }
    setBusy('');
  };

  const deposit = async () => {
    setBusy('deposit');
    try {
      const signer = await provider().getSigner();
      const me = await signer.getAddress();
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, signer);

      // Operator: allow the circle to pull this round's contribution.
      const w = new ethers.Contract(CONFIG.tokenAddress, WRAPPER_ABI, signer);
      const deadline = Math.floor(Date.now() / 1000) + 3600;
      await (await w.setOperator(CONFIG.tontineAddress, deadline)).wait();

      const amount = await c.perPeriodAmount();
      // Client-side encryption (Zama SDK): the chain never sees the plaintext.
      const { encAmount, inputProof } = await encryptDeposit(
        amount, CONFIG.tontineAddress, me, (window as any).ethereum,
      );
      await (await c.deposit(encAmount, inputProof)).wait();
      await loadState();
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  // Two-phase settle: settleRound() requests, fulfillWinner() completes.
  const settle = async () => {
    setBusy('settle');
    try {
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, await provider().getSigner());
      await (await c.settleRound(state?.round ?? 1)).wait();
      await loadState();
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  const fulfill = async () => {
    setBusy('fulfill');
    try {
      const pk = new ethers.Contract(CONFIG.pickerAddress, PICKER_ABI, await provider().getSigner());
      await (await pk.fulfillWinner(CONFIG.tontineAddress, state?.round ?? 1)).wait();
      await loadState();
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  useEffect(() => {
    // Silent auto-connect only when a wallet is already injected; the explicit
    // Connect button surfaces the "no wallet" guidance otherwise.
    if ((window as any).ethereum) connect();
  }, []);

  const bscscan = (a: string) =>
    `${BSC_TESTNET.explorer}/address/${a}`;

  return (
    <div className="shell">
      <header>
        <h1>🪙 Tontine</h1>
        <span>{isLive() ? 'BSC testnet · live' : 'demo mode'}</span>
      </header>

      {!addr && (
        <section className="card">
          <p>
            Trustless rotating savings circle on BNB Chain — deposits are
            encrypted end-to-end (Zama FHE), the pot is contract-held with no
            admin key, and round winners are picked by a pluggable picker
            (deterministic on this demo circle, Chainlink VRF in production).
          </p>
          <button onClick={connect}>Connect wallet</button>
        </section>
      )}

      {addr && (
        <section className="card">
          <p className="addr">
            <a href={bscscan(addr)} target="_blank" rel="noreferrer">
              {addr.slice(0, 10)}…{addr.slice(-8)}
            </a>
          </p>
          {isLive() && state ? (
            <ul>
              <li>Members: <b>{state.members.toString()}</b></li>
              <li>Per-round deposit: <b>{state.amount.toString()} cUSDC (encrypted)</b></li>
              <li>Round: <b>{state.round.toString()}</b></li>
              <li>Deposited this round: <b>{state.deposited ? 'yes ✓' : 'no'}</b></li>
              <li>Winner: <b>{state.winner === ethers.ZeroAddress ? '—' : state.winner}</b></li>
              {state.pending && <li>Winner pending — settle requested, <i>fulfill</i> to complete</li>}
            </ul>
          ) : (
            <p className="hint">Loading circle state…</p>
          )}
          <div className="actions">
            <button disabled={busy !== ''} onClick={wrap}>
              {busy === 'wrap' ? 'wrapping…' : '1. Get demo cUSDC'}
            </button>
            <button disabled={busy !== ''} onClick={claimGas} title="Butuh gas? Klaim 0.001 tBNB gratis (1x per 6 jam)">
              {busy === 'gas' ? 'claiming gas…' : '⛽ Get test gas (tBNB)'}
            </button>
            <button disabled={busy !== '' || !isLive()} onClick={join}>
              {busy === 'join' ? 'joining…' : '2. Join'}
            </button>
            <button disabled={busy !== '' || !isLive() || (state?.round ?? 0n) === 0n} onClick={deposit}>
              {busy === 'deposit' ? 'encrypting + depositing…' : (state?.round ?? 0n) === 0n ? '3. Deposit — starts when circle is full' : '3. Deposit (encrypted)'}
            </button>
            <button disabled={busy !== '' || !isLive()} onClick={settle}>
              {busy === 'settle' ? 'settling…' : '4. Settle round'}
            </button>
            <button disabled={busy !== '' || !isLive() || !state?.pending} onClick={fulfill}>
              {busy === 'fulfill' ? 'fulfilling…' : '5. Fulfill winner'}
            </button>
          </div>
        </section>
      )}

      {error && <p className="err">{error}</p>}

      <footer>
        Client-side encryption via <b>Zama SDK</b> (<code>@zama-fhe/sdk</code>) →
        <code>TontineCircle</code> on BSC testnet. The chain never sees deposit
        amounts; only the round winner can decrypt their pot.
      </footer>
    </div>
  );
}
