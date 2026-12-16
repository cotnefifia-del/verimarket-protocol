# VeriMarket Protocol (draft, unaudited)

## Live Demo & Frontend

* **Live dApp (Sepolia Testnet):** [[https://vercel.app](https://vercel.app)](https://verimarket-protocol.vercel.app
)
* **Frontend Stack:** React 19, TypeScript, Vite, Wagmi v2, Viem, Tailwind CSS v4

### Run Frontend Locally
```bash
cd frontend
npm install
npm run dev
```
*(Connect MetaMask to **Ethereum Sepolia** to inspect live markets and wallet telemetry.)*

VeriMarket is a decentralized binary (Yes/No) prediction market protocol using an AI-proposed, human-arbitrated optimistic oracle and MockUSDC test tokens across three core smart contracts.

Anyone can launch a market in PredictionPool with a question and betting deadline, where users approve MockUSDC and stake on Yes or No before betting closes. Afterward, an authorized AI signer submits an outcome and confidence score to AIOptimisticOracle.

Proposals with confidence below 85 go straight to human arbitration, while high-confidence proposals enter a challenge window where users can post a fixed MockUSDC disputeBond. A designated arbitrator makes the final ruling, returning the bond to challengers who overturn the AI or keeping it otherwise.

If no proposal arrives within 7 days or no ruling occurs within 3 days, the market defaults to an invalid state. Settled markets pay winners pro-rata from the total pool, while invalid markets or zero-bet winning sides trigger full stake refunds.

## Contracts

- `MockUSDC`: token, 6 decimals, open faucet.
- `AIOptimisticOracle`: AI proposes after betting closes; bonded disputes; arbitrator rules.
- `PredictionPool`: markets, bets, pro-rata payouts, refunds.

## Deploy (in this order)

1. `MockUSDC()`
2. `AIOptimisticOracle(aiSigner, arbitrator, mockUSDC, disputeBond)` e.g. bond `10000000` = 10 mUSDC
3. `PredictionPool(mockUSDC, oracle)`
4. On the oracle: `setMarketSource(pool)` (required, one time)

Bettors approve the pool; challengers approve the oracle.

## Rules

- Proposals: from the betting deadline until 7 days after it.
- Confidence below 85 goes straight to arbitration (the score is self-reported by the signer).
- Bond returns if the arbitrator overturns the proposal, otherwise goes to the arbitrator.
- No ruling within 3 days, or no proposal within 7: market is INVALID and stakes are refunded.
- Empty winning side: stakes are refunded.

## Known limitations

- Owner and arbitrator are trusted. The arbitrator earns forfeited bonds, a conflict of interest.
- Fixed bond does not scale with market size; the 120s dispute window is for demos only.
- Rounding can leave tiny amounts in the pool.
- Anyone can create markets; questions are not validated.
- The off-chain AI agent is not built yet. Not audited.
