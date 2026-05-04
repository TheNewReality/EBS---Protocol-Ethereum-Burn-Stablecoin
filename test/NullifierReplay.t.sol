// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/BurnVerifier.sol";
import "./mocks/StubVerifier.sol";

/// @title Nullifier replay protection
/// @notice Audit finding C-05 — every accepted ZK proof must be single-use.
contract NullifierReplayTest is Test {
    BurnVerifier internal verifier;
    StubVerifier internal stub;

    address internal alice = address(0xA11CE);
    address internal token = address(0xC0FFEE);

    function setUp() public {
        verifier = new BurnVerifier(address(1), address(2), address(3), false);
        stub = new StubVerifier();
        verifier.setUltraPlonkVerifier(address(stub));
    }

    function test_first_proof_is_accepted() public {
        bytes memory proof = hex"DEADBEEF";
        bool ok = verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, proof);
        assertTrue(ok);
        assertEq(verifier.verificationCount(), 1);

        bytes32 hash = keccak256(abi.encodePacked(alice, token, uint256(1 ether), block.number, proof));
        assertTrue(verifier.usedProofs(hash));
        assertTrue(verifier.isProofUsed(hash));
    }

    function test_replay_same_proof_reverts() public {
        bytes memory proof = hex"DEADBEEF";
        verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, proof);

        vm.expectRevert(bytes("Proof already used"));
        verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, proof);
    }

    function test_distinct_proofs_are_accepted_independently() public {
        verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, hex"01");
        verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, hex"02");
        assertEq(verifier.verificationCount(), 2);
    }

    function test_invalid_proof_reverts_and_does_not_consume_nullifier() public {
        stub.setShouldAccept(false);
        bytes memory proof = hex"BADBAD";

        vm.expectRevert(bytes("ZK proof verification failed"));
        verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, proof);

        bytes32 hash = keccak256(abi.encodePacked(alice, token, uint256(1 ether), block.number, proof));
        assertFalse(verifier.usedProofs(hash));

        // After flipping back to accepting, a fresh call with the same params is allowed.
        stub.setShouldAccept(true);
        bool ok = verifier.verifyBurnWithProof(alice, token, 1 ether, block.number, proof);
        assertTrue(ok);
    }

    function test_zero_amount_reverts() public {
        vm.expectRevert(bytes("Amount is zero"));
        verifier.verifyBurnWithProof(alice, token, 0, block.number, hex"01");
    }

    function test_burn_address_user_reverts() public {
        vm.expectRevert(bytes("Cannot burn from burn address"));
        verifier.verifyBurnWithProof(
            0x000000000000000000000000000000000000dEaD,
            token,
            1 ether,
            block.number,
            hex"01"
        );
    }

    function test_future_block_reverts() public {
        vm.expectRevert(bytes("Future block"));
        verifier.verifyBurnWithProof(alice, token, 1 ether, block.number + 1, hex"01");
    }
}
