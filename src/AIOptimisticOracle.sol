// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Interface implemented by PredictionPool so the oracle can verify market deadlines.
interface IMarketSource {
    function marketDeadline(uint256 marketId) external view returns (uint256);
}

/// @title AIOptimisticOracle
/// @notice Optimistic oracle with AI proposals, collateral bonding, challenge periods, and slashing.
contract AIOptimisticOracle is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant AI_AGENT_ROLE = keccak256("AI_AGENT_ROLE");
    bytes32 public constant RESOLVER_ROLE = keccak256("RESOLVER_ROLE");

    enum Outcome {
        UNRESOLVED,
        YES,
        NO,
        INVALID
    }

    enum AssertionStatus {
        NONE,
        PROPOSED,
        DISPUTED,
        SETTLED
    }

    struct Assertion {
        address proposer;
        address disputer;
        Outcome proposedOutcome;
        Outcome finalOutcome;
        uint256 bondAmount;
        uint256 proposalTime;
        uint256 disputeDeadline;
        AssertionStatus status;
        string evidenceURI; // IPFS or URL hash of AI reasoning / proof
    }

    IERC20 public immutable collateral;
    IMarketSource public marketSource;

    uint256 public disputeWindow;       // e.g., 2 hours (7200 seconds)
    uint256 public requiredBond;        // e.g., 100 * 1e6 (100 mUSDC)
    uint256 public slashFeeBps;         // Protocol cut of slashed bond in basis points (e.g., 2000 = 20%)
    uint256 public accumulatedFees;

    mapping(uint256 => Assertion) public assertions;
    mapping(uint256 => uint256) public assertionFeeBps; // Fee rate locked in at proposal time

    event MarketSourceUpdated(address indexed newSource);
    event OracleParamsUpdated(uint256 disputeWindow, uint256 requiredBond, uint256 slashFeeBps);
    event OutcomeProposed(
        uint256 indexed marketId,
        address indexed proposer,
        Outcome proposedOutcome,
        uint256 bondAmount,
        uint256 disputeDeadline,
        string evidenceURI
    );
    event ProposalDisputed(
        uint256 indexed marketId,
        address indexed disputer,
        uint256 bondAmount
    );
    event AssertionSettled(
        uint256 indexed marketId,
        Outcome finalOutcome,
        address indexed winner,
        uint256 winnerPayout,
        uint256 protocolFee
    );
    event FeesWithdrawn(address indexed to, uint256 amount);

    error MarketSourceNotSet();
    error MarketSourceAlreadySet();
    error MarketDoesNotExist();
    error BettingStillOpen(uint256 currentTime, uint256 deadline);
    error InvalidOutcome();
    error AssertionAlreadyExists();
    error InvalidAssertionStatus(AssertionStatus current, AssertionStatus expected);
    error DisputeWindowExpired(uint256 currentTime, uint256 disputeDeadline);
    error DisputeWindowActive(uint256 currentTime, uint256 disputeDeadline);
    error SelfDisputeNotAllowed();
    error InvalidParams();

    constructor(
        IERC20 _collateral,
        uint256 _disputeWindow,
        uint256 _requiredBond,
        uint256 _slashFeeBps
    ) {
        if (_disputeWindow == 0 || _requiredBond == 0 || _slashFeeBps > 5000) {
            revert InvalidParams();
        }
        collateral = _collateral;
        disputeWindow = _disputeWindow;
        requiredBond = _requiredBond;
        slashFeeBps = _slashFeeBps;

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(AI_AGENT_ROLE, msg.sender);
        _grantRole(RESOLVER_ROLE, msg.sender);
    }

    /// @notice Links the PredictionPool once after deployment (solves circular constructor dependency).
    function setMarketSource(IMarketSource _marketSource) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (address(_marketSource) == address(0)) revert InvalidParams();
        if (address(marketSource) != address(0)) revert MarketSourceAlreadySet();
        marketSource = _marketSource;
        emit MarketSourceUpdated(address(_marketSource));
    }

    /// @notice Updates dispute window, required bond, or protocol slash fee.
    function setOracleParams(
        uint256 _disputeWindow,
        uint256 _requiredBond,
        uint256 _slashFeeBps
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (_disputeWindow == 0 || _requiredBond == 0 || _slashFeeBps > 5000) {
            revert InvalidParams();
        }
        disputeWindow = _disputeWindow;
        requiredBond = _requiredBond;
        slashFeeBps = _slashFeeBps;
        emit OracleParamsUpdated(_disputeWindow, _requiredBond, _slashFeeBps);
    }

    /// @notice Authorized AI agent proposes an outcome after a market's deadline and stakes a bond.
    function proposeOutcome(
        uint256 marketId,
        Outcome proposedOutcome,
        string calldata evidenceURI
    ) external onlyRole(AI_AGENT_ROLE) nonReentrant {
        if (address(marketSource) == address(0)) revert MarketSourceNotSet();
        if (proposedOutcome == Outcome.UNRESOLVED) revert InvalidOutcome();

        uint256 deadline = marketSource.marketDeadline(marketId);
        if (deadline == 0) revert MarketDoesNotExist();
        if (block.timestamp < deadline) revert BettingStillOpen(block.timestamp, deadline);

        Assertion storage a = assertions[marketId];
        if (a.status != AssertionStatus.NONE) revert AssertionAlreadyExists();

        uint256 bond = requiredBond;
        uint256 disputeEnd = block.timestamp + disputeWindow;

        a.proposer = msg.sender;
        a.proposedOutcome = proposedOutcome;
        a.bondAmount = bond;
        a.proposalTime = block.timestamp;
        a.disputeDeadline = disputeEnd;
        a.status = AssertionStatus.PROPOSED;
        a.evidenceURI = evidenceURI;
        assertionFeeBps[marketId] = slashFeeBps;

        collateral.safeTransferFrom(msg.sender, address(this), bond);

        emit OutcomeProposed(marketId, msg.sender, proposedOutcome, bond, disputeEnd, evidenceURI);
    }

    /// @notice Anyone can challenge the AI's proposal during the dispute window by matching the bond.
    function disputeOutcome(uint256 marketId) external nonReentrant {
        Assertion storage a = assertions[marketId];
        if (a.status != AssertionStatus.PROPOSED) {
            revert InvalidAssertionStatus(a.status, AssertionStatus.PROPOSED);
        }
        if (block.timestamp >= a.disputeDeadline) {
            revert DisputeWindowExpired(block.timestamp, a.disputeDeadline);
        }
        if (msg.sender == a.proposer) revert SelfDisputeNotAllowed();

        a.disputer = msg.sender;
        a.status = AssertionStatus.DISPUTED;

        collateral.safeTransferFrom(msg.sender, address(this), a.bondAmount);

        emit ProposalDisputed(marketId, msg.sender, a.bondAmount);
    }

    /// @notice Finalizes an unchallenged proposal once the dispute window has passed.
    function settleUndisputed(uint256 marketId) external nonReentrant {
        Assertion storage a = assertions[marketId];
        if (a.status != AssertionStatus.PROPOSED) {
            revert InvalidAssertionStatus(a.status, AssertionStatus.PROPOSED);
        }
        if (block.timestamp < a.disputeDeadline) {
            revert DisputeWindowActive(block.timestamp, a.disputeDeadline);
        }

        a.finalOutcome = a.proposedOutcome;
        a.status = AssertionStatus.SETTLED;

        uint256 bondRefund = a.bondAmount;
        collateral.safeTransfer(a.proposer, bondRefund);

        emit AssertionSettled(marketId, a.finalOutcome, a.proposer, bondRefund, 0);
    }

    /// @notice Fallback resolver settles a disputed market and slashes the dishonest party's bond.
    function resolveDispute(uint256 marketId, Outcome trueOutcome)
        external
        onlyRole(RESOLVER_ROLE)
        nonReentrant
    {
        if (trueOutcome == Outcome.UNRESOLVED) revert InvalidOutcome();

        Assertion storage a = assertions[marketId];
        if (a.status != AssertionStatus.DISPUTED) {
            revert InvalidAssertionStatus(a.status, AssertionStatus.DISPUTED);
        }

        a.finalOutcome = trueOutcome;
        a.status = AssertionStatus.SETTLED;

        // If the AI's proposal matched the true outcome, AI wins; otherwise the disputer wins.
        address winner = (trueOutcome == a.proposedOutcome) ? a.proposer : a.disputer;

        uint256 fee = (a.bondAmount * assertionFeeBps[marketId]) / 10_000;
        uint256 winnerPayout = (a.bondAmount * 2) - fee;
        accumulatedFees += fee;

        collateral.safeTransfer(winner, winnerPayout);

        emit AssertionSettled(marketId, trueOutcome, winner, winnerPayout, fee);
    }

    /// @notice Reads the final outcome for PredictionPool.
    function getFinalOutcome(uint256 marketId) external view returns (bool finalized, Outcome outcome) {
        Assertion storage a = assertions[marketId];
        if (a.status == AssertionStatus.SETTLED) {
            return (true, a.finalOutcome);
        }
        return (false, Outcome.UNRESOLVED);
    }

    /// @notice Admin withdraws accumulated protocol slashing fees.
    function withdrawFees(address to) external onlyRole(DEFAULT_ADMIN_ROLE) nonReentrant {
        uint256 amount = accumulatedFees;
        accumulatedFees = 0;
        collateral.safeTransfer(to, amount);
        emit FeesWithdrawn(to, amount);
    }
}
