import { useState, useEffect } from 'react';
import { ethers } from 'ethers';
import { CONFIG, isLive, TONTINE_ABI, BSC_TESTNET } from './lib/chain';
import { encryptDeposit } from './lib/fhe';

type State = {
    members: number; amount: bigint; round: number;
    deposited: boolean; winner: string; pending: boolean;
  } | null;

export default function App() {
  const [addr, setAddr] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState('');
  const [state, setState] = useState<State>(null);

  const connect = async () => {
    try {
      const provider = new ethers.BrowserProvider((window as any).ethereum);
      const accounts = await provider.send('eth_requestAccounts', []);
      setAddr(accounts[0]);
      await loadState(provider);
    } catch (e: any) { setError(e.message); }
  };

  const loadState = async (provider?: ethers.BrowserProvider) => {
    if (!isLive()) return;
    const p = provider || new ethers.BrowserProvider((window as any).ethereum);
    const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, p);
    try {
      const round = await c.round();
      const [members, amount, winner, pending] = await Promise.all([
        c.memberCount(), c.amount(),
        c.winnerOf(round), c.winnerPending(round),
      ]);
      const deposited = addr ? await c.deposited(round, addr) : false;
      setState({ members, amount, round, deposited, winner, pending });
    } catch (e: any) { setError(e.message); }
  };

  const join = async () => {
    setBusy('join');
    try {
      const p = new ethers.BrowserProvider((window as any).ethereum);
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, (await p.getSigner()));
      await (await c.join()).wait();
      await loadState(p);
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  const deposit = async () => {
    setBusy('deposit');
    try {
      const p = new ethers.BrowserProvider((window as any).ethereum);
      const signer = await p.getSigner();
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, signer);
      const amount = await c.amount();
      // client-side encryption: chain never sees the plaintext amount
      const { encAmount, inputProof } = await encryptDeposit(
        amount, CONFIG.tontineAddress, await signer.getAddress(),
        (window as any).ethereum,
      );
      await (await c.deposit(encAmount, inputProof)).wait();
      await loadState(p);
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  const settle = async () => {
    setBusy('settle');
    try {
      const p = new ethers.BrowserProvider((window as any).ethereum);
      const c = new ethers.Contract(CONFIG.tontineAddress, TONTINE_ABI, (await p.getSigner()));
      await (await c.settleRound(state?.round ?? 1)).wait();
      await loadState(p);
    } catch (e: any) { setError(e.message); }
    setBusy('');
  };

  useEffect(() => {
    if ((window as any).ethereum) connect();
  }, []);

  return (
    <div className="shell">
      <header>
        <h1>🪙 Tontine</h1>
        <span>{isLive() ? `BSC ${BSC_TESTNET.explorer.replace('https://', '')}` : 'demo mode'}</span>
      </header>

      {!addr && (
        <section className="card">
          <p>Trustless rotating savings circle — encrypted deposits (Zama FHE), contract-held pot, Chainlink VRF winner.</p>
          <button onClick={connect}>Connect wallet</button>
        </section>
      )}

      {addr && (
        <section className="card">
          <p className="addr">{addr.slice(0, 8)}…{addr.slice(-6)}</p>
          {!isLive() && <p className="hint">Contracts are not deployed to BSC testnet yet — UI is in demo mode.</p>}
          {isLive() && state && (
            <ul>
              <li>Members: <b>{state.members.toString()}</b></li>
              <li>Per-round deposit: <b>{state.amount.toString()}</b> (encrypted)</li>
              <li>Round: <b>{state.round.toString()}</b></li>
              <li>Deposited this round: <b>{state.deposited ? 'yes ✓' : 'no'}</b></li>
              <li>Winner: <b>{state.winner === ethers.ZeroAddress ? '—' : state.winner}</b></li>
              <li>Winner pending (VRF): <b>{state.pending ? 'yes…' : 'no'}</b></li>
            </ul>
          )}
          <div className="actions">
            <button disabled={busy !== ''} onClick={join}>{busy === 'join' ? 'joining…' : 'Join'}</button>
            <button disabled={busy !== '' || !isLive()} onClick={deposit}>
              {busy === 'deposit' ? 'encrypting + depositing…' : 'Deposit (encrypted)'}
            </button>
            <button disabled={busy !== '' || !isLive()} onClick={settle}>
              {busy === 'settle' ? 'settling…' : 'Settle round'}
            </button>
          </div>
        </section>
      )}

      {error && <p className="err">{error}</p>}

      <footer>
        Client-side encryption via Zama Relayer SDK → <code>TontineCircle</code> on BSC.
        Chain never sees deposit amounts; only the round winner can decrypt the pot.
      </footer>
    </div>
  );
}
