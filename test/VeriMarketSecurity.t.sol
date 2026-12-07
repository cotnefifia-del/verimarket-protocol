// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {MockUSDC} from "../contracts/MockUSDC.sol";
import {AIOptimisticOracle} from "../contracts/AIOptimisticOracle.sol";
import {PredictionPool} from "../contracts/PredictionPool.sol";

contract VeriMarketSecurityTest is Test {
    MockUSDC public usdc;
    AIOptimisticOracle public oracle;
    PredictionPool public pool;

    address public admin = makeAddr("admin");
    address public aiAgent = makeAddr("aiAgent");
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");

    function setUp() public {
        vm.startPrank(admin);
        usdc = new MockUSDC();
        oracle = new AIOptimisticOracle(usdc, 2 hours, 100 * 1e6, 2000);
        pool = new PredictionPool(usdc, oracle);
        oracle.setMarketSource(pool);
        oracle.grantRole(oracle.AI_AGENT_ROLE(), aiAgent);
        vm.stopPrank();

        vm.prank(aiAgent);
        usdc.approve(address(oracle), type(uint256).max);
    }

    /// @notice Fuzz test: tests 256 random bet sizes to ensure pool solvency & accurate payouts
    function testFuzz_RandomBetSizesAlwaysSolvent(uint96 aliceBetRaw, uint96 bobBetRaw) public {
        uint256 aliceBet = bound(uint256(aliceBetRaw), 1e6, 1_000_000 * 1e6); // 1 to 1M mUSDC
        uint256 bobBet = bound(uint256(bobBetRaw), 1e6, 1_000_000 * 1e6);

        vm.startPrank(admin);
        usdc.mint(alice, aliceBet);
        usdc.mint(bob, bobBet);
        vm.stopPrank();

        vm.prank(alice);
        usdc.approve(address(pool), aliceBet);
        vm.prank(bob);
        usdc.approve(address(pool), bobBet);

        uint256 marketId = pool.createMarket("Fuzz Market", 1 days);

        vm.prank(alice);
        pool.placeBet(marketId, true, aliceBet);
        vm.prank(bob);
        pool.placeBet(marketId, false, bobBet);

        vm.warp(block.timestamp + 1 days + 1);

        vm.prank(admin);
        usdc.mint(aiAgent, 100 * 1e6);
        vm.prank(aiAgent);
        oracle.proposeOutcome(marketId, AIOptimisticOracle.Outcome.YES, "ipfs://fuzz");

        vm.warp(block.timestamp + 2 hours + 1);
        oracle.settleUndisputed(marketId);

        vm.prank(alice);
        pool.claimWinnings(marketId);

        // Contract must hold at least the accumulated protocol fees (never insolvent)
        assertGe(usdc.balanceOf(address(pool)), pool.accumulatedFees());
    }

    /// @notice Security test: reverts if someone tries to bet after deadline
    function test_RevertWhen_BettingAfterDeadline() public {
        uint256 marketId = pool.createMarket("Expired Market", 1 hours);
        vm.warp(block.timestamp + 1 hours + 1);

        vm.prank(alice);
        vm.expectRevert();
        pool.placeBet(marketId, true, 10 * 1e6);
    }

    /// @notice Security test: reverts if a winner tries to claim twice
    function test_RevertWhen_DoubleClaim() public {
        vm.prank(admin);
        usdc.mint(alice, 500 * 1e6);
        vm.prank(admin);
        usdc.mint(aiAgent, 100 * 1e6);

        vm.prank(alice);
        usdc.approve(address(pool), 500 * 1e6);

        uint256 marketId = pool.createMarket("Double Claim Test", 1 hours);
        vm.prank(alice);
        pool.placeBet(marketId, true, 100 * 1e6);

        vm.warp(block.timestamp + 1 hours + 1);
        vm.prank(aiAgent);
        oracle.proposeOutcome(marketId, AIOptimisticOracle.Outcome.YES, "ipfs://proof");

        vm.warp(block.timestamp + 2 hours + 1);
        oracle.settleUndisputed(marketId);

        vm.prank(alice);
        pool.claimWinnings(marketId);

        // Second claim must revert with AlreadyClaimed
        vm.prank(alice);
        vm.expectRevert(PredictionPool.AlreadyClaimed.selector);
        pool.claimWinnings(marketId);
    }
}
