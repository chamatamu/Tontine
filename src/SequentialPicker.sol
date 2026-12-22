// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {TontineCircle, IWinnerPicker} from "./TontineCircle.sol";

/// @title SequentialPicker
/// @notice Deterministic two-phase winner picker for TESTNET DEMOS: rotates
///         through eligible candidates in join order. Same handshake as the
///         Chainlink VRF adapter (`requestWinner` -> `receiveWinner`), so the
///         circle code is identical in both paths.
/// @dev Two-phase because `TontineCircle.settleRound` is nonReentrant:
///      `requestWinner` stores the request; ANYONE then calls `fulfillWinner`
///      (separate tx) which completes settlement. `nextWinnerIndex` rotates —
///      fair share order, no randomness, no trust: the circle clamps the index
///      and only accepts `winnerOf[round]` among eligible candidates.
contract SequentialPicker is IWinnerPicker {
    TontineCircle public circle;
    address private immutable _deployer;
    bool private _circleSet;

    mapping(uint256 requestId => uint256 round) public roundOf;
    uint256 public nextWinnerIndex;

    error OnlyCircle();
    error CircleNotSet();
    error AlreadySet();
    error OnlyDeployer();
    error UnknownRequest();

    event WinnerRequested(uint256 indexed round, uint256 indexed requestId);
    event CircleBound(TontineCircle indexed circle);

    constructor() {
        _deployer = msg.sender;
    }

    function setCircle(TontineCircle circle_) external {
        if (msg.sender != _deployer) revert OnlyDeployer();
        if (_circleSet) revert AlreadySet();
        _circleSet = true;
        circle = circle_;
        emit CircleBound(circle_);
    }

    function requestWinner(uint256 round, address[] calldata candidates)
        external
        returns (uint256 requestId)
    {
        if (msg.sender != address(circle)) revert OnlyCircle();
        requestId = uint256(keccak256(abi.encodePacked(round, candidates, nextWinnerIndex)));
        roundOf[requestId] = round;
        emit WinnerRequested(round, requestId);
    }

    /// @notice Completes a pending settlement. Permissionless — the circle
    ///         validates the result (clamp + eligibility), so this is safe.
    function fulfillWinner(uint256 round) external {
        if (address(circle) == address(0)) revert CircleNotSet();
        if (circle.winnerPending(round) == false) revert UnknownRequest();
        uint256 idx = nextWinnerIndex++;
        circle.receiveWinner(round, idx);
    }
}
