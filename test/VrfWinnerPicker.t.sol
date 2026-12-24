// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {TestFhevm} from "@fhevm/forge/TestFhevm.sol";
import {FHE, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {TontineCircle} from "../src/TontineCircle.sol";
import {VrfWinnerPicker, IVRFCoordinatorV2} from "../src/VrfWinnerPicker.sol";
import {Mock7984, MockVRFCoordinator} from "./mocks/Mocks.sol";
import {IERC7984} from "../src/IERC7984.sol";
import {LibFhevmCoprocessorConfig, CoprocessorConfig} from "@fhevm/forge/_host/shared/LibFhevmCoprocessorConfig.sol";
import {Plaintexts} from "@fhevm/forge/LibPlaintexts.sol";

/// @notice End-to-end tests for the two-phase VRF flow: settleRound requests
///         randomness, the coordinator fulfills, receiveWinner pays out —
///         exactly how the production Chainlink VRF path behaves.
contract VrfWinnerPickerTest is TestFhevm {
    Mock7984 asset;
    MockVRFCoordinator coordinator;
    VrfWinnerPicker picker;
    TontineCircle circle;

    uint64 constant AMOUNT = 20e6;
    uint256 constant N = 3;
    uint256 constant PERIOD = 7 days;
    uint256 constant POT = AMOUNT * N;

    Account[N] memberAccounts;
    address[] members;

    function setUp() public override {
        super.setUp();

        // Coprocessor config untuk test contract (FHE.toBytes32 dkk. dari test
        // membaca config PEMANGGIL; tanpa ini ACL = 0x0 → call ke address nol).
        (bool ok, bytes memory ret) = address(fhevm).staticcall(
            abi.encodeWithSignature("resolveStack(address)", address(0)));
        require(ok, "resolveStack failed");
        (address acl, address exec, address kmsV, address iv, , , ) =
            abi.decode(ret, (address, address, address, address, address, bool, bool));
        LibFhevmCoprocessorConfig.setCoprocessor(
            CoprocessorConfig({ACLAddress: acl, CoprocessorAddress: exec, KMSVerifierAddress: kmsV}));

        asset = new Mock7984();
        asset.setPotFallback(POT);
        coordinator = new MockVRFCoordinator();

        // Deployment order mirrors production: coordinator → adapter →
        // circle(adapter) → adapter.setCircle(circle).
        picker = new VrfWinnerPicker(
            IVRFCoordinatorV2(address(coordinator)),
            bytes32(uint256(1)), // keyHash (mock ignores it)
            1, // subscription id
            300_000 // callback gas limit
        );

        circle = new TontineCircle(IERC7984(address(asset)), AMOUNT, PERIOD, N, picker);
        picker.setCircle(circle);

        for (uint256 i = 0; i < N; i++) {
            memberAccounts[i] = makeAccount(string.concat("vrf", vm.toString(i)));
            members.push(memberAccounts[i].addr);
            asset.mint(memberAccounts[i].addr, AMOUNT * N);
            vm.prank(members[i]);
            asset.approveOperator(address(circle));
        }
        for (uint256 i = 0; i < N; i++) {
            vm.prank(members[i]);
            circle.join();
        }
    }


    function _depositAs(uint256 i) internal {
        (externalEuint64 enc, bytes memory proof) = encryptUint64(AMOUNT, address(circle), memberAccounts[i].addr);
        asset.registerClear(externalEuint64.unwrap(enc), AMOUNT);
        vm.prank(members[i]);
        circle.deposit(enc, proof);
    }

    function _payAllRound(uint256 round) internal {
        for (uint256 i = 0; i < members.length; i++) {
            _depositAs(i);
        }
        _verifyAllRound(round);
        circle.settleRound(round);
    }

    function _verifyAllRound(uint256 round) internal {
        for (uint256 i = 0; i < members.length; i++) {
            _verifyOne(round, members[i]);
        }
    }

    function _verifyOne(uint256 round, address member) internal {
        if (!circle.hasPendingVerification(round, member)) return;
        bytes32[] memory handles = new bytes32[](1);
        handles[0] = FHE.toBytes32(circle.pendingExactOf(round, member));
        (Plaintexts memory pt, bytes memory decryptionProof) = decryptPublicWithSignatures(handles);
        circle.fulfillVerification(round, member, pt.abiEncoded(), decryptionProof);
    }

    // ------------------------------------------------------------- request

    function test_requestOnlyByCircle() public {
        _payAllRound(1);
        // A random address cannot trigger VRF requests through the adapter.
        vm.expectRevert(VrfWinnerPicker.OnlyCircle.selector);
        picker.requestWinner(1, members);
    }

    function test_settleRequestsRandomnessAndMarksPending() public {
        _payAllRound(1);
        assertTrue(circle.winnerPending(1));
        assertEq(circle.winnerOf(1), address(0));
        assertEq(circle.pendingCandidates().length, N);
        assertEq(coordinator.nonce(), 1);
        assertEq(picker.roundOf(1), 1);
    }

    function test_settleWhilePendingReverts() public {
        _payAllRound(1);
        vm.expectRevert(TontineCircle.SettlementPending.selector);
        circle.settleRound(2);
    }

    // -------------------------------------------------------------- fulfill

    function test_fulfillOnlyByCoordinator() public {
        _payAllRound(1);
        Account memory attacker = makeAccount("attacker");
        vm.prank(attacker.addr);
        vm.expectRevert(VrfWinnerPicker.OnlyCoordinator.selector);
        picker.rawFulfillRandomWords(1, new uint256[](1));
    }

    function test_unknownRequestReverts() public {
        _payAllRound(1);
        uint256[] memory words = new uint256[](1);
        words[0] = 42;
        vm.expectRevert(VrfWinnerPicker.UnknownRequest.selector);
        coordinator.fulfill(999, 42);
    }

    function test_fulfillPaysTheWinner() public {
        _payAllRound(1);
        // Winner = candidates[word % 3]. Word 0 → candidates[0].
        coordinator.fulfill(1, 0);

        assertFalse(circle.winnerPending(1));
        address winner = circle.winnerOf(1);
        assertTrue(winner != address(0));
        assertEq(asset.lastTransferTo(), winner);

        // Decrypt the payout: full pot.
        uint256 wIdx;
        for (uint256 i = 0; i < N; i++) {
            if (members[i] == winner) wIdx = i;
        }
        uint64 clear = decrypt(euint64.wrap(asset.lastTransferHandle()), address(circle), memberAccounts[wIdx].key);
        assertEq(uint256(clear), POT);
    }

    function test_hugeRandomWordClampsModulo() public {
        _payAllRound(1);
        // Raw VRF words are full 256-bit values; the circle must clamp.
        uint256 hugeWord = type(uint256).max;
        coordinator.fulfill(1, hugeWord);
        address winner = circle.winnerOf(1);
        assertTrue(winner != address(0));
        assertEq(asset.lastTransferTo(), winner);
    }

    function test_fullCircleThroughVrf() public {
        for (uint256 round = 1; round <= N; round++) {
            _payAllRound(round);
            assertTrue(circle.winnerPending(round));
            coordinator.fulfill(round, (round * 7919 + 13) % type(uint256).max);
            assertFalse(circle.winnerPending(round));
            assertTrue(circle.winnerOf(round) != address(0));

            // No member can win twice.
            for (uint256 r = 1; r < round; r++) {
                assertTrue(circle.winnerOf(r) != circle.winnerOf(round));
            }
        }
        assertTrue(circle.settled());

        // Every deposit paid out.
        assertEq(asset.clearCredit(address(circle)), POT * N);
        assertEq(asset.clearDebit(address(circle)), POT * N);
    }
}
