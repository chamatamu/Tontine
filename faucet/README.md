# Tontine faucet (BNB testnet)

Self-hosted gas faucet. Handing out 0.001 tBNB per claim (1x per address / 6h).

- `server.mjs` — no-dependency Node HTTP server, systemd unit `tontine-faucet` (127.0.0.1:8900)
- `Caddyfile` — TLS reverse proxy `<ip>.nip.io` -> :8900, unit `tontine-caddy`
- wallet credentials: `/root/.hermes/credentials/tontine/faucet.env` (never commit)

Setup on a fresh box:
```bash
mkdir -p faucet/node_modules
ln -s ../web/node_modules/ethers faucet/node_modules/ethers
systemctl enable --now tontine-faucet tontine-caddy
```
