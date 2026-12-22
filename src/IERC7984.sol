// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {externalEuint64} from "@fhevm/solidity/lib/FHE.sol";

/// @notice Minimal ERC-7984 surface used by TontineCircle. Signatures mirror
///         OpenZeppelin's confidential token so they bind to Zama cUSDCMock and
///         any ERC-7984 implementation. Amounts are encrypted end-to-end.
interface IERC7984 {
    function confidentialTransfer(address to, externalEuint64 encryptedAmount, bytes calldata inputProof)
        external
        returns (bool);
    function confidentialTransferFrom(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof
    ) external returns (bool);
}
