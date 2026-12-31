// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Cheats} from "./Cheats.sol";

/// @notice Checks that a call does its work at the gas a wallet sends: the lowest limit at which it
///         does not revert, which is what `eth_estimateGas` returns.
/// @dev The supplied WalletGas helper, with its forge-std import replaced by `Cheats`.
abstract contract WalletGas is Cheats {
    /// @dev The most gas one transaction may carry on Ethereum (EIP-7825).
    uint256 internal constant GAS_TO_SPARE = 16_777_216;

    struct Outcome {
        bool ok;
        bytes returned;
        bytes32 events;
    }

    /// @notice Fails the test unless `from` calling `target` with `data` does the same at a
    ///         wallet's gas as with gas to spare. Nothing is left changed.
    function assertSameAtWalletGas(address from, address target, bytes memory data) internal {
        (Outcome memory spare, Outcome memory wallet) = _both(from, target, data);
        vm.assertTrue(spare.ok, "the call reverts with gas to spare");
        vm.assertTrue(wallet.ok, "the call reverts at a wallet's gas");
        vm.assertEq(wallet.returned, spare.returned, "at a wallet's gas the call returns something else");
        vm.assertEq(wallet.events, spare.events, "at a wallet's gas the call emits different events");
    }

    function _both(address from, address target, bytes memory data)
        private
        returns (Outcome memory spare, Outcome memory wallet)
    {
        uint256 start = vm.snapshotState();
        spare = _callWith(from, target, data, GAS_TO_SPARE);
        if (spare.ok) {
            // What a node does for eth_estimateGas: find the lowest limit that does not revert.
            uint256 reverts = 0;
            uint256 passes = GAS_TO_SPARE;
            while (reverts + 1 < passes) {
                uint256 mid = (reverts + passes) / 2;
                vm.revertToState(start);
                if (_callWith(from, target, data, mid).ok) passes = mid;
                else reverts = mid;
            }
            vm.revertToState(start);
            wallet = _callWith(from, target, data, passes); // no margin: some senders add none
        }
        vm.revertToStateAndDelete(start);
    }

    function _callWith(address from, address target, bytes memory data, uint256 gas_)
        private
        returns (Outcome memory outcome)
    {
        vm.recordLogs();
        vm.prank(from);
        (outcome.ok, outcome.returned) = target.call{gas: gas_}(data);
        outcome.events = keccak256(abi.encode(vm.getRecordedLogs()));
    }
}
