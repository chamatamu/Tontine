// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {TestFhevm} from "@fhevm/forge/TestFhevm.sol";
import {FHE, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {TontineCircle} from "../src/TontineCircle.sol";
import {Mock7984, SequentialPicker} from "./mocks/Mocks.sol";
import {IERC7984} from "../src/IERC7984.sol";

contract TontineTest is TestFhevm {
    Mock7984 asset;
    SequentialPicker picker;
    TontineCircle circle;

    uint64 constant AMOUNT = 20e6; // $20 (6 decimals, USDC-style)
    uint256 constant N = 5;
    uint256 constant PERIOD = 7 days;
    uint256 constant GRACE = 1 days;
    uint256 constant POT = AMOUNT * N;

    Account[N] memberAccounts;
    address[] members;

    function setUp() public override {
        super.setUp();

        asset = new Mock7984();
        asset.setPotFallback(POT);
        picker = new SequentialPicker();
        circle = new TontineCircle(IERC7984(address(asset)), AMOUNT, PERIOD, N, picker, GRACE);

        for (uint256 i = 0; i < N; i++) {
            memberAccounts[i] = makeAccount(string.concat("member", vm.toString(i)));
            members.push(memberAccounts[i].addr);

            // Fund every member with enough for the whole circle.
            asset.mint(memberAccounts[i].addr, AMOUNT * N);
            // Approve the circle as operator (unlimited handle).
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
    }

    function _depositAs(uint256 i) internal {
        (externalEuint64 enc, bytes memory proof) = encryptUint64(AMOUNT, address(circle), memberAccounts[i].addr);
        // Register the clear amount so the mock emulates KMS decryption.
        asset.registerClear(externalEuint64.unwrap(enc), AMOUNT);
        vm.prank(members[i]);
        circle.deposit(enc, proof);
    }

    function _depositAllRound(uint256 round) internal {
        for (uint256 i = 0; i < N; i++) {
            _depositAs(i);
            assertTrue(circle.paid(round, members[i]));
        }
        assertEq(circle.paidCount(round), N);
    }

    function _runFullCircle() internal {
        _joinAll();
        for (uint256 round = 1; round <= N; round++) {
            _depositAllRound(round);
            circle.settleRound(round);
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
        assertEq(circle.roundDeadline(1), block.timestamp + PERIOD + GRACE);
        assertEq(circle.currentRound(), 0); // round 1 is implicit until first settle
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

    function test_depositRecordsPaidCount() public {
        _joinAll();
        assertEq(circle.paidCount(1), 0);
        _depositAs(0);
        assertEq(circle.paidCount(1), 1);
        _depositAs(1);
        assertEq(circle.paidCount(1), 2);
    }

    // ------------------------------------------------------------ settle

    function test_settleRequiresFullRound() public {
        _joinAll();
        vm.expectRevert(TontineCircle.RoundNotFull.selector);
        circle.settleRound(1);
    }

    function test_settleTwiceReverts() public {
        _joinAll();
        _depositAllRound(1);
        circle.settleRound(1);
        vm.expectRevert(TontineCircle.AlreadySettled.selector);
        circle.settleRound(1);
    }

    // ------------------------------------------------------------ full lifecycle

    function test_fullCircle_sequentialWinners() public {
        _runFullCircle();

        // Every member won exactly once, in round order (sequential picker).
        for (uint256 i = 0; i < N; i++) {
            assertTrue(circle.hasWon(members[i]));
            assertEq(circle.winnerOf(i + 1), members[i]);
        }
        assertTrue(circle.settled());
        assertEq(circle.currentRound(), N);
    }

    function test_fullCircle_potTransferCorrectPerRound() public {
        _joinAll();
        for (uint256 round = 1; round <= N; round++) {
            _depositAllRound(round);
            circle.settleRound(round);

            // The pot went to this round's winner, and the payout handle
            // decrypts (for the winner) to exactly N x AMOUNT.
            assertEq(asset.lastTransferTo(), members[round - 1]);
            uint64 clear = decrypt(
                euint64.wrap(asset.lastTransferHandle()), address(circle), memberAccounts[round - 1].key
            );
            assertEq(uint256(clear), POT);
        }
    }

    function test_fullCircle_contributionsDebited() public {
        _runFullCircle();
        // Each member contributed exactly N x AMOUNT total.
        for (uint256 i = 0; i < N; i++) {
            assertEq(asset.clearDebit(members[i]), uint256(AMOUNT) * N);
        }
        // The contract kept nothing: everything received was paid out to winners.
        assertEq(asset.clearCredit(address(circle)), uint256(AMOUNT) * N * N);
        assertEq(asset.clearDebit(address(circle)), uint256(AMOUNT) * N * N);
    }
}
