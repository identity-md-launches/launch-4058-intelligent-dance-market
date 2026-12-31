// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IDMToken} from "../src/IDMToken.sol";

// Only the Foundry cheatcodes used by this suite.
interface Vm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function expectEmit(address emitter) external;
    function expectRevert(bytes calldata reason) external;
    function prank(address sender) external;
}

contract IDMTokenTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 private constant SUPPLY = 1e27;
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant DISTRIBUTOR = address(0xD157);
    address private constant POOL_MANAGER = address(0x9001);

    IDMToken private token;

    function setUp() public {
        token = new IDMToken();
    }

    function testMetadataAndInitialBalances() public view {
        assert(keccak256(bytes(token.name())) == keccak256("Intelligent Dance Market"));
        assert(keccak256(bytes(token.symbol())) == keccak256("IDM"));
        assert(token.decimals() == 18);
        assert(token.totalSupply() == SUPPLY);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(address(token)) == 0);
    }

    function testCreate2MintsOnceToDeployingContract() public {
        vm.recordLogs();
        IDMToken deployed = new IDMToken{salt: keccak256("IDM")}();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assert(logs.length == 1);
        assert(logs[0].emitter == address(deployed));
        assert(logs[0].topics.length == 3);
        assert(logs[0].topics[0] == IERC20.Transfer.selector);
        assert(logs[0].topics[1] == bytes32(0));
        assert(logs[0].topics[2] == bytes32(uint256(uint160(address(this)))));
        assert(abi.decode(logs[0].data, (uint256)) == SUPPLY);
        assert(deployed.balanceOf(address(this)) == SUPPLY);
        assert(deployed.totalSupply() == SUPPLY);
    }

    function testLaunchTransfersAndRoundTripArriveInFull() public {
        uint256 share = SUPPLY / 10;
        assert(token.transfer(DISTRIBUTOR, share));
        assert(token.transfer(POOL_MANAGER, 8 * share));
        assert(token.transfer(BOB, share));
        assert(token.balanceOf(address(this)) == 0);
        assert(token.balanceOf(DISTRIBUTOR) == share);
        assert(token.balanceOf(POOL_MANAGER) == 8 * share);
        assert(token.balanceOf(BOB) == share);

        vm.prank(DISTRIBUTOR);
        assert(token.transfer(ALICE, share));
        assert(token.balanceOf(DISTRIBUTOR) == 0);
        assert(token.balanceOf(ALICE) == share);

        uint256 trade = 3e18 + 1;
        vm.prank(POOL_MANAGER);
        assert(token.transfer(ALICE, trade));
        assert(token.balanceOf(ALICE) == share + trade);
        vm.prank(ALICE);
        assert(token.transfer(POOL_MANAGER, trade));
        assert(token.balanceOf(ALICE) == share);
        assert(token.balanceOf(POOL_MANAGER) == 8 * share);
        assert(token.totalSupply() == SUPPLY);
    }

    function testZeroAndSelfTransfersPreserveBalances() public {
        vm.expectEmit(address(token));
        emit IERC20.Transfer(ALICE, BOB, 0);
        vm.prank(ALICE);
        assert(token.transfer(BOB, 0));
        assert(token.transfer(address(this), SUPPLY));
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(BOB) == 0);
    }

    function testSpenderCanOnlyUseRemainingAllowance() public {
        vm.expectEmit(address(token));
        emit IERC20.Approval(address(this), ALICE, 100);
        assert(token.approve(ALICE, 100));

        vm.expectEmit(address(token));
        emit IERC20.Transfer(address(this), BOB, 70);
        vm.prank(ALICE);
        assert(token.transferFrom(address(this), BOB, 70));
        assert(token.allowance(address(this), ALICE) == 30);

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, ALICE, 30, 31));
        vm.prank(ALICE);
        token.transferFrom(address(this), BOB, 31);
        assert(token.allowance(address(this), ALICE) == 30);
        assert(token.balanceOf(BOB) == 70);
        assert(token.balanceOf(address(this)) == SUPPLY - 70);
    }

    function testUnlimitedAllowanceCanBeRevoked() public {
        assert(token.approve(ALICE, type(uint256).max));
        vm.prank(ALICE);
        assert(token.transferFrom(address(this), BOB, 1));
        assert(token.allowance(address(this), ALICE) == type(uint256).max);
        assert(token.approve(ALICE, 0));

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, ALICE, 0, 1));
        vm.prank(ALICE);
        token.transferFrom(address(this), BOB, 1);
        assert(token.balanceOf(BOB) == 1);
    }

    function testInsufficientBalanceRollsBackAllowance() public {
        assert(token.approve(ALICE, SUPPLY + 1));
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, SUPPLY + 1)
        );
        vm.prank(ALICE);
        token.transferFrom(address(this), BOB, SUPPLY + 1);
        assert(token.allowance(address(this), ALICE) == SUPPLY + 1);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(BOB) == 0);
    }

    function testZeroRecipientAndSpenderRevert() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 1);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.totalSupply() == SUPPLY);
    }

    function testDeployerCannotMintOrTakeBackTokens() public {
        assert(token.transfer(ALICE, SUPPLY));
        (bool minted,) = address(token).call(abi.encodeWithSignature("mint(address,uint256)", address(this), 1));
        assert(!minted);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(this), 0, 1));
        token.transferFrom(ALICE, address(this), 1);
        assert(token.balanceOf(ALICE) == SUPPLY);
        assert(token.balanceOf(address(this)) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzzTransfersConserveSupply(uint256 amountSeed, uint256 spendSeed) public {
        uint256 amount = amountSeed % (SUPPLY + 1);
        uint256 spend = spendSeed % (amount + 1);
        assert(token.transfer(ALICE, amount));
        vm.prank(ALICE);
        assert(token.approve(BOB, amount));
        vm.prank(BOB);
        assert(token.transferFrom(ALICE, BOB, spend));

        assert(token.balanceOf(address(this)) == SUPPLY - amount);
        assert(token.balanceOf(ALICE) == amount - spend);
        assert(token.balanceOf(BOB) == spend);
        assert(token.allowance(ALICE, BOB) == amount - spend);
        assert(token.totalSupply() == SUPPLY);
    }
}
