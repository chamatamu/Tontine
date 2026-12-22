// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {Test} from "forge-std/Test.sol";
import {FHE, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {IWinnerPicker} from "../../src/TontineCircle.sol";
import {IERC7984} from "../../src/IERC7984.sol";

/// @dev Deterministic pick for tests: round r -> eligible[r-1].
contract SequentialPicker is IWinnerPicker {
    function pickWinner(uint256 round, address[] calldata eligible) external pure returns (uint256) {
        // Clamp: eligible shrinks every round (winners are removed).
        uint256 idx = round - 1;
        return idx < eligible.length ? idx : eligible.length - 1;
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

/// @dev Pseudo-random pick seeded per round — used by fuzz tests to prove the
///      circle is safe under ANY winner order, not just sequential.
contract ShufflingPicker is IWinnerPicker {
    function pickWinner(uint256 round, address[] calldata eligible) external pure returns (uint256) {
        uint256 h = uint256(keccak256(abi.encodePacked(round, eligible.length)));
        return h % eligible.length;
    }
}
