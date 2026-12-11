// SPDX-License-Identifier: MIT
pragma solidity ^0.9.0;

import {Script, console} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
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

        // 1. Use a mock token locally and configured USDC on deployed networks.
        IERC20 usdc;
        if (block.chainid == 31337 || block.chainid == 1337) {
            usdc = IERC20(address(new MockUSDC()));
        } else {
            string memory key = string.concat("USDC_ADDRESS_", vm.toString(block.chainid));
            usdc = IERC20(vm.envAddress(key));
        }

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

        console.log("Collateral token:", address(usdc));
        console.log("AIOptimisticOracle deployed at:", address(oracle));
        console.log("PredictionPool deployed at:", address(pool));
    }
}
