# VeriMarket Protocol (draft, unaudited)

VeriMarket is a decentralized binary prediction market protocol that uses an AI-proposed, human-arbitrated optimistic oracle to resolve outcomes. Users bet on "Yes/No" (binary) events using tokens, an off-chain AI agent submits the outcome after betting closes, and human participants can challenge the AI's answer by posting a financial bond if they believe it is wrong. Users take usage of contracts, which happens within MockUSDC and its tokens which will be used as tokens. Users interact with the protocol through three core smart contracts, with MockUSDC serving as the test stablecoin for placing bets and posting dispute bonds. AIOptimisticOracle helps us to manage the resolution lifecycle by accepting AI proposals. After a market's betting deadline passes, the authorized AI signer submits the proposed outcome along with a self-reported confidence score. Routing low-confidence results, so any proposal with a confidence score below 85 skips the standard challenge period and goes straight to human arbitration. When an AI proposal has high confidence, human participants can challenge it during the dispute window by locking a fixed disputeBond in MockUSDC, this way we are sure that we are managing bonded disputes. Enforcing final rulings and timeouts: If a proposal is disputed or flagged for low confidence, a designated arbitrator steps in to rule on the final outcome. If the arbitrator overturns the AI, the challenger gets their bond back or otherwise, the arbitrator keeps it. If no proposal arrives within 7 days or no ruling occurs within 3 days, the market defaults to an invalid state so bettors can reclaim their stakes, so that they don't lose any of them. PredictionPool acts as the user-facing hub where all market creation, betting, and payouts take place. First of all, it is important to be able to create open markets: Anyone can launch a new binary prediction market by defining a question and setting a betting deadline. Also, we need to be accepting user stakes so before the deadline closes, bettors approve the pool to spend their MockUSDC and stake tokens on either the Yes or No side. Importantly, to maintain connection to Oracle, once betting ends, the pool relies on the linked AIOptimisticOracle to supply the final, verified outcome for each market. When a market settles cleanly, winners claim a pro-rata share of the total pool based on their stake. If a market is marked invalid or the winning side has zero bets, users can withdraw a full refund of their original tokens, this way correct distributing and refunding is assured.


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
