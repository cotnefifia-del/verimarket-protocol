# VeriMarket Protocol (draft, unaudited)

Binary prediction market with an AI-proposed, human-arbitrated oracle.

## Contracts
- `MockUSDC`: test token, 6 decimals, open faucet.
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
