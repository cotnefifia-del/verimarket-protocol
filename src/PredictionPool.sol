// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {AIOptimisticOracle, IMarketSource} from "./AIOptimisticOracle.sol";

/// @title PredictionPool
/// @notice VeriMarket binary prediction pool with live implied odds, protocol fees, and oracle settlement.
contract PredictionPool is ReentrancyGuard, Ownable, IMarketSource {
    using SafeERC20 for IERC20;

    uint256 public constant MIN_DURATION = 60;          // 1 minute
    uint256 public constant MAX_DURATION = 365 days;    // 1 year
    uint256 public constant MAX_FEE_BPS = 500;          // 5% max protocol fee

    IERC20 public immutable collateral;
    AIOptimisticOracle public immutable oracle;

    uint256 public protocolFeeBps = 200; // 2% fee on winning profits, applied to new markets
    uint256 public accumulatedFees;

    struct Market {
        string question;
        uint256 deadline;
        uint256 totalYesPool;
        uint256 totalNoPool;
        bool exists;
    }

    struct UserPosition {
        uint256 yesBet;
        uint256 noBet;
        bool hasClaimed;
    }

    uint256 public nextMarketId;
    mapping(uint256 => Market) public markets;
    mapping(uint256 => mapping(address => UserPosition)) public positions;
    mapping(uint256 => uint256) public marketFeeBps; // Fee rate locked in at market creation

    event MarketCreated(uint256 indexed marketId, address indexed creator, string question, uint256 deadline);
    event BetPlaced(uint256 indexed marketId, address indexed user, bool isYes, uint256 amount, uint256 newYesProbBps);
    event WinningsClaimed(uint256 indexed marketId, address indexed user, uint256 payout, uint256 feePaid);
    event ProtocolFeeUpdated(uint256 newFeeBps);
    event FeesWithdrawn(address indexed to, uint256 amount);

    error InvalidAddress();
    error OracleNotLinked();
    error BadDuration(uint256 duration);
    error UnknownMarket(uint256 marketId);
    error BettingClosed(uint256 currentTime, uint256 deadline);
    error ZeroAmount();
    error AlreadyClaimed();
    error MarketNotFinalized();
    error NothingToClaim();
    error FeeTooHigh(uint256 feeBps);

    constructor(IERC20 _collateral, AIOptimisticOracle _oracle) Ownable(msg.sender) {
        if (address(_collateral) == address(0) || address(_oracle) == address(0)) {
            revert InvalidAddress();
        }
        collateral = _collateral;
        oracle = _oracle;
    }

    /// @notice Anyone can open a binary Yes/No market for durationSeconds.
    function createMarket(string calldata question, uint256 durationSeconds)
        external
        returns (uint256 marketId)
    {
        // The oracle must resolve this pool's market IDs, not another pool's.
        if (address(oracle.marketSource()) != address(this)) revert OracleNotLinked();
        if (durationSeconds < MIN_DURATION || durationSeconds > MAX_DURATION) {
            revert BadDuration(durationSeconds);
        }

        marketId = nextMarketId++;
        uint256 deadline = block.timestamp + durationSeconds;

        markets[marketId] = Market({
            question: question,
            deadline: deadline,
            totalYesPool: 0,
            totalNoPool: 0,
            exists: true
        });
        marketFeeBps[marketId] = protocolFeeBps;

        emit MarketCreated(marketId, msg.sender, question, deadline);
    }

    /// @notice Required by IMarketSource so AIOptimisticOracle can check when betting ends.
    function marketDeadline(uint256 marketId) external view override returns (uint256) {
        return markets[marketId].deadline;
    }

    /// @notice Bet MockUSDC on YES (true) or NO (false). Users can bet multiple times or hedge both sides.
    function placeBet(uint256 marketId, bool isYes, uint256 amount) external nonReentrant {
        Market storage m = markets[marketId];
        if (!m.exists) revert UnknownMarket(marketId);
        if (block.timestamp >= m.deadline) revert BettingClosed(block.timestamp, m.deadline);
        if (amount == 0) revert ZeroAmount();

        UserPosition storage pos = positions[marketId][msg.sender];

        if (isYes) {
            m.totalYesPool += amount;
            pos.yesBet += amount;
        } else {
            m.totalNoPool += amount;
            pos.noBet += amount;
        }

        collateral.safeTransferFrom(msg.sender, address(this), amount);

        (uint256 yesProbBps, ) = getMarketOdds(marketId);
        emit BetPlaced(marketId, msg.sender, isYes, amount, yesProbBps);
    }

    /// @notice Collect payout once the oracle finalizes the outcome.
    function claimWinnings(uint256 marketId) external nonReentrant {
        UserPosition storage pos = positions[marketId][msg.sender];
        if (pos.hasClaimed) revert AlreadyClaimed();

        (bool finalized, AIOptimisticOracle.Outcome outcome) = oracle.getFinalOutcome(marketId);
        if (!finalized) revert MarketNotFinalized();

        Market storage m = markets[marketId];
        uint256 totalPool = m.totalYesPool + m.totalNoPool;

        uint256 winningPool = 0;
        uint256 myWinningBet = 0;

        if (outcome == AIOptimisticOracle.Outcome.YES) {
            winningPool = m.totalYesPool;
            myWinningBet = pos.yesBet;
        } else if (outcome == AIOptimisticOracle.Outcome.NO) {
            winningPool = m.totalNoPool;
            myWinningBet = pos.noBet;
        }

        uint256 payout = 0;
        uint256 fee = 0;

        // If market is INVALID or nobody bet on the winning side, refund everyone's original stake.
        if (winningPool == 0) {
            payout = pos.yesBet + pos.noBet;
        } else {
            if (myWinningBet == 0) revert NothingToClaim();
            uint256 grossPayout = (myWinningBet * totalPool) / winningPool;

            // Take protocol fee only on net profit (never on the user's original principal)
            fee = ((grossPayout - myWinningBet) * marketFeeBps[marketId]) / 10_000;
            accumulatedFees += fee;
            payout = grossPayout - fee;
        }

        if (payout == 0) revert NothingToClaim();

        pos.hasClaimed = true;
        collateral.safeTransfer(msg.sender, payout);

        emit WinningsClaimed(marketId, msg.sender, payout, fee);
    }

    /// @notice Returns Polymarket-style implied probabilities in basis points (e.g., 6500 = 65.00%).
    function getMarketOdds(uint256 marketId) public view returns (uint256 yesProbBps, uint256 noProbBps) {
        Market storage m = markets[marketId];
        uint256 total = m.totalYesPool + m.totalNoPool;
        if (total == 0) {
            return (5000, 5000); // 50% / 50% default before any bets
        }
        yesProbBps = (m.totalYesPool * 10_000) / total;
        noProbBps = 10_000 - yesProbBps;
    }

    /// @notice Preview estimated payout for a hypothetical new bet (useful for frontend UI).
    function previewPayout(uint256 marketId, bool isYes, uint256 betAmount)
        external
        view
        returns (uint256 estimatedNetPayout)
    {
        Market storage m = markets[marketId];
        if (!m.exists) revert UnknownMarket(marketId);
        if (betAmount == 0) return 0;

        uint256 newTotal = m.totalYesPool + m.totalNoPool + betAmount;
        uint256 newSidePool = (isYes ? m.totalYesPool : m.totalNoPool) + betAmount;

        uint256 gross = (betAmount * newTotal) / newSidePool;
        uint256 fee = ((gross - betAmount) * marketFeeBps[marketId]) / 10_000;
        return gross - fee;
    }

    function setProtocolFee(uint256 _feeBps) external onlyOwner {
        if (_feeBps > MAX_FEE_BPS) revert FeeTooHigh(_feeBps);
        protocolFeeBps = _feeBps;
        emit ProtocolFeeUpdated(_feeBps);
    }

    function withdrawFees(address to) external onlyOwner nonReentrant {
        if (to == address(0)) revert InvalidAddress();
        uint256 amount = accumulatedFees;
        accumulatedFees = 0;
        collateral.safeTransfer(to, amount);
        emit FeesWithdrawn(to, amount);
    }
}
