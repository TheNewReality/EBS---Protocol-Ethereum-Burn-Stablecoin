// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/BurnVerifier.sol";
import "../src/EBSStablecoin.sol";
import "../src/EBSETHPool.sol";

/// @title EBSStablecoin - smoke tests
/// @notice Minimal sanity coverage so CI can detect compilation regressions and
///         constructor / metadata regressions. Deeper protocol tests (burn,
///         oracle, rate-limit, replay) belong in dedicated files.
contract EBSStablecoinSmokeTest is Test {
    BurnVerifier internal verifier;
    EBSStablecoin internal ebs;

    address internal feeRecipient = address(0xFEE);
    address internal alice = address(0xA11CE);

    function setUp() public {
        verifier = new BurnVerifier(
            address(1), // V2 router (testnet stub)
            address(2), // V3 router
            address(3), // Sushi router
            false       // strictMode = testnet
        );
        ebs = new EBSStablecoin(feeRecipient, address(verifier));
    }

    function test_metadata() public view {
        assertEq(ebs.name(), "Ethereum Burn Stablecoin");
        assertEq(ebs.symbol(), "EBS");
        assertEq(ebs.decimals(), 18);
        assertEq(ebs.totalSupply(), 0);
    }

    function test_owner_and_feeRecipient_set() public view {
        assertEq(ebs.owner(), address(this));
        assertEq(ebs.feeRecipient(), feeRecipient);
        assertEq(ebs.burnVerifier(), address(verifier));
    }

    function test_constructor_reverts_on_zero_feeRecipient() public {
        vm.expectRevert(bytes("Invalid fee recipient"));
        new EBSStablecoin(address(0), address(verifier));
    }

    function test_constructor_reverts_on_zero_burnVerifier() public {
        vm.expectRevert(bytes("BurnVerifier required"));
        new EBSStablecoin(feeRecipient, address(0));
    }

    function test_paused_defaults_false() public view {
        assertFalse(ebs.paused());
    }

    function test_collateralRatio_defaults_to_120pct() public view {
        assertEq(ebs.collateralRatio(), 12000);
    }

    function test_protocolFee_defaults_to_45bps() public view {
        assertEq(ebs.protocolFee(), 45);
    }

    function test_transfer_fails_with_insufficient_balance() public {
        vm.prank(alice);
        vm.expectRevert();
        ebs.transfer(address(0xBEEF), 1);
    }
}
