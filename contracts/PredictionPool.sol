// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./AIOptimisticOracle.sol";

// Where the betting happens: ask a yes/no question, take bets, pay the winners.
// Only use a plain ERC20 here (no transfer fees or rebasing).
contract PredictionPool is ReentrancyGuard, IMarketSource {
    using SafeERC20 for IERC20;
    uint256 public constant min_duration = 60;
    uint256 public constant d_duration = 365;
    IERC20 public immutable collateral;
    AIOptimisticOracle public immutable oracle;

    struct Market {
        string question;
        uint256 deadline;
        uint256 totalYesPool;
        uint256 totalNoPool;
    }

    uint256 public nextMarketId;
    mapping(uint256 => Market) public markets;
    mapping(uint256 => mapping(address => uint256)) public yesBets;
    mapping(uint256 => mapping(address => uint256)) public noBets;
    mapping(uint256 => mapping(address => bool)) public hasClaimed;

    event MarketCreated(uint256 indexed marketId, string question, uint256 deadline);
    event BetPlaced(uint256 indexed marketId, address indexed user, bool isYes, uint256 amount);
    event WinningsClaimed(uint256 indexed marketId, address indexed user, uint256 payout);

    constructor(IERC20 _collateral, AIOptimisticOracle _oracle) {
        collateral = _collateral;
        oracle = _oracle;
    }

    // Anyone can open a market. Betting stays open for durationSeconds.
    function createMarket(string calldata question, uint256 durationSeconds) external returns (uint256 marketId) {
        require(durationSeconds >= min_duration && durationSeconds <= d_duration days, "Pool: Bad duration");
        marketId = nextMarketId++;
        uint256 deadline = block.timestamp + durationSeconds * 1 second;
        markets[marketId] = Market({
            question: question,
            deadline: deadline,
            totalYesPool: 0,
            totalNoPool: 0
        });
        emit MarketCreated(marketId, question, deadline);
    }

    function marketDeadline(uint256 marketId) external view returns (uint256) {
        return markets[marketId].deadline;
    }

    // Bet on yes or no. You can bet more than once, even on both sides.
    function placeBet(uint256 marketId, bool isYes, uint256 amount) external nonReentrant {
        Market storage m = markets[marketId];
        require(m.deadline != 0, "Pool: Unknown market");
        require(block.timestamp < m.deadline, "Pool: Betting closed");
        require(amount > 0, "Pool: Zero amount");

        if (isYes) {
            m.totalYesPool += amount;
            yesBets[marketId][msg.sender] += amount;
        } else {
            m.totalNoPool += amount;
            noBets[marketId][msg.sender] += amount;
        }
        collateral.safeTransferFrom(msg.sender, address(this), amount);
        emit BetPlaced(marketId, msg.sender, isYes, amount);
    }

    // Collect your money once the result is final. Winners split the whole pot
    // in proportion to what they put in.
    function claimWinnings(uint256 marketId) external nonReentrant {
        require(!hasClaimed[marketId][msg.sender], "Pool: Already claimed");
        (bool finalized, AIOptimisticOracle.Outcome outcome) = oracle.getFinalOutcome(marketId);
        require(finalized, "Pool: Not finalized");

        Market storage m = markets[marketId];
        // How much did this person bet on each side?
        uint256 myYes = yesBets[marketId][msg.sender];
        uint256 myNo = noBets[marketId][msg.sender];
        uint256 totalPool = m.totalYesPool + m.totalNoPool;

        // Find the winning side
        uint256 winningPool = 0;
        uint256 myWinningBet = 0;
        if (outcome == AIOptimisticOracle.Outcome.YES) {
            winningPool = m.totalYesPool;
            myWinningBet = myYes;
        } else if (outcome == AIOptimisticOracle.Outcome.NO) {
            winningPool = m.totalNoPool;
            myWinningBet = myNo;
        }

        uint256 payout = 0;

        // No fair winner to pay, so just give people their stake back.
        // (winningPool is also 0 when the market is INVALID)
        if (winningPool == 0) {
            payout = myYes + myNo;
        } else {
            // Your share of the winning side = your share of the whole pot
            payout = (myWinningBet * totalPool) / winningPool;
        }

        require(payout > 0, "Pool: Nothing to claim");
        hasClaimed[marketId][msg.sender] = true;
        collateral.safeTransfer(msg.sender, payout);
        emit WinningsClaimed(marketId, msg.sender, payout);
    }
}
