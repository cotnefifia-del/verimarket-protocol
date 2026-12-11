
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {AIOptimisticOracle} from "../src/AIOptimisticOracle.sol";
import {PredictionPool} from "../src/PredictionPool.sol";
import {MockUSDC} from "./mocks/MockUSDC.sol";

contract VeriMarketTest is Test {
    MockUSDC public usdc;
    AIOptimisticOracle public oracle;
    PredictionPool public pool;

    address public admin = makeAddr("admin");
    address public aiAgent = makeAddr("aiAgent");
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public disputer = makeAddr("disputer");

    uint256 public constant DISPUTE_WINDOW = 2 hours;
    uint256 public constant REQUIRED_BOND = 100 * 1e6; // 100 mUSDC
    uint256 public constant SLASH_FEE_BPS = 2000;      // 20%

    function setUp() public {
        vm.startPrank(admin);

        // 1. Deploy all 3 contracts
        usdc = new MockUSDC();
        oracle = new AIOptimisticOracle(usdc, DISPUTE_WINDOW, REQUIRED_BOND, SLASH_FEE_BPS);
        pool = new PredictionPool(usdc, oracle);

        // 2. Link PredictionPool to Oracle and grant AI role
        oracle.setMarketSource(pool);
        oracle.grantRole(oracle.AI_AGENT_ROLE(), aiAgent);

        // 3. Fund test accounts with MockUSDC
        usdc.mint(aiAgent, 1_000 * 1e6);
        usdc.mint(alice, 1_000 * 1e6);
        usdc.mint(bob, 1_000 * 1e6);
        usdc.mint(disputer, 1_000 * 1e6);

        vm.stopPrank();

        // 4. Approve contracts to spend user tokens
        vm.prank(alice);
        usdc.approve(address(pool), type(uint256).max);

        vm.prank(bob);
        usdc.approve(address(pool), type(uint256).max);

        vm.prank(aiAgent);
        usdc.approve(address(oracle), type(uint256).max);

        vm.prank(disputer);
        usdc.approve(address(oracle), type(uint256).max);
    }

    function test_FullLifecycle_UndisputedWin() public {
        // 1. Alice creates a 1-day market
        vm.prank(alice);
        uint256 marketId = pool.createMarket("Will ETH hit $5,000 by tomorrow?", 1 days);

        // 2. Alice bets 300 mUSDC on YES; Bob bets 100 mUSDC on NO
        vm.prank(alice);
        pool.placeBet(marketId, true, 300 * 1e6);

        vm.prank(bob);
        pool.placeBet(marketId, false, 100 * 1e6);

        // Check odds: 300 / 400 = 75% YES (7500 bps), 25% NO (2500 bps)
        (uint256 yesProb, uint256 noProb) = pool.getMarketOdds(marketId);
        assertEq(yesProb, 7500);
        assertEq(noProb, 2500);

        // 3. Warp time past the 1-day betting deadline
        vm.warp(block.timestamp + 1 days + 1);

        // 4. AI Agent proposes YES and locks 100 mUSDC bond
        vm.prank(aiAgent);
        oracle.proposeOutcome(marketId, AIOptimisticOracle.Outcome.YES, "ipfs://proof-eth-5k");
        assertEq(usdc.balanceOf(aiAgent), 900 * 1e6);

        // 5. Warp past the 2-hour dispute window and settle
        vm.warp(block.timestamp + DISPUTE_WINDOW + 1);
        oracle.settleUndisputed(marketId);

        // AI gets its 100 mUSDC bond back
        assertEq(usdc.balanceOf(aiAgent), 1_000 * 1e6);

        // 6. Alice claims winnings (400 total pot - 2% fee on her 100 profit = 398 mUSDC)
        uint256 aliceBefore = usdc.balanceOf(alice);
        vm.prank(alice);
        pool.claimWinnings(marketId);

        assertEq(usdc.balanceOf(alice) - aliceBefore, 398 * 1e6);
        assertEq(pool.accumulatedFees(), 2 * 1e6);
    }

    function test_DisputeAndSlashDishonestAI() public {
        vm.prank(alice);
        uint256 marketId = pool.createMarket("Did Team A win?", 1 hours);

        vm.prank(alice);
        pool.placeBet(marketId, true, 200 * 1e6);

        vm.prank(bob);
        pool.placeBet(marketId, false, 200 * 1e6);

        vm.warp(block.timestamp + 1 hours + 1);

        // AI lies and proposes YES
        vm.prank(aiAgent);
        oracle.proposeOutcome(marketId, AIOptimisticOracle.Outcome.YES, "ipfs://fake-proof");

        // Disputer challenges within the 2-hour window
        vm.prank(disputer);
        oracle.disputeOutcome(marketId);

        // Admin/Resolver overturns the AI and sets true outcome to NO
        vm.prank(admin);
        oracle.resolveDispute(marketId, AIOptimisticOracle.Outcome.NO);

        // Disputer gets own 100 bond + 80% of AI's 100 bond = 180 mUSDC payout (1080 total)
        assertEq(usdc.balanceOf(disputer), 1_080 * 1e6);
        // Dishonest AI loses its 100 bond (stays at 900)
        assertEq(usdc.balanceOf(aiAgent), 900 * 1e6);

        // Bob (who bet NO) claims the 400 pot minus 2% fee on his 200 profit = 396 mUSDC
        vm.prank(bob);
        pool.claimWinnings(marketId);
        assertEq(usdc.balanceOf(bob), 1_196 * 1e6);
    }

    function test_InvalidOutcomeRefundsEveryone() public {
        vm.prank(alice);
        uint256 marketId = pool.createMarket("Canceled event?", 1 hours);

        vm.prank(alice);
        pool.placeBet(marketId, true, 150 * 1e6);

        vm.warp(block.timestamp + 1 hours + 1);

        vm.prank(aiAgent);
        oracle.proposeOutcome(marketId, AIOptimisticOracle.Outcome.INVALID, "ipfs://event-canceled");

        vm.warp(block.timestamp + DISPUTE_WINDOW + 1);
        oracle.settleUndisputed(marketId);

        // Alice gets 100% of her 150 mUSDC back with zero fee
        vm.prank(alice);
        pool.claimWinnings(marketId);
        assertEq(usdc.balanceOf(alice), 1_000 * 1e6);
    }
}
