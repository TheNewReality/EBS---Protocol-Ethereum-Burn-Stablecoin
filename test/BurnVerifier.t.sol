// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/BurnVerifier.sol";

contract BurnVerifierSmokeTest is Test {
    BurnVerifier internal verifier;

    function setUp() public {
        verifier = new BurnVerifier(address(1), address(2), address(3), false);
    }

    function test_constructor_sets_owner_and_routers() public view {
        assertEq(verifier.owner(), address(this));
        assertEq(verifier.uniswapV2Router(), address(1));
        assertEq(verifier.uniswapV3Router(), address(2));
        assertEq(verifier.sushiswapRouter(), address(3));
        assertFalse(verifier.strictMode());
    }

    function test_constructor_reverts_on_zero_router() public {
        vm.expectRevert(bytes("Invalid V2 router"));
        new BurnVerifier(address(0), address(2), address(3), false);

        vm.expectRevert(bytes("Invalid V3 router"));
        new BurnVerifier(address(1), address(0), address(3), false);

        vm.expectRevert(bytes("Invalid Sushi router"));
        new BurnVerifier(address(1), address(2), address(0), false);
    }

    function test_initial_routers_are_approved_dex() public view {
        assertTrue(verifier.approvedDEXContracts(address(1)));
        assertTrue(verifier.approvedDEXContracts(address(2)));
        assertTrue(verifier.approvedDEXContracts(address(3)));
    }

    function test_dead_address_constant() public view {
        assertEq(verifier.DEAD_ADDRESS(), 0x000000000000000000000000000000000000dEaD);
    }
}
