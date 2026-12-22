// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {Test} from "forge-std/Test.sol";
import {FHE, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {TontineCircle, IWinnerPicker} from "../../src/TontineCircle.sol";
import {IERC7984} from "../../src/IERC7984.sol";
import {VrfWinnerPicker} from "../../src/VrfWinnerPicker.sol";

/// @dev Base for deterministic test pickers implementing the two-phase
///      request/fulfill handshake: requestWinner stores the candidate list,
///      the test then calls fulfillWinner to complete the round — the same
///      flow the VRF adapter follows with the coordinator.
abstract contract BaseTestPicker is IWinnerPicker {
    TontineCircle public circle;

    error OnlyCircle();
    error CircleNotSet();
    error AlreadySet();

    bool private _circleSet;

    function setCircle(TontineCircle circle_) external {
        if (_circleSet) revert AlreadySet();
        _circleSet = true;
        circle = circle_;
    }

    function requestWinner(uint256 round, address[] calldata candidates) external returns (uint256) {
        if (msg.sender != address(circle)) revert OnlyCircle();
        _lastRound = round;
        delete _lastCandidates;
        for (uint256 i = 0; i < candidates.length; i++) {
            _lastCandidates.push(candidates[i]);
        }
        return round;
    }

    /// @notice Test entry point: completes the pending round like a VRF
    ///         fulfillment would.
    function fulfillWinner(uint256 round) external {
        if (address(circle) == address(0)) revert CircleNotSet();
        circle.receiveWinner(round, _indexFor(round));
    }

    function _indexFor(uint256 round) internal view virtual returns (uint256);

    uint256 internal _lastRound;
    address[] internal _lastCandidates;
}

/// @dev Deterministic pick for tests: round r -> candidates[r-1] (clamped).
contract SequentialPicker is BaseTestPicker {
    function _indexFor(uint256 round) internal view override returns (uint256) {
        // Clamp: candidates shrink every round (winners are removed).
        uint256 idx = round - 1;
        return idx < _lastCandidates.length ? idx : _lastCandidates.length - 1;
    }
}

/// @dev Pseudo-random pick seeded per round — used by fuzz tests to prove the
///      circle is safe under ANY winner order, not just sequential.
contract ShufflingPicker is BaseTestPicker {
    function _indexFor(uint256 round) internal view override returns (uint256) {
        uint256 h = uint256(keccak256(abi.encodePacked(round, _lastCandidates.length)));
        return h % _lastCandidates.length;
    }
}

/// @dev Mock Chainlink VRFCoordinatorV2: records consumers, lets tests deliver
///      any random word via fulfill(), calling rawFulfillRandomWords exactly
///      like the real coordinator does.
contract MockVRFCoordinator {
    mapping(uint256 => address) public consumerOf;
    uint256 public nonce;

    error UnknownRequest();

    function requestRandomWords(bytes32, uint64, uint16, uint32, uint32) external returns (uint256) {
        consumerOf[++nonce] = msg.sender;
        return nonce;
    }

    /// Test helper: simulate the coordinator's fulfillment call.
    function fulfill(uint256 requestId, uint256 randomWord) external {
        address consumer = consumerOf[requestId];
        if (consumer == address(0)) revert UnknownRequest();
        uint256[] memory words = new uint256[](1);
        words[0] = randomWord;
        (bool ok,) = consumer.call(abi.encodeCall(VrfWinnerPicker.rawFulfillRandomWords, (requestId, words)));
        require(ok, "fulfill failed");
    }
}

/// @dev Mock confidential token recording confidential transfers. Balances are
///      tracked in the clear here — the real ERC-7984 hides them; for circle
///      logic tests we only need transfer semantics.
contract Mock7984 is IERC7984 {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => bool)) public operatorApproved;
    uint256 public totalMinted;

    error NotOperator();

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalMinted += amount;
    }

    function approveOperator(address spender) external {
        operatorApproved[msg.sender][spender] = true;
    }

    // Clear-side accounting mirrors what the real confidential token hides:
    // the harness asserts on these numbers, the chain only sees ciphertext.
    mapping(address => uint256) public clearDebit;
    mapping(address => uint256) public clearCredit;
    uint256 public lastDecryptedAmount;

    function confidentialTransferFrom(address from, address to, externalEuint64 encAmount, bytes calldata)
        external
        returns (bool)
    {
        if (!operatorApproved[from][msg.sender]) revert NotOperator();
        uint256 amt = _decryptedOf(encAmount);
        clearDebit[from] += amt;
        clearCredit[to] += amt;
        lastDecryptedAmount = amt;
        return true;
    }

    bytes32 public lastTransferHandle;
    address public lastTransferTo;

    // Handles created on-chain (FHE.asEuint64 inside the circle) cannot be
    // decrypted by the mock — the test sets the expected pot here instead.
    uint256 public potFallback;

    function setPotFallback(uint256 v) external {
        potFallback = v;
    }

    function confidentialTransfer(address to, externalEuint64 encAmount, bytes calldata) external returns (bool) {
        uint256 amt = _decryptedOf(encAmount);
        if (amt == 0 && potFallback != 0) amt = potFallback;
        clearDebit[msg.sender] += amt;
        clearCredit[to] += amt;
        lastDecryptedAmount = amt;
        lastTransferHandle = externalEuint64.unwrap(encAmount);
        lastTransferTo = to;
        return true;
    }

    /// @dev Test helper: pre-register a clear amount for an encrypted handle so
    ///      the mock can emulate what the KMS would decrypt.
    mapping(bytes32 => uint256) public clearAmountOf;

    function registerClear(bytes32 handle, uint256 amount) external {
        clearAmountOf[handle] = amount;
    }

    function _decryptedOf(externalEuint64 encAmount) internal view returns (uint256) {
        return clearAmountOf[externalEuint64.unwrap(encAmount)];
    }

    function approve(address, externalEuint64, bytes calldata) external pure returns (bool) {
        return true;
    }

    function publicTotalSupply() external view returns (uint256) {
        return totalMinted;
    }
}
