// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {TestFhevm} from "@fhevm/forge/TestFhevm.sol";
import {Plaintexts} from "@fhevm/forge/LibPlaintexts.sol";
import {FHE, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {TontineCircle} from "../src/TontineCircle.sol";
import {Mock7984, SequentialPicker} from "./mocks/Mocks.sol";
import {IERC7984} from "../src/IERC7984.sol";
import {IWinnerPicker} from "../src/TontineCircle.sol";
import {LibFhevmCoprocessorConfig, CoprocessorConfig} from "@fhevm/forge/_host/shared/LibFhevmCoprocessorConfig.sol";

contract TontineTest is TestFhevm {
    Mock7984 asset;
    SequentialPicker picker;
    TontineCircle circle;

    uint64 constant AMOUNT = 20e6; // $20 (6 decimals, USDC-style)
    uint256 constant N = 5;
    uint256 constant PERIOD = 7 days;
    uint256 constant POT = AMOUNT * N;

    Account[N] memberAccounts;
    address[] members;

    function setUp() public override {
        super.setUp();

        // FHE config untuk TEST CONTRACT: FHE.toBytes32/checkSignatures yang dipanggil dari test
        // membaca CoprocessorConfig dari storage PEMANGGIL (ACL = 0x0 tanpa ini -> "call to
        // non-contract 0x0"). Arahkan ke stack cleartext lokal yang dipakai suite ini.
        (bool ok, bytes memory ret) = address(fhevm).staticcall(
            abi.encodeWithSignature("resolveStack(address)", address(0)));
        require(ok, "resolveStack failed");
        (address acl, address exec, address kmsV, address iv, , , ) =
            abi.decode(ret, (address, address, address, address, address, bool, bool));
        LibFhevmCoprocessorConfig.setCoprocessor(
            CoprocessorConfig({ACLAddress: acl, CoprocessorAddress: exec, KMSVerifierAddress: kmsV}));

        asset = new Mock7984();
        asset.setPotFallback(POT);
        picker = new SequentialPicker();
        circle = new TontineCircle(IERC7984(address(asset)), AMOUNT, PERIOD, N, picker);
        picker.setCircle(circle);

        for (uint256 i = 0; i < N; i++) {
            memberAccounts[i] = makeAccount(string.concat("member", vm.toString(i)));
            members.push(memberAccounts[i].addr);

            asset.mint(memberAccounts[i].addr, AMOUNT * N);
            vm.prank(memberAccounts[i].addr);
            asset.approveOperator(address(circle));
        }
    }

    // ------------------------------------------------------------ helpers

    function _joinAll() internal {
        for (uint256 i = 0; i < N; i++) {
            vm.prank(members[i]);
            circle.join();
        }
        assertEq(circle.memberList().length, N);
        assertTrue(circle.startTimestamp() != 0);
    }

    function _depositAs(uint256 i) internal {
        (externalEuint64 enc, bytes memory proof) = encryptUint64(AMOUNT, address(circle), memberAccounts[i].addr);
        asset.registerClear(externalEuint64.unwrap(enc), AMOUNT);
        vm.prank(members[i]);
        circle.deposit(enc, proof);
    }

    function _depositAllRound(uint256 round) internal {
        for (uint256 i = 0; i < N; i++) {
            _depositAs(i);
            assertTrue(circle.paid(round, members[i]));
        }
    }

    /// @dev Relay every outstanding KMS verification for `round`: build the
    ///      decryption proof with the forge-fhevm cleartext stack and call
    ///      fulfillVerification — exactly what a relayer does on a live chain.
    function _verifyAllRound(uint256 round) internal {
        for (uint256 i = 0; i < N; i++) {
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

    function _runFullCircle() internal {
        _joinAll();
        for (uint256 round = 1; round <= N; round++) {
            _depositAllRound(round);
            _verifyAllRound(round);
            circle.settleRound(round);
            picker.fulfillWinner(round);
        }
    }

    // ------------------------------------------------------------ creation

    function test_circleConfigIsImmutable() public view {
        assertEq(address(circle.asset()), address(asset));
        assertEq(circle.perPeriodAmount(), AMOUNT);
        assertEq(circle.periodLength(), PERIOD);
        assertEq(circle.memberCount(), N);
        assertEq(circle.roundsTotal(), N);
    }

    function test_joinFillsMemberSlotsAndStartsCircle() public {
        _joinAll();
        assertEq(circle.memberList().length, N);
        assertEq(circle.startTimestamp(), block.timestamp);
        assertEq(circle.roundDeadline(1), block.timestamp + PERIOD);
    }

    function test_joinRevertsWhenFull() public {
        _joinAll();
        Account memory extra = makeAccount("extra");
        vm.prank(extra.addr);
        vm.expectRevert(TontineCircle.CircleFull.selector);
        circle.join();
    }

    function test_joinRevertsForDuplicate() public {
        vm.prank(members[0]);
        circle.join();
        vm.prank(members[0]);
        vm.expectRevert(TontineCircle.AlreadyDeposited.selector);
        circle.join();
    }

    // ------------------------------------------------------------ deposits

    function test_depositRequiresMembership() public {
        _joinAll();
        Account memory outsider = makeAccount("outsider");
        (externalEuint64 enc, bytes memory proof) = encryptUint64(AMOUNT, address(circle), outsider.addr);
        vm.prank(outsider.addr);
        vm.expectRevert(TontineCircle.NotMember.selector);
        circle.deposit(enc, proof);
    }

    function test_depositRejectsDuplicates() public {
        _joinAll();
        _depositAs(0);
        (externalEuint64 enc, bytes memory proof) = encryptUint64(AMOUNT, address(circle), memberAccounts[0].addr);
        vm.prank(members[0]);
        vm.expectRevert(TontineCircle.AlreadyDeposited.selector);
        circle.deposit(enc, proof);
    }

    // ------------------------------------------------------------ settle

    function test_settleBeforeDepositsAndDeadlineReverts() public {
        _joinAll();
        vm.expectRevert(TontineCircle.RoundNotResolved.selector);
        circle.settleRound(1);
    }

    function test_kickHappensAfterDeadlineOnly() public {
        _joinAll();
        _depositAs(0);
        _depositAs(1);
        _verifyAllRound(1);
        // Before deadline: cannot resolve, nobody kicked yet.
        vm.expectRevert(TontineCircle.RoundNotResolved.selector);
        circle.settleRound(1);
        assertFalse(circle.kicked(members[2]));

        // After deadline: settle kicks the 3 unpaid members, pays member 0.
        vm.warp(circle.roundDeadline(1) + 1);
        _verifyAllRound(1);
        circle.settleRound(1);
        picker.fulfillWinner(1);
        assertTrue(circle.kicked(members[2]));
        assertTrue(circle.kicked(members[3]));
        assertTrue(circle.kicked(members[4]));
        assertEq(circle.winnerOf(1), members[0]);
    }

    function test_settleTwiceReverts() public {
        _joinAll();
        _depositAllRound(1);
        _verifyAllRound(1);
        circle.settleRound(1);
        picker.fulfillWinner(1);
        vm.expectRevert(TontineCircle.AlreadySettled.selector);
        circle.settleRound(1);
    }

    function test_kickedMemberCannotDeposit() public {
        _joinAll();
        _depositAs(0);
        vm.warp(circle.roundDeadline(1) + 1);
        _verifyAllRound(1);
        circle.settleRound(1); // kicks members 1..4, pays member 0

        (externalEuint64 enc, bytes memory proof) = encryptUint64(AMOUNT, address(circle), memberAccounts[1].addr);
        asset.registerClear(externalEuint64.unwrap(enc), AMOUNT);
        vm.prank(members[1]);
        vm.expectRevert(TontineCircle.Kicked.selector);
        circle.deposit(enc, proof);
    }

    function test_badRoundReverts() public {
        _joinAll();
        vm.expectRevert(TontineCircle.BadRound.selector);
        circle.settleRound(0);
        vm.expectRevert(TontineCircle.BadRound.selector);
        circle.settleRound(N + 1);
    }

    // ------------------------------------------------------------ full lifecycle

    function test_fullCircle_sequentialWinners() public {
        _runFullCircle();

        // Every member won exactly once (order scrambled by eligible-indexing).
        bool[N] memory won;
        for (uint256 round = 1; round <= N; round++) {
            address w = circle.winnerOf(round);
            assertTrue(w != address(0));
            bool found = false;
            for (uint256 i = 0; i < N; i++) {
                if (w == members[i]) {
                    assertFalse(found);
                    assertFalse(won[i]);
                    won[i] = true;
                    found = true;
                }
            }
            assertTrue(found);
        }
        for (uint256 i = 0; i < N; i++) assertTrue(won[i]);
        assertTrue(circle.settled());
    }

    function test_fullCircle_potPayoutCorrectPerRound() public {
        _joinAll();
        for (uint256 round = 1; round <= N; round++) {
            _depositAllRound(round);
            _verifyAllRound(round);
            circle.settleRound(round);
            picker.fulfillWinner(round);

            // The payout went to the recorded winner (order is scrambled by
            // eligible-indexing — asserted fully in the winners test above).
            address w = circle.winnerOf(round);
            assertEq(asset.lastTransferTo(), w);

            // Find that winner's key and decrypt their payout: exactly POT.
            for (uint256 i = 0; i < N; i++) {
                if (members[i] == w) {
                    uint64 clear =
                        decrypt(euint64.wrap(asset.lastTransferHandle()), address(circle), memberAccounts[i].key);
                    assertEq(uint256(clear), POT);
                }
            }
        }
    }

    function test_fullCircle_contributionsDebited() public {
        _runFullCircle();
        for (uint256 i = 0; i < N; i++) {
            assertEq(asset.clearDebit(members[i]), uint256(AMOUNT) * N);
        }
        // Everything received was paid out to winners.
        assertEq(asset.clearCredit(address(circle)), uint256(AMOUNT) * N * N);
        assertEq(asset.clearDebit(address(circle)), uint256(AMOUNT) * N * N);
    }
}
