// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

/// @title MockUSDC
/// @notice 6-decimal test collateral token for VeriMarket with public faucet and minter role.
contract MockUSDC is ERC20, AccessControl {
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");
    uint256 public constant MAX_FAUCET_AMOUNT = 100_000 * 1e6; // 100,000 mUSDC cap per faucet call

    error FaucetLimitExceeded(uint256 requested, uint256 maxAllowed);

    constructor() ERC20("Mock USDC", "mUSDC") {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(MINTER_ROLE, msg.sender);
        _mint(msg.sender, 1_000_000 * 10 ** decimals());
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    /// @notice Allows anyone to mint test tokens up to MAX_FAUCET_AMOUNT for UI/local testing.
    function faucet(uint256 amount) external {
        if (amount > MAX_FAUCET_AMOUNT) {
            revert FaucetLimitExceeded(amount, MAX_FAUCET_AMOUNT);
        }
        _mint(msg.sender, amount);
    }

    /// @notice Unrestricted mint for authorized test scripts or liquidity bootstrappers.
    function mint(address to, uint256 amount) external onlyRole(MINTER_ROLE) {
        _mint(to, amount);
    }
}
