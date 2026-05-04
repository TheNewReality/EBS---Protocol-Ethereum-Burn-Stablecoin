// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title StubVerifier
/// @notice Always returns true for `verify(bytes,uint256[])`. Used to drive
///         BurnVerifier.verifyBurnWithProof in tests so we can isolate
///         nullifier replay logic without needing a real Noir verifier.
contract StubVerifier {
    bool public shouldAccept = true;

    function setShouldAccept(bool v) external {
        shouldAccept = v;
    }

    function verify(bytes calldata, uint256[] calldata) external view returns (bool) {
        return shouldAccept;
    }
}
