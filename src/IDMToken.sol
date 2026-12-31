// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Intelligent Dance Market is a fixed-supply ERC-20 with 18 decimals.
contract IDMToken is ERC20 {
    /// @dev The immediate deployer receives the entire supply for distribution.
    constructor() ERC20("Intelligent Dance Market", "IDM") {
        _mint(msg.sender, 1_000_000_000 * 10 ** decimals());
    }
}
