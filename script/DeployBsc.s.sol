// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {Script, console2} from "forge-std/Script.sol";
import {TontineCircle, IWinnerPicker} from "../src/TontineCircle.sol";
import {IERC7984} from "../src/IERC7984.sol";
import {SequentialPicker} from "../src/SequentialPicker.sol";
import {VrfWinnerPicker, IVRFCoordinatorV2} from "../src/VrfWinnerPicker.sol";

/// @notice BSC testnet deployment. Env:
///   PRIVATE_KEY    — deployer EOA (lab wallet)
///   ASSET          — ERC-7984 confidential token (Zama cUSDCMock)
///   AMOUNT         — per-period contribution (token units, 6 decimals)
///   PERIOD         — period length in seconds
///   MEMBER_COUNT   — circle size
///   COORDINATOR    — Chainlink VRF V2 coordinator (BSC testnet)
///   KEYHASH        — VRF keyHash (gas channel)
///   DEPLOY_VRF     — "1" also deploys the VRF path (sub + adapter + circle)
///   VRF_ONLY       — "1" skips the demo path (resume run after failure)
contract DeployBsc is Script {
    function run() external {
        IERC7984 asset = IERC7984(vm.envAddress("ASSET"));
        uint64 amount = uint64(vm.envUint("AMOUNT"));
        uint256 period = vm.envUint("PERIOD");
        uint256 memberCount = vm.envUint("MEMBER_COUNT");
        IVRFCoordinatorV2 coordinator = IVRFCoordinatorV2(vm.envAddress("COORDINATOR"));
        bytes32 keyHash = vm.envBytes32("KEYHASH");
        bool deployVrf = keccak256(bytes(vm.envString("DEPLOY_VRF"))) == keccak256(bytes("1"));
        bool vrfOnly = keccak256(bytes(vm.envString("VRF_ONLY"))) == keccak256(bytes("1"));

        SequentialPicker seqPicker;
        TontineCircle demoCircle;
        VrfWinnerPicker adapter;
        TontineCircle vrfCircle;
        uint64 subId;

        vm.startBroadcast();

        if (!vrfOnly) {
            // Demo path: deterministic sequential rotation. Zero setup, works
            // immediately — settleRound then fulfillWinner in a second tx.
            seqPicker = new SequentialPicker();
            demoCircle = new TontineCircle(asset, amount, period, memberCount, seqPicker);
            seqPicker.setCircle(demoCircle);
        }

        if (deployVrf) {
            // Production path: fresh Chainlink subscription, adapter bound to
            // it, circle bound to the adapter. LINK funding (faucet) happens
            // before the first settleRound; consumer registration is below.
            subId = coordinator.createSubscription();
            adapter = new VrfWinnerPicker(coordinator, keyHash, subId, 300_000);
            vrfCircle = new TontineCircle(asset, amount, period, memberCount, adapter);
            adapter.setCircle(vrfCircle);
            coordinator.addConsumer(subId, address(adapter));
        }

        vm.stopBroadcast();

        console2.log("=== Tontine BSC testnet deployment ===");
        console2.log("asset (cUSDCMock):", address(asset));
        if (!vrfOnly) {
            console2.log("sequentialPicker:", address(seqPicker));
            console2.log("demoCircle:      ", address(demoCircle));
        }
        if (deployVrf) {
            console2.log("vrf subId:       ", subId);
            console2.log("vrfAdapter:      ", address(adapter));
            console2.log("vrfCircle:       ", address(vrfCircle));
        }
    }
}
