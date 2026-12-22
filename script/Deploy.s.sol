// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {Script} from "forge-std/Script.sol";
import {TontineCircle} from "../src/TontineCircle.sol";
import {IERC7984} from "../src/IERC7984.sol";
import {IWinnerPicker} from "../src/TontineCircle.sol";

/// @notice Deployment entrypoint. Set via env:
///   ASSET          — ERC-7984 confidential token (e.g. Zama cUSDCMock on BSC testnet)
///   AMOUNT         — per-period contribution (token units, 6 decimals)
///   PERIOD         — period length (seconds)
///   MEMBER_COUNT   — circle size
///   PICKER         — IWinnerPicker implementation (VRF adapter)
contract Deploy is Script {
    function run() external returns (TontineCircle circle) {
        IERC7984 asset = IERC7984(vm.envAddress("ASSET"));
        uint64 amount = uint64(vm.envUint("AMOUNT"));
        uint256 period = vm.envUint("PERIOD");
        uint256 memberCount = vm.envUint("MEMBER_COUNT");
        IWinnerPicker picker = IWinnerPicker(vm.envAddress("PICKER"));

        vm.startBroadcast();
        circle = new TontineCircle(asset, amount, period, memberCount, picker);
        vm.stopBroadcast();
    }
}
