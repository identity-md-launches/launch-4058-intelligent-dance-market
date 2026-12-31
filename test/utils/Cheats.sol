// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev The Foundry cheatcodes these suites use. forge-std is not vendored in this repository.
interface VmCheats {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function expectRevert(bytes calldata reason) external;
    function prank(address sender) external;
    function prank(address sender, address origin) external;
    function deal(address account, uint256 balance) external;
    function snapshotState() external returns (uint256);
    function revertToState(uint256 id) external returns (bool);
    function revertToStateAndDelete(uint256 id) external returns (bool);
    function toString(address value) external pure returns (string memory);
    function assertTrue(bool value, string calldata err) external pure;
    function assertFalse(bool value, string calldata err) external pure;
    function assertEq(uint256 left, uint256 right, string calldata err) external pure;
    function assertEq(bytes32 left, bytes32 right, string calldata err) external pure;
    function assertEq(address left, address right, string calldata err) external pure;
    function assertEq(string calldata left, string calldata right, string calldata err) external pure;
    function assertEq(bytes calldata left, bytes calldata right, string calldata err) external pure;
}

abstract contract Cheats {
    VmCheats internal constant vm = VmCheats(address(uint160(uint256(keccak256("hevm cheat code")))));

    /// @dev Maps any fuzz input into [min, max] without discarding the run.
    function _bound(uint256 x, uint256 min, uint256 max) internal pure returns (uint256) {
        if (x >= min && x <= max) return x;
        return min + x % (max - min + 1);
    }
}
