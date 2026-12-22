// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {TontineCircle, IWinnerPicker} from "./TontineCircle.sol";

/// @dev Minimal interface matching Chainlink VRFCoordinatorV2's
///      requestRandomWords signature (Chainlink v2.0+, MIT). Deployers supply
///      the per-chain coordinator address; no addresses are hardcoded.
interface IVRFCoordinatorV2 {
    function requestRandomWords(
        bytes32 keyHash,
        uint64 subId,
        uint16 minimumRequestConfirmations,
        uint32 callbackGasLimit,
        uint32 numWords
    ) external returns (uint256 requestId);

    function createSubscription() external returns (uint64 subId);

    function addConsumer(uint64 subId, address consumer) external;
}

/// @title VrfWinnerPicker
/// @notice IWinnerPicker adapter backed by Chainlink VRF V2. The circle's
///         settleRound calls requestWinner; the adapter requests one random
///         word from the coordinator and relays the coordinator's fulfillment
///         (rawFulfillRandomWords, same entry point as VRFConsumerBaseV2) to
///         TontineCircle.receiveWinner, which clamps the word modulo the
///         candidate count.
/// @dev Setup (BSC testnet/mainnet): create a Chainlink subscription, fund it
///      with LINK, add this adapter as a consumer, then deploy with the
///      chain's coordinator address and a keyHash with enough confirmations
///      for the callback gas limit.
contract VrfWinnerPicker is IWinnerPicker {
    IVRFCoordinatorV2 public immutable coordinator;
    bytes32 public immutable keyHash;
    uint64 public immutable subscriptionId;
    uint32 public immutable callbackGasLimit;
    uint16 public constant REQUEST_CONFIRMATIONS = 3;
    uint32 public constant NUM_WORDS = 1;

    // The circle is known only after it is deployed (it takes this adapter in
    // its constructor), so it is bound exactly once post-deployment.
    TontineCircle public circle;

    address private immutable _deployer;
    bool private _circleSet;

    mapping(uint256 requestId => uint256 round) public roundOf;

    error OnlyCircle();
    error OnlyCoordinator();
    error UnknownRequest();
    error OnlyDeployer();
    error AlreadySet();

    event WinnerRequested(uint256 indexed round, uint256 indexed requestId);
    event CircleBound(TontineCircle indexed circle);

    constructor(IVRFCoordinatorV2 coordinator_, bytes32 keyHash_, uint64 subscriptionId_, uint32 callbackGasLimit_) {
        coordinator = coordinator_;
        keyHash = keyHash_;
        subscriptionId = subscriptionId_;
        callbackGasLimit = callbackGasLimit_;
        _deployer = msg.sender;
    }

    /// @notice Bind the adapter to its circle. One-shot, deployer-only: the
    ///         circle's constructor takes the adapter, so the adapter cannot
    ///         know the circle at its own construction time.
    function setCircle(TontineCircle circle_) external {
        if (msg.sender != _deployer) revert OnlyDeployer();
        if (_circleSet) revert AlreadySet();
        _circleSet = true;
        circle = circle_;
        emit CircleBound(circle_);
    }

    /// @notice Called by the circle during settleRound. Returns the VRF
    ///         request id; fulfillment arrives via rawFulfillRandomWords.
    function requestWinner(uint256 round, address[] calldata) external returns (uint256 requestId) {
        if (msg.sender != address(circle)) revert OnlyCircle();
        requestId =
            coordinator.requestRandomWords(keyHash, subscriptionId, REQUEST_CONFIRMATIONS, callbackGasLimit, NUM_WORDS);
        roundOf[requestId] = round;
        emit WinnerRequested(round, requestId);
    }

    /// @notice Entry point the Chainlink coordinator calls to deliver
    ///         randomness (signature matches VRFConsumerBaseV2).
    function rawFulfillRandomWords(uint256 requestId, uint256[] calldata randomWords) external {
        if (msg.sender != address(coordinator)) revert OnlyCoordinator();
        uint256 round = roundOf[requestId];
        if (round == 0) revert UnknownRequest();
        delete roundOf[requestId];
        circle.receiveWinner(round, randomWords[0]);
    }
}
