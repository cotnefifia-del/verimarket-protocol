// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

// Play money for testing. It copies USDC's 6 decimals,
// but it has no value and anyone can mint as much as they like.
contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USDC", "mUSDC") {
        _mint(msg.sender, 1_000_000 * 10 ** decimals());
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    // Grab some free tokens so you can try placing bets.
    function faucet(uint256 amount) external {
        _mint(msg.sender, amount);
    }
}
