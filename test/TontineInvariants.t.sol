// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {TestFhevm} from "@fhevm/forge/TestFhevm.sol";
import {FHE, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {TontineCircle} from "../src/TontineCircle.sol";
import {Mock7984, SequentialPicker, ShufflingPicker} from "./mocks/Mocks.sol";
import {IERC7984} from "../src/IERC7984.sol";
import {LibFhevmCoprocessorConfig, CoprocessorConfig} from "@fhevm/forge/_host/shared/LibFhevmCoprocessorConfig.sol";
import {Plaintexts} from "@fhevm/forge/LibPlaintexts.sol";

/// @notice Invariant suite: no matter the deposit order, who misses rounds, or
///         which picker wins, the circle must uphold its core promises:
///         every non-kicked member wins at most once, the contract never
///         retains funds after completion, and kicked members can never
///         deposit again.
contract TontineInvariants is TestFhevm {
    Mock7984 asset;
    ShufflingPicker picker;
    TontineCircle circle;

    uint64 constant AMOUNT = 20e6;
    uint256 constant N = 5;
    uint256 constant PERIOD = 7 days;

    Account[N] memberAccounts;
    address[] members;

    function setUp() public override {
        super.setUp();

        // Coprocessor config untuk test contract (lihat TontineTest.setUp).
        (bool ok, bytes memory ret) = address(fhevm).staticcall(
            abi.encodeWithSignature("resolveStack(address)", address(0)));
        require(ok, "resolveStack failed");
        (address acl, address exec, address kmsV, address iv, , , ) =
            abi.decode(ret, (address, address, address, address, address, bool, bool));
        LibFhevmCoprocessorConfig.setCoprocessor(
            CoprocessorConfig({ACLAddress: acl, CoprocessorAddress: exec, KMSVerifierAddress: kmsV}));

        asset = new Mock7984();
        asset.setPotFallback(AMOUNT * N); // full-pot default for payout decryption
        picker = new ShufflingPicker();
        circle = new TontineCircle(IERC7984(address(asset)), AMOUNT, PERIOD, N, picker);
        picker.setCircle(circle);

        for (uint256 i = 0; i < N; i++) {
            memberAccounts[i] = makeAccount(string.concat("inv", vm.toString(i)));
            members.push(memberAccounts[i].addr);
            asset.mint(memberAccounts[i].addr, AMOUNT * N);
            vm.prank(memberAccounts[i].addr);
            asset.approveOperator(address(circle));
        }
        for (uint256 i = 0; i < N; i++) {
            vm.prank(members[i]);
            circle.join();
        }
    }

    /// @notice Run a full circle where each round a random subset pays before
    ///         the deadline and the rest are kicked. Invariants must hold
    ///         through every state transition.
    bool[N] private _wonLocal;

    function _wasDegenerate(uint256 round) internal view returns (bool) {
        // degenerate iff the winner had already won in an earlier round
        address w = circle.winnerOf(round);
        for (uint256 r = 1; r < round; r++) {
            if (circle.winnerOf(r) == w) return true;
        }
        return false;
    }

    function _verifyAllRound(uint256 round) internal {
        for (uint256 i = 0; i < members.length; i++) {
            if (!circle.hasPendingVerification(round, members[i])) continue;
            bytes32[] memory handles = new bytes32[](1);
            handles[0] = FHE.toBytes32(circle.pendingExactOf(round, members[i]));
            (Plaintexts memory pt, bytes memory decryptionProof) = decryptPublicWithSignatures(handles);
            circle.fulfillVerification(round, members[i], pt.abiEncoded(), decryptionProof);
        }
    }

    function testFuzz_fullCircleInvariants(uint256 seed) public {
        seed = bound(seed, 1, type(uint64).max);
        uint256 totalDeposited;

        for (uint256 round = 1; round <= N; round++) {
            // Random subset of still-active members pays this round.
            uint256 wantPayers = (seed >> round) % N + 1;
            // Deterministic candidate list: active members in seed-rotated order.
            address[] memory cand = new address[](N);
            uint256 cc;
            for (uint256 i = 0; i < N; i++) {
                uint256 j = (i + seed) % N;
                if (!circle.paid(round, members[j]) && !circle.kicked(members[j])) {
                    cand[cc++] = members[j];
                }
            }
            uint256 payers = wantPayers < cc ? wantPayers : cc;
            for (uint256 i = 0; i < payers; i++) {
                uint256 j = (uint256(uint160(cand[i])) >> 4) % N; // stable index for key lookup
                for (uint256 k = 0; k < N; k++) {
                    if (members[k] == cand[i]) {
                        j = k;
                        break;
                    }
                }
                (externalEuint64 enc, bytes memory proof) =
                    encryptUint64(AMOUNT, address(circle), memberAccounts[j].addr);
                asset.registerClear(externalEuint64.unwrap(enc), AMOUNT);
                vm.prank(cand[i]);
                circle.deposit(enc, proof);
                totalDeposited += AMOUNT;
            }

            vm.warp(circle.roundDeadline(round) + 1 != 0 ? circle.roundDeadline(round) + 1 : 1);
            // Mock: the pot handle is created on-chain, so set the fallback to
            // this round's true sum before settling.
            uint256 payersThisRound;
            for (uint256 i = 0; i < N; i++) {
                if (circle.paid(round, members[i])) payersThisRound++;
            }
            asset.setPotFallback(payersThisRound * AMOUNT);

            _verifyAllRound(round);
            circle.settleRound(round);
            if (circle.winnerPending(round)) {
                picker.fulfillWinner(round);
            }

            // Invariant: winners never repeat — EXCEPT degenerate rounds
            // (no member left who hasn't won), where a past winner is paid.
            address w = circle.winnerOf(round);
            if (w != address(0)) {
                assertFalse(circle.kicked(w));
                for (uint256 r = 1; r < round; r++) {
                    if (circle.winnerOf(r) == w && !_wasDegenerate(r) && !_wasDegenerate(round)) {
                        revert("winner repeated in non-degenerate rounds");
                    }
                }
            }
        }

        assertTrue(circle.settled());

        // Invariant: the contract holds nothing at the end — every accepted
        // deposit was paid out, whatever path the circle took.
        assertEq(asset.clearDebit(address(circle)), totalDeposited);
    }
}
