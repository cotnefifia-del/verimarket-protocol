// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {MockUSDC} from "../contracts/MockUSDC.sol";
import {AIOptimisticOracle} from "../contracts/AIOptimisticOracle.sol";
import {PredictionPool} from "../contracts/PredictionPool.sol";

contract DeployVeriMarket is Script {
    // Default Oracle Parameters
    uint256 public constant DISPUTE_WINDOW = 2 hours;     // 7200 seconds
    uint256 public constant REQUIRED_BOND = 100 * 1e6;    // 100 mUSDC
    uint256 public constant SLASH_FEE_BPS = 2000;         // 20% protocol cut on slashed bonds

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        vm.startBroadcast(deployerPrivateKey);

        // 1. Deploy MockUSDC
        MockUSDC usdc = new MockUSDC();

        // 2. Deploy AIOptimisticOracle
        AIOptimisticOracle oracle = new AIOptimisticOracle(
            usdc,
            DISPUTE_WINDOW,
            REQUIRED_BOND,
            SLASH_FEE_BPS
        );

        // 3. Deploy PredictionPool
        PredictionPool pool = new PredictionPool(usdc, oracle);

        // 4. Wire contracts & grant initial roles to deployer (update for production)
        oracle.setMarketSource(pool);
        oracle.grantRole(oracle.AI_AGENT_ROLE(), deployer);
        oracle.grantRole(oracle.RESOLVER_ROLE(), deployer);

        vm.stopBroadcast();

        console.log("MockUSDC deployed at:", address(usdc));
        console.log("AIOptimisticOracle deployed at:", address(oracle));
        console.log("PredictionPool deployed at:", address(pool));
    }
}
