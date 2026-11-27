// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

interface IMarketSource {
    /// @return deadline betting close time, or 0 if the market does not exist
    function marketDeadline(uint256 marketId) external view returns (uint256 deadline);
}

// Decides how each market ended.
// The AI proposes an answer, people get a short window to challenge it,
// and a human arbitrator settles any argument.
contract AIOptimisticOracle is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    enum Outcome { UNRESOLVED, YES, NO, INVALID }
    enum Status { NONE, PROPOSED, DISPUTED, FINALIZED }

    struct Resolution {
        Status status;
        Outcome outcome;
        uint256 confidenceScore;
        string ipfsEvidenceCID;
        uint256 disputeDeadline;
        uint256 arbitrationDeadline;
        address challenger;
        uint256 bond;
    }

    // If someone goes quiet, we don't want money stuck forever.
    uint256 public constant ARBITRATION_PERIOD = 3 days;
    uint256 public constant PROPOSAL_TIMEOUT = 7 days;

    IERC20 public immutable bondToken;
    IMarketSource public marketSource;
    address public aiOracleSigner;
    address public arbitrator;
    uint256 public minConfidence = 85;
    uint256 public disputeWindow = 120; // seconds; demo value, raise for real use
    uint256 public disputeBond;

    mapping(uint256 => Resolution) public resolutions;

    event OutcomeProposed(uint256 indexed marketId, Outcome outcome, uint256 confidence, string ipfsCID);
    event OutcomeDisputed(uint256 indexed marketId, address indexed challenger);
    event OutcomeFinalized(uint256 indexed marketId, Outcome finalOutcome);
    event ConfigUpdated();

    constructor(address _signer, address _arbitrator, address _bondToken, uint256 _disputeBond) Ownable(msg.sender) {
        require(_signer != address(0) && _arbitrator != address(0) && _bondToken != address(0), "Oracle: Zero address");
        require(_disputeBond > 0, "Oracle: Zero bond");
        aiOracleSigner = _signer;
        arbitrator = _arbitrator;
        bondToken = IERC20(_bondToken);
        disputeBond = _disputeBond;
    }

    // Settings only the owner can change

    // Connects the oracle to the pool. Works only once, so it can't be swapped later.
    function setMarketSource(address source) external onlyOwner {
        require(address(marketSource) == address(0) && source != address(0), "Oracle: Cannot set source");
        marketSource = IMarketSource(source);
        emit ConfigUpdated();
    }

    function setAIOracleSigner(address signer) external onlyOwner {
        require(signer != address(0), "Oracle: Zero address");
        aiOracleSigner = signer;
        emit ConfigUpdated();
    }

    function setArbitrator(address newArbitrator) external onlyOwner {
        require(newArbitrator != address(0), "Oracle: Zero address");
        arbitrator = newArbitrator;
        emit ConfigUpdated();
    }

    function setParameters(uint256 confidence, uint256 window, uint256 bond) external onlyOwner {
        require(confidence <= 100 && window >= 60 && window <= 7 days && bond > 0, "Oracle: Bad parameters");
        minConfidence = confidence;
        disputeWindow = window;
        disputeBond = bond;
        emit ConfigUpdated();
    }

    // Settling a market

    // The AI posts its answer, with a link to the evidence on IPFS.
    // It only gets one shot per market, and only after betting has closed.
    function proposeOutcome(uint256 marketId, Outcome outcome, uint256 confidenceScore, string calldata cid) external {
        require(msg.sender == aiOracleSigner, "Oracle: Not AI agent");
        require(outcome == Outcome.YES || outcome == Outcome.NO, "Oracle: Invalid outcome");
        require(confidenceScore <= 100, "Oracle: Invalid confidence");
        uint256 deadline = _deadlineOf(marketId);
        require(block.timestamp >= deadline, "Oracle: Betting still open");
        require(block.timestamp <= deadline + PROPOSAL_TIMEOUT, "Oracle: Proposal too late");

        Resolution storage r = resolutions[marketId];
        require(r.status == Status.NONE, "Oracle: Already proposed");

        r.outcome = outcome;
        r.confidenceScore = confidenceScore;
        r.ipfsEvidenceCID = cid;
        emit OutcomeProposed(marketId, outcome, confidenceScore, cid);

        // Not confident enough? Send it straight to a human.
        if (confidenceScore < minConfidence) {
            r.status = Status.DISPUTED;
            r.arbitrationDeadline = block.timestamp + ARBITRATION_PERIOD;
            emit OutcomeDisputed(marketId, address(0));
        } else {
            r.status = Status.PROPOSED;
            r.disputeDeadline = block.timestamp + disputeWindow;
        }
    }

    // Think the answer is wrong? Put down a bond and challenge it.
    // (Approve this contract to spend the bond first.)
    function disputeOutcome(uint256 marketId) external nonReentrant {
        Resolution storage r = resolutions[marketId];
        require(r.status == Status.PROPOSED, "Oracle: Cannot dispute");
        require(block.timestamp <= r.disputeDeadline, "Oracle: Dispute window closed");

        r.status = Status.DISPUTED;
        r.challenger = msg.sender;
        r.bond = disputeBond;
        r.arbitrationDeadline = block.timestamp + ARBITRATION_PERIOD;
        bondToken.safeTransferFrom(msg.sender, address(this), r.bond);
        emit OutcomeDisputed(marketId, msg.sender);
    }

    // The arbitrator has the final say. If the challenger was right they get
    // their bond back, if not the arbitrator keeps it.
    function resolveDispute(uint256 marketId, Outcome finalOutcome) external nonReentrant {
        require(msg.sender == arbitrator, "Oracle: Not arbitrator");
        require(finalOutcome != Outcome.UNRESOLVED, "Oracle: Invalid outcome");
        Resolution storage r = resolutions[marketId];
        require(r.status == Status.DISPUTED, "Oracle: Not disputed");
        require(block.timestamp <= r.arbitrationDeadline, "Oracle: Arbitration expired");

        address recipient;
        if (finalOutcome != r.outcome) {
            recipient = r.challenger; // challenger was right
        } else {
            recipient = arbitrator; // challenger was wrong
        }
        _settle(marketId, finalOutcome, recipient);
    }

    // Anyone can call this to close things out. If nobody answered or ruled
    // in time, the market is marked INVALID and everyone can take their money back.
    function finalizeOutcome(uint256 marketId) external nonReentrant {
        Resolution storage r = resolutions[marketId];
        if (r.status == Status.PROPOSED) {
            require(block.timestamp > r.disputeDeadline, "Oracle: Window still active");
            _settle(marketId, r.outcome, address(0));
        } else if (r.status == Status.DISPUTED) {
            require(block.timestamp > r.arbitrationDeadline, "Oracle: Awaiting arbitrator");
            _settle(marketId, Outcome.INVALID, r.challenger);
        } else {
            require(r.status == Status.NONE, "Oracle: Already finalized");
            require(block.timestamp > _deadlineOf(marketId) + PROPOSAL_TIMEOUT, "Oracle: No proposal yet");
            _settle(marketId, Outcome.INVALID, address(0));
        }
    }

    function getFinalOutcome(uint256 marketId) external view returns (bool, Outcome) {
        Resolution storage r = resolutions[marketId];
        return (r.status == Status.FINALIZED, r.outcome);
    }

    function _deadlineOf(uint256 marketId) private view returns (uint256 deadline) {
        require(address(marketSource) != address(0), "Oracle: Source not set");
        deadline = marketSource.marketDeadline(marketId);
        require(deadline != 0, "Oracle: Unknown market");
    }

    function _settle(uint256 marketId, Outcome outcome, address bondRecipient) private {
        Resolution storage r = resolutions[marketId];
        r.status = Status.FINALIZED;
        r.outcome = outcome;
        uint256 bond = r.bond;
        r.bond = 0;
        if (bond > 0) bondToken.safeTransfer(bondRecipient, bond);
        emit OutcomeFinalized(marketId, outcome);
    }
}
