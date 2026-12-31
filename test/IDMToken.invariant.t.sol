// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IDMToken} from "../src/IDMToken.sol";
import {Cheats} from "./utils/Cheats.sol";

/// @notice Drives the token with random holders, spenders and amounts, and keeps its own ledger of
///         what every account should hold and may spend.
/// @dev Every account that can ever receive tokens is in `actors`. A call that should fail must fail
///      with the exact error. Any surprise is written to `fault`, because the invariant runner
///      discards a handler call that reverts and an assertion here would be lost with it.
contract IDMTokenHandler is Cheats {
    uint256 public constant SUPPLY = 1_000_000_000 ether;

    IDMToken public immutable token;
    address[] public actors;
    mapping(address => uint256) public held;
    mapping(address => mapping(address => uint256)) public allowed;

    uint256 public accepted;
    uint256 public refused;
    string public fault;

    constructor() {
        token = new IDMToken();
        actors.push(address(this)); // the deployer, holding everything
        actors.push(address(token)); // tokens sent here have no way out
        actors.push(address(0xA11CE));
        actors.push(address(0xB0B));
        actors.push(address(0xCA201));
        held[address(this)] = SUPPLY;
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        address from = _sender(fromSeed);
        address to = _actor(toSeed);
        uint256 amount = _bound(amountSeed, 0, held[from]);
        held[from] -= amount;
        held[to] += amount;
        _accept(from, abi.encodeCall(token.transfer, (to, amount)), "transfer");
    }

    function transferTooMuch(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        address from = _sender(fromSeed);
        uint256 amount = _bound(amountSeed, held[from] + 1, type(uint256).max);
        _refuse(
            from,
            abi.encodeCall(token.transfer, (_actor(toSeed), amount)),
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, held[from], amount),
            "transferTooMuch"
        );
    }

    function transferToZero(uint256 fromSeed, uint256 amount) external {
        _refuse(
            _sender(fromSeed),
            abi.encodeCall(token.transfer, (address(0), amount)),
            abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)),
            "transferToZero"
        );
    }

    /// @dev Four kinds of amount, so spends meet none, small, any and unlimited allowances.
    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount, uint256 kind) external {
        address owner = _sender(ownerSeed);
        address spender = _sender(spenderSeed);
        if (kind % 4 == 0) amount = 0;
        else if (kind % 4 == 1) amount = _bound(amount, 0, SUPPLY);
        else if (kind % 4 == 2) amount = type(uint256).max;
        allowed[owner][spender] = amount;
        _accept(owner, abi.encodeCall(token.approve, (spender, amount)), "approve");
    }

    function transferFrom(uint256 spenderSeed, uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        address spender = _sender(spenderSeed);
        address from = _sender(fromSeed);
        address to = _actor(toSeed);
        uint256 limit = allowed[from][spender];
        uint256 amount = _bound(amountSeed, 0, limit < held[from] ? limit : held[from]);
        if (limit != type(uint256).max) allowed[from][spender] = limit - amount;
        held[from] -= amount;
        held[to] += amount;
        _accept(spender, abi.encodeCall(token.transferFrom, (from, to, amount)), "transferFrom");
    }

    /// @dev Asks for more than the allowance or, where the allowance is larger, than the balance.
    function transferFromTooMuch(uint256 spenderSeed, uint256 fromSeed, uint256 toSeed, uint256 amountSeed) external {
        address spender = _sender(spenderSeed);
        address from = _sender(fromSeed);
        uint256 limit = allowed[from][spender];
        uint256 amount;
        bytes memory reason;
        if (limit > held[from]) {
            amount = _bound(amountSeed, held[from] + 1, limit);
            reason = abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, held[from], amount);
        } else {
            amount = _bound(amountSeed, limit + 1, type(uint256).max);
            reason = abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, limit, amount);
        }
        _refuse(
            spender, abi.encodeCall(token.transferFrom, (from, _actor(toSeed), amount)), reason, "transferFromTooMuch"
        );
    }

    /// @dev The supply has no way to grow or shrink, for the deployer or anyone else.
    function mintOrBurn(uint256 callerSeed, uint256 toSeed, uint256 amount, uint256 kind) external {
        address to = _actor(toSeed);
        bytes memory data;
        if (kind % 3 == 0) data = abi.encodeWithSignature("mint(address,uint256)", to, amount);
        else if (kind % 3 == 1) data = abi.encodeWithSignature("burnFrom(address,uint256)", to, amount);
        else data = abi.encodeWithSignature("burn(uint256)", amount);
        _refuse(_sender(callerSeed), data, "", "mintOrBurn");
    }

    function _accept(address from, bytes memory data, string memory action) private {
        vm.prank(from);
        (bool ok, bytes memory returned) = address(token).call(data);
        if (!ok || keccak256(returned) != keccak256(abi.encode(true))) {
            _fault(action, "valid call did not return true");
        }
        ++accepted;
    }

    function _refuse(address from, bytes memory data, bytes memory reason, string memory action) private {
        vm.prank(from);
        (bool ok, bytes memory returned) = address(token).call(data);
        if (ok) _fault(action, "invalid call succeeded");
        else if (keccak256(returned) != keccak256(reason)) _fault(action, "refused with the wrong error");
        ++refused;
    }

    function _fault(string memory action, string memory what) private {
        if (bytes(fault).length == 0) fault = string.concat(action, ": ", what);
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[seed % actors.length];
    }

    /// @dev Anyone but the token contract, which never sends a transaction.
    function _sender(uint256 seed) private view returns (address actor) {
        actor = _actor(seed);
        if (actor == address(token)) actor = address(this);
    }
}

/// @notice What must hold after any sequence of transfers, approvals and refused calls.
contract IDMTokenInvariantTest is Cheats {
    IDMTokenHandler private handler;
    IDMToken private token;

    function setUp() public {
        handler = new IDMTokenHandler();
        token = handler.token();
    }

    /// @dev Read by forge: only the handler is called, so its ledger sees every change.
    function targetContracts() public view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 128
    function invariant_supplyIsFixedAndFullyHeld() public view {
        uint256 sum;
        for (uint256 i; i < handler.actorCount(); ++i) {
            sum += token.balanceOf(handler.actors(i));
        }
        vm.assertEq(token.totalSupply(), 1_000_000_000 ether, "the supply changed");
        vm.assertEq(sum, 1_000_000_000 ether, "the holders' balances do not add up to the supply");
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 128
    function invariant_balancesAndAllowancesMatchTheLedger() public view {
        uint256 count = handler.actorCount();
        for (uint256 i; i < count; ++i) {
            address owner = handler.actors(i);
            vm.assertEq(token.balanceOf(owner), handler.held(owner), vm.toString(owner));
            for (uint256 j; j < count; ++j) {
                address spender = handler.actors(j);
                vm.assertEq(token.allowance(owner, spender), handler.allowed(owner, spender), "allowance");
            }
        }
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 128
    function invariant_validCallsSucceedAndInvalidCallsAreRefused() public view {
        vm.assertEq(handler.fault(), "", "unexpected outcome");
    }

    /// @dev Every handler action reaches the token and does what its name says, so the invariants
    ///      above are not holding over calls that never landed.
    function testHandlerActionsAllLand() public {
        // Actors: 0 deployer, 1 token, 2 Alice, 3 Bob, 4 Carol.
        handler.transfer(0, 2, 100);
        handler.transfer(2, 1, 1);
        handler.approve(2, 3, 60, 1);
        handler.transferFrom(3, 2, 4, 25);
        vm.assertEq(handler.accepted(), 4, "accepted calls");
        handler.transferTooMuch(2, 3, 75);
        handler.transferToZero(2, 1);
        handler.transferFromTooMuch(3, 2, 3, 36); // beyond the allowance
        handler.approve(2, 3, 0, 2);
        handler.transferFromTooMuch(3, 2, 3, 75); // unlimited allowance, beyond the balance
        for (uint256 kind; kind < 3; ++kind) {
            handler.mintOrBurn(0, 2, 1, kind);
        }
        vm.assertEq(handler.refused(), 7, "refused calls");
        vm.assertEq(token.balanceOf(address(token)), 1, "token contract");
        vm.assertEq(token.balanceOf(address(0xA11CE)), 74, "Alice");
        vm.assertEq(token.balanceOf(address(0xB0B)), 0, "Bob");
        vm.assertEq(token.balanceOf(address(0xCA201)), 25, "Carol");
        invariant_supplyIsFixedAndFullyHeld();
        invariant_balancesAndAllowancesMatchTheLedger();
        invariant_validCallsSucceedAndInvalidCallsAreRefused();
    }
}
