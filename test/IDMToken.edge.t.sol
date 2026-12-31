// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IDMToken} from "../src/IDMToken.sol";
import {VmCheats} from "./utils/Cheats.sol";
import {WalletGas} from "./utils/WalletGas.sol";

/// @dev Creates the token and hands the whole supply out in one call, as the launch factory does.
contract OneCallLauncher {
    function launch(address distributor, address pool, address requester) external returns (IDMToken token) {
        token = new IDMToken();
        uint256 supply = token.totalSupply();
        uint256 swarm = supply / 10;
        uint256 seed = supply * 8 / 10;
        require(token.transfer(distributor, swarm), "swarm share");
        require(token.transfer(pool, seed), "pool seed");
        require(token.transfer(requester, supply - swarm - seed), "remainder");
    }

    function deployWithValue() external payable returns (address created) {
        bytes memory code = type(IDMToken).creationCode;
        assembly ("memory-safe") {
            created := create(callvalue(), add(code, 32), mload(code))
        }
    }
}

/// @notice Inputs and callers at the edges: refusals leave no trace, and nothing exists beyond the
///         nine ERC-20 functions.
contract IDMTokenEdgeTest is WalletGas {
    uint256 private constant SUPPLY = 1_000_000_000 ether;
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant CAROL = address(0xCA201);

    IDMToken private token;

    function setUp() public {
        token = new IDMToken();
    }

    // ---------------------------------------------------------------- creation

    function testSupplyGoesToTheCreatingContractNotTheTransactionOrigin() public {
        OneCallLauncher launcher = new OneCallLauncher();
        vm.prank(ALICE, BOB);
        IDMToken launched = launcher.launch(address(0xD157), address(0x9001), CAROL);

        vm.assertEq(launched.balanceOf(address(0xD157)), 100_000_000 ether, "swarm share");
        vm.assertEq(launched.balanceOf(address(0x9001)), 800_000_000 ether, "pool seed");
        vm.assertEq(launched.balanceOf(CAROL), 100_000_000 ether, "remainder");
        vm.assertEq(launched.balanceOf(address(launcher)), 0, "launcher kept tokens");
        vm.assertEq(launched.balanceOf(ALICE), 0, "caller was minted tokens");
        vm.assertEq(launched.balanceOf(BOB), 0, "origin was minted tokens");
        vm.assertEq(launched.totalSupply(), SUPPLY, "supply");
    }

    function testCreationRefusesEth() public {
        OneCallLauncher launcher = new OneCallLauncher();
        vm.assertTrue(launcher.deployWithValue() != address(0), "creation without ETH must work");
        vm.deal(address(this), 1);
        vm.assertEq(launcher.deployWithValue{value: 1}(), address(0), "creation took ETH");
    }

    function testDeploymentsShareNoState() public {
        IDMToken other = new IDMToken();
        token.transfer(ALICE, 5);
        token.approve(BOB, 7);
        vm.assertEq(other.balanceOf(ALICE), 0, "balance leaked");
        vm.assertEq(other.allowance(address(this), BOB), 0, "allowance leaked");
        vm.assertEq(other.balanceOf(address(this)), SUPPLY, "other supply moved");
    }

    // --------------------------------------------------------------- transfers

    function testTransferBeyondBalanceReverts() public {
        token.transfer(ALICE, 10);
        _expectBalanceError(ALICE, 10, 11);
        vm.prank(ALICE);
        token.transfer(BOB, 11);

        _expectBalanceError(ALICE, 10, type(uint256).max);
        vm.prank(ALICE);
        token.transfer(BOB, type(uint256).max);

        // A self-transfer needs the balance too.
        _expectBalanceError(ALICE, 10, 11);
        vm.prank(ALICE);
        token.transfer(ALICE, 11);

        // An account that never held anything.
        _expectBalanceError(CAROL, 0, 1);
        vm.prank(CAROL);
        token.transfer(BOB, 1);

        vm.assertEq(token.balanceOf(ALICE), 10, "sender");
        vm.assertEq(token.balanceOf(BOB), 0, "recipient");
    }

    function testSameTransferTwiceFailsOnceTheBalanceIsSpent() public {
        token.transfer(ALICE, SUPPLY);
        _expectBalanceError(address(this), 0, SUPPLY);
        token.transfer(ALICE, SUPPLY);
        vm.assertEq(token.balanceOf(ALICE), SUPPLY, "recipient");
    }

    function testZeroAddressCannotReceiveEvenNothing() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 0);
    }

    function testTokensSentToTheTokenItselfStayCounted() public {
        token.transfer(address(token), 3);
        vm.assertEq(token.balanceOf(address(token)), 3, "token's own balance");
        vm.assertEq(token.balanceOf(address(this)), SUPPLY - 3, "sender");
        vm.assertEq(token.totalSupply(), SUPPLY, "supply");
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzzTransferToAnyRecipientIsExact(address to, uint256 heldSeed, uint256 amountSeed) public {
        if (to == address(0) || to == ALICE) to = BOB;
        uint256 held = _bound(heldSeed, 0, SUPPLY);
        uint256 amount = _bound(amountSeed, 0, held);
        token.transfer(ALICE, held);
        uint256 before = token.balanceOf(to);

        vm.recordLogs();
        vm.prank(ALICE);
        vm.assertTrue(token.transfer(to, amount), "returned false");

        _assertOnlyTransferLogged(ALICE, to, amount);
        vm.assertEq(token.balanceOf(ALICE), held - amount, "sender");
        vm.assertEq(token.balanceOf(to), before + amount, "recipient");
        vm.assertEq(token.totalSupply(), SUPPLY, "supply");
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzzTransferBeyondBalanceReverts(uint256 heldSeed, uint256 amountSeed) public {
        uint256 held = _bound(heldSeed, 0, SUPPLY);
        uint256 amount = _bound(amountSeed, held + 1, type(uint256).max);
        token.transfer(ALICE, held);
        _expectBalanceError(ALICE, held, amount);
        vm.prank(ALICE);
        token.transfer(BOB, amount);
        vm.assertEq(token.balanceOf(ALICE), held, "sender");
        vm.assertEq(token.balanceOf(BOB), 0, "recipient");
    }

    // -------------------------------------------------------------- allowances

    function testApprovalIsForOneOwnerAndOneSpender() public {
        token.transfer(BOB, 50);
        token.approve(ALICE, 50);
        vm.assertEq(token.allowance(address(this), ALICE), 50, "granted");
        vm.assertEq(token.allowance(ALICE, address(this)), 0, "reversed");

        _expectAllowanceError(CAROL, 0, 1);
        vm.prank(CAROL);
        token.transferFrom(address(this), CAROL, 1);

        // Alice's approval from this contract says nothing about Bob's tokens.
        _expectAllowanceError(ALICE, 0, 1);
        vm.prank(ALICE);
        token.transferFrom(BOB, ALICE, 1);
    }

    function testApproveReplacesThePreviousAmount() public {
        token.approve(ALICE, 100);
        token.approve(ALICE, 40);
        vm.assertEq(token.allowance(address(this), ALICE), 40, "allowance was not replaced");
        _expectAllowanceError(ALICE, 40, 41);
        vm.prank(ALICE);
        token.transferFrom(address(this), ALICE, 41);
    }

    function testExactAllowanceIsSpentOnce() public {
        token.approve(ALICE, 25);
        vm.prank(ALICE);
        token.transferFrom(address(this), BOB, 25);
        vm.assertEq(token.allowance(address(this), ALICE), 0, "allowance left over");
        _expectAllowanceError(ALICE, 0, 25);
        vm.prank(ALICE);
        token.transferFrom(address(this), BOB, 25);
        vm.assertEq(token.balanceOf(BOB), 25, "recipient");
    }

    /// @dev Only the exact maximum means unlimited.
    function testOneBelowTheMaximumAllowanceIsSpent() public {
        token.approve(ALICE, type(uint256).max - 1);
        vm.prank(ALICE);
        token.transferFrom(address(this), BOB, 10);
        vm.assertEq(token.allowance(address(this), ALICE), type(uint256).max - 11, "allowance");
    }

    function testUnlimitedAllowanceDoesNotCreateBalance() public {
        token.transfer(ALICE, 10);
        vm.prank(ALICE);
        token.approve(BOB, type(uint256).max);
        _expectBalanceError(ALICE, 10, 11);
        vm.prank(BOB);
        token.transferFrom(ALICE, BOB, 11);
        vm.assertEq(token.balanceOf(ALICE), 10, "owner");
        vm.assertEq(token.allowance(ALICE, BOB), type(uint256).max, "allowance");
    }

    function testOwnerNeedsAnAllowanceToUseTransferFrom() public {
        _expectAllowanceError(address(this), 0, 1);
        token.transferFrom(address(this), BOB, 1);
        token.approve(address(this), 1);
        vm.assertTrue(token.transferFrom(address(this), BOB, 1), "returned false");
        vm.assertEq(token.balanceOf(BOB), 1, "recipient");
        vm.assertEq(token.allowance(address(this), address(this)), 0, "allowance");
    }

    function testTransferFromBackToTheOwnerSpendsAllowanceOnly() public {
        token.approve(ALICE, SUPPLY);
        vm.prank(ALICE);
        token.transferFrom(address(this), address(this), SUPPLY);
        vm.assertEq(token.balanceOf(address(this)), SUPPLY, "owner");
        vm.assertEq(token.allowance(address(this), ALICE), 0, "allowance");
    }

    function testTransferFromToZeroAddressRestoresTheAllowance() public {
        token.approve(ALICE, 9);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(ALICE);
        token.transferFrom(address(this), address(0), 9);
        vm.assertEq(token.allowance(address(this), ALICE), 9, "allowance");
        vm.assertEq(token.balanceOf(address(this)), SUPPLY, "owner");
        vm.assertEq(token.totalSupply(), SUPPLY, "burned");
    }

    /// @dev A transferFrom the zero address would look like a mint in the logs, even for nothing.
    function testNothingCanBeMovedFromTheZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        token.transferFrom(address(0), ALICE, 0);
        _expectAllowanceError(address(this), 0, 1);
        token.transferFrom(address(0), ALICE, 1);
        vm.assertEq(token.balanceOf(ALICE), 0, "recipient");
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzzTransferFromSpendsExactly(uint256 allowed, uint256 heldSeed, uint256 amountSeed) public {
        uint256 held = _bound(heldSeed, 0, SUPPLY);
        uint256 amount = _bound(amountSeed, 0, allowed < held ? allowed : held);
        token.transfer(ALICE, held);
        vm.prank(ALICE);
        token.approve(BOB, allowed);

        vm.recordLogs();
        vm.prank(BOB);
        vm.assertTrue(token.transferFrom(ALICE, CAROL, amount), "returned false");

        _assertOnlyTransferLogged(ALICE, CAROL, amount);
        vm.assertEq(token.balanceOf(ALICE), held - amount, "owner");
        vm.assertEq(token.balanceOf(CAROL), amount, "recipient");
        vm.assertEq(token.balanceOf(BOB), 0, "spender");
        uint256 left = allowed == type(uint256).max ? allowed : allowed - amount;
        vm.assertEq(token.allowance(ALICE, BOB), left, "allowance");
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzzTransferFromBeyondAllowanceReverts(uint256 allowedSeed, uint256 amountSeed) public {
        uint256 allowed = _bound(allowedSeed, 0, SUPPLY - 1);
        uint256 amount = _bound(amountSeed, allowed + 1, SUPPLY); // always within the owner's balance
        token.approve(ALICE, allowed);
        _expectAllowanceError(ALICE, allowed, amount);
        vm.prank(ALICE);
        token.transferFrom(address(this), ALICE, amount);
        vm.assertEq(token.allowance(address(this), ALICE), allowed, "allowance");
        vm.assertEq(token.balanceOf(ALICE), 0, "spender");
    }

    // ------------------------------------------------- nothing beyond the ERC-20

    function testNoAdministrativeCallExistsForDeployerOrStranger() public {
        token.transfer(ALICE, 100);
        string[14] memory signatures = [
            "mint(address,uint256)",
            "burn(address,uint256)",
            "burn(uint256)",
            "burnFrom(address,uint256)",
            "owner()",
            "transferOwnership(address)",
            "initialize(address)",
            "upgradeTo(address)",
            "pause()",
            "freeze(address)",
            "blacklist(address)",
            "seize(address)",
            "setTransfersEnabled(bool)",
            "setFee(uint256)"
        ];
        for (uint256 i; i < signatures.length; ++i) {
            bytes memory data = abi.encodeWithSignature(signatures[i], ALICE, 1);
            (bool ok,) = address(token).call(data);
            vm.assertFalse(ok, signatures[i]);
            vm.prank(BOB);
            (ok,) = address(token).call(data);
            vm.assertFalse(ok, signatures[i]);
        }
        vm.assertEq(token.balanceOf(ALICE), 100, "holder");
        vm.assertEq(token.totalSupply(), SUPPLY, "supply");
    }

    /// forge-config: default.fuzz.runs = 2000
    function testFuzzUnknownSelectorsAreRefused(bytes4 selector, uint256 a, uint256 b, uint256 c) public {
        if (_isERC20Selector(selector)) return;
        (bool ok,) = address(token).call(abi.encodeWithSelector(selector, a, b, c));
        vm.assertFalse(ok, "a call outside the ERC-20 interface was answered");
    }

    function testMalformedCalldataIsRefused() public {
        bytes[5] memory calls = [
            bytes(""),
            hex"a9059cbb",
            abi.encodeWithSelector(IERC20.transfer.selector, ALICE), // no amount
            abi.encodeWithSelector(IERC20.transfer.selector, type(uint256).max, 1), // not an address
            abi.encodeWithSelector(IERC20.transferFrom.selector, address(this), ALICE) // no amount
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok, bytes memory returned) = address(token).call(calls[i]);
            vm.assertFalse(ok, "malformed call accepted");
            vm.assertEq(returned.length, 0, "refused for another reason");
        }
        vm.assertEq(token.balanceOf(address(this)), SUPPLY, "holder");
    }

    function testEthIsRefusedByEveryEntryPoint() public {
        vm.deal(address(this), 1 ether);
        bytes[5] memory calls = [
            bytes(""),
            abi.encodeCall(IERC20.transfer, (ALICE, 1)),
            abi.encodeCall(IERC20.approve, (ALICE, 1)),
            abi.encodeCall(IERC20.transferFrom, (address(this), ALICE, 0)),
            abi.encodeCall(IERC20.totalSupply, ())
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok,) = address(token).call{value: 1}(calls[i]);
            vm.assertFalse(ok, "ETH accepted");
        }
        vm.assertEq(address(token).balance, 0, "ETH stuck in the token");
        vm.assertEq(token.balanceOf(ALICE), 0, "a refused call moved tokens");
    }

    // --------------------------------------------------------------------- gas

    /// @dev The token never reads the gas left and never calls out, so it can neither skip work when
    ///      gas is short nor be re-entered. Scans instructions only: push data is stepped over and
    ///      bytes after a terminating instruction count only from the next JUMPDEST.
    function testRuntimeNeitherReadsGasNorCallsOut() public view {
        bytes memory code = address(token).code;
        vm.assertTrue(code.length != 0, "no code");
        bool reachable = true;
        for (uint256 i; i < code.length; ++i) {
            uint8 op = uint8(code[i]);
            if (op == 0x5B) reachable = true;
            if (op >= 0x60 && op <= 0x7F) {
                i += op - 0x5F;
                continue;
            }
            if (!reachable) continue;
            vm.assertTrue(op != 0x5A, "GAS");
            vm.assertTrue(op < 0xF0 || op == 0xF3 || op == 0xFD || op == 0xFE, "call, create or selfdestruct");
            if (op == 0x00 || op == 0x56 || op == 0xF3 || op == 0xFD || op == 0xFE) reachable = false;
        }
    }

    /// @dev The scan above says no function can differ at a wallet's gas; this runs each one there.
    function testEveryWriteDoesTheSameAtAWalletsGas() public {
        token.transfer(ALICE, 100);
        vm.prank(ALICE);
        token.approve(BOB, 60);
        assertSameAtWalletGas(ALICE, address(token), abi.encodeCall(token.transfer, (CAROL, 100)));
        assertSameAtWalletGas(ALICE, address(token), abi.encodeCall(token.approve, (CAROL, 5)));
        assertSameAtWalletGas(BOB, address(token), abi.encodeCall(token.transferFrom, (ALICE, CAROL, 60)));
        vm.assertEq(token.balanceOf(CAROL), 0, "the check left state behind");
    }

    // ----------------------------------------------------------------- helpers

    function _expectBalanceError(address holder, uint256 held, uint256 needed) private {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, holder, held, needed));
    }

    function _expectAllowanceError(address spender, uint256 allowed, uint256 needed) private {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, allowed, needed)
        );
    }

    function _assertOnlyTransferLogged(address from, address to, uint256 amount) private {
        VmCheats.Log[] memory logs = vm.getRecordedLogs();
        vm.assertEq(logs.length, 1, "log count");
        vm.assertEq(logs[0].emitter, address(token), "emitter");
        vm.assertEq(logs[0].topics.length, 3, "topic count");
        vm.assertEq(logs[0].topics[0], keccak256("Transfer(address,address,uint256)"), "event");
        vm.assertEq(logs[0].topics[1], bytes32(uint256(uint160(from))), "from");
        vm.assertEq(logs[0].topics[2], bytes32(uint256(uint160(to))), "to");
        vm.assertEq(logs[0].data, abi.encode(amount), "amount");
    }

    function _isERC20Selector(bytes4 s) private pure returns (bool) {
        return s == 0x06fdde03 || s == 0x095ea7b3 || s == 0x18160ddd || s == 0x23b872dd || s == 0x313ce567
            || s == 0x70a08231 || s == 0x95d89b41 || s == 0xa9059cbb || s == 0xdd62ed3e;
    }
}
