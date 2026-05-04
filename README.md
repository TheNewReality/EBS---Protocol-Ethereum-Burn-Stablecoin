# EBS — Ethereum Burn Stablecoin Protocol

> **Status:** Foundry project initialized from previously Remix-only contracts.
> Build & smoke tests are green. **No mainnet deploy yet** — see "Deployment".

## What

Burn-to-mint stablecoin protocol:

1. User burns an approved ERC-20 (e.g. `LINK`, `UNI`, …).
2. `BurnVerifier` verifies the burn (testnet: whitelist + DEX router check; mainnet: ZK proof + nullifier).
3. `MultiSourceOracle` provides a 2-of-3 consensus price (Chainlink + 2 alt feeds) with circuit-breaker.
4. `EBSStablecoin` mints EBS to the user (collateral-ratio-adjusted) + protocol fee + historical-burn bonus.
5. `EBSETHPool` provides EBS/ETH liquidity for swaps.

## Layout

```
src/
  BurnVerifier.sol          — verifies burns; nullifier-based replay protection (mapping(bytes32 => bool) usedProofs)
  EBSStablecoin.sol         — ERC-20 + burnToMint + rate-limit (1M EBS/h, 100K EBS/tx) + 2-step ownership + pause
  EBSETHPool.sol            — EBS/ETH AMM with cached-reserve mitigation
  MultiSourceOracle.sol     — 2-of-3 price consensus + 24h timelock + circuit breaker
  HyliMasterRegistry.sol    — Hyli protocol identity registry
  EBSStealthRegistry.sol    — stealth address registration
  TimelockController.sol    — generic governance timelock (24h delay)
  interfaces/IHyliBurnVerifier.sol
  mocks/HyliMockVerifier.sol
  verifiers/UltraPlonkVerifier.sol — placeholder stub for Noir-generated UltraPlonk verifier
  legacy/BurnVerifierLegacy.sol    — DEPRECATED, kept for reference only

script/
  DeployCore.s.sol          — deploys BurnVerifier + EBSStablecoin + EBSETHPool
  DeployFull.s.sol          — full system including registries and oracle
  ConfigureProtocol.s.sol   — post-deploy: approve tokens, set prices, set oracle
  TransferOwnership.s.sol   — 2-step ownership handoff helper
  ExportDeployments.s.sol   — writes deployments.json

test/
  BurnVerifier.t.sol        — smoke (constructor, routers, dead address)
  EBSStablecoin.t.sol       — smoke (metadata, owner, defaults, transfer revert)
```

## Quick start

```bash
git clone --recurse-submodules https://github.com/TheNewReality/EBS---Protocol-Ethereum-Burn-Stablecoin
cd EBS---Protocol-Ethereum-Burn-Stablecoin
forge build
forge test
```

## Deployment

The repo ships with **no committed RPC URLs or keys**. Copy `.env.example` to `.env` and fill in:

- `MAINNET_RPC_URL` / `SEPOLIA_RPC_URL` / `BASE_RPC_URL` / etc. — Alchemy / Infura
- `ETHERSCAN_API_KEY` (and per-chain `*SCAN_API_KEY` for verification)
- `PRIVATE_KEY` — **deployer hot-key for testnets only**. For mainnet use `--ledger` or a Safe transaction.
- `FEE_RECIPIENT` — protocol fee receiver. **Recommended: a Gnosis Safe**, not an EOA.
- `STRICT_MODE` — `true` for mainnet (enforces ZK proof), `false` for testnet (whitelist mode).

### Sepolia (testnet)

```bash
source .env
forge script script/DeployCore.s.sol:DeployCore \
  --rpc-url sepolia \
  --broadcast \
  --verify \
  --private-key $PRIVATE_KEY
```

### Mainnet (when ready)

**Do not run blindly.** Audit pass first; see "Audit checklist" below.

```bash
forge script script/DeployFull.s.sol:DeployFull \
  --rpc-url mainnet \
  --broadcast \
  --verify \
  --ledger        # or via a Safe
```

## Audit checklist

The audit reports shipped in `EBSsession-ses_21a2.md`, `AUDIT_REPORT_FINAL.md`,
`ALL_VULNERABILITIES_FIXED.md`, and `FINAL_VERIFICATION_REPORT.md` document the
following critical fixes that **are present in the current `src/`**:

| ID    | Finding                                                 | Status in `src/`                                    |
|-------|---------------------------------------------------------|------------------------------------------------------|
| C-01  | Real ZK verification (no `return true` placeholder)     | ✅ `EBSStablecoin._verifyBurn` calls `BurnVerifier`. `verifiers/UltraPlonkVerifier.sol` is the stub for Noir-generated verifier — needs `nargo codegen-verifier` for mainnet |
| C-02  | Rate limiting (per-tx + per-hour mint cap)              | ✅ `EBSStablecoin`: `MAX_MINT_PER_TX=100K`, `MAX_MINT_PER_HOUR=1M`, `hourlyMintVolume[hour]` |
| C-03  | Multi-source oracle (2-of-3 consensus, no single feed)  | ✅ `MultiSourceOracle.getValidatedPrice` referenced via `EBSStablecoin._getPrice` |
| C-04  | CEI pattern in `burnToMint`                             | ✅ State updates → `safeTransferFrom` → `_mint` → `_verifyBurn` last |
| C-05  | Nullifier-based replay protection                       | ✅ `BurnVerifier.usedProofs[bytes32]` |
| H-01  | 2-step ownership transfer                               | ✅ `pendingOwner` + `acceptOwnership` in both contracts |
| H-02  | 24h timelock for price updates                          | ✅ `pendingPriceUpdates` + `PRICE_UPDATE_DELAY` |
| H-03  | Circuit breaker on >10% price deviation                 | ✅ `MAX_PRICE_DEVIATION = 1000 bps` |
| H-04  | Pause guard on critical paths                           | ✅ `whenNotPaused` modifier |
| M-01  | Historical burn data manipulation                       | ✅ `MAX_HISTORICAL_INCREASE = 1000 ETH/update` + 48h timelock + monotonic-only |

### Open / out-of-scope

- The `verifiers/UltraPlonkVerifier.sol` is a stub. For mainnet, generate the
  real verifier from the Noir circuit (`nargo codegen-verifier`) and replace
  the file. The `BurnVerifier.strictMode` flag enforces real ZK only when set.
- `_disabled_contracts/HyliNoirVerifier.sol` (separate archive) is an alternative
  verifier path — kept disabled until the Hyli integration is finalized.
- `scripts/` (Bash deploy tooling, separate archive) and `infra/` (Pinata,
  privacy bridges, x402, prometheus) are out of scope for this Foundry repo and
  live alongside the frontend.

## Frontend integration

Frontend lives in [`TheNewReality/burn-eth-stable`](https://github.com/TheNewReality/burn-eth-stable).
After deployment:

1. Copy the deployed `EBSStablecoin` address to that repo's `VITE_EBS_CONTRACT_ADDRESS` env var.
2. Confirm `EBS_CONTRACT_DEPLOYED` evaluates to `true` in `src/config/contract.ts` of the frontend.
3. Frontend will then dispatch real on-chain calls via `useEBSContract`.

## License

MIT — see SPDX headers in each file.
