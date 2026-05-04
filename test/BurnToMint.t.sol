// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/BurnVerifier.sol";
import "../src/EBSStablecoin.sol";
import "./mocks/MockERC20.sol";

/// @title BurnToMint integration tests
/// @notice End-to-end coverage for the burn → verify → mint flow against
///         testnet (whitelist) BurnVerifier mode and a MockERC20 collateral.
contract BurnToMintTest is Test {
    BurnVerifier internal verifier;
    EBSStablecoin internal ebs;
    MockERC20 internal token;

    address internal feeRecipient = address(0xFEE);
    address internal alice = address(0xA11CE);

    uint256 internal constant ONE_TOKEN_PRICE = 0.01 ether; // 1 token = 0.01 ETH
    uint8 internal constant TOKEN_DECIMALS = 18;

    function setUp() public {
        verifier = new BurnVerifier(address(1), address(2), address(3), false);
        ebs = new EBSStablecoin(feeRecipient, address(verifier));
        token = new MockERC20("Mock Link", "mLINK", TOKEN_DECIMALS);

        ebs.approveToken(address(token), ONE_TOKEN_PRICE, TOKEN_DECIMALS);
        vm.warp(block.timestamp + ebs.PRICE_UPDATE_DELAY());
        ebs.executePriceUpdate(address(token));
        assertTrue(ebs.approvedTokens(address(token)));
    }

    // -------- Happy path -------------------------------------------------

    function test_burnToMint_mints_ebs_and_fee_and_burns_collateral() public {
        uint256 amount = 1 ether;
        token.mint(alice, amount);

        vm.startPrank(alice);
        token.approve(address(ebs), amount);

        uint256 expectedGross = (amount * ONE_TOKEN_PRICE * 10000) / (ebs.collateralRatio() * 1e18);
        uint256 expectedFee = (expectedGross * ebs.protocolFee()) / 10000;
        uint256 expectedMinted = expectedGross - expectedFee;

        uint256 minted = ebs.burnToMint(address(token), amount, "");
        vm.stopPrank();

        assertEq(minted, expectedMinted, "minted amount");
        assertEq(ebs.balanceOf(alice), expectedMinted, "alice EBS");
        assertEq(ebs.balanceOf(feeRecipient), expectedFee, "fee recipient EBS");
        assertEq(token.balanceOf(alice), 0, "alice burned all collateral");
        assertEq(token.balanceOf(0x000000000000000000000000000000000000dEaD), amount, "dead got collateral");
        assertEq(ebs.totalMinted(), expectedMinted);
        assertEq(ebs.totalBurnedByUsers(), amount);
    }

    function test_burnToMint_below_minimum_reverts() public {
        token.mint(alice, 1e14); // 0.0001 mLINK < MIN_BURN_AMOUNT (1e15 in 18-dec normalized)
        vm.startPrank(alice);
        token.approve(address(ebs), type(uint256).max);
        vm.expectRevert(bytes("Amount below minimum"));
        ebs.burnToMint(address(token), 1e14, "");
        vm.stopPrank();
    }

    function test_burnToMint_zero_amount_reverts() public {
        vm.prank(alice);
        vm.expectRevert(bytes("Zero amount"));
        ebs.burnToMint(address(token), 0, "");
    }

    function test_burnToMint_unapproved_token_reverts() public {
        MockERC20 unknown = new MockERC20("X", "X", 18);
        unknown.mint(alice, 1 ether);
        vm.startPrank(alice);
        unknown.approve(address(ebs), 1 ether);
        vm.expectRevert(bytes("Token not approved"));
        ebs.burnToMint(address(unknown), 1 ether, "");
        vm.stopPrank();
    }

    function test_burnToMint_when_paused_reverts() public {
        ebs.pause();

        token.mint(alice, 1 ether);
        vm.startPrank(alice);
        token.approve(address(ebs), 1 ether);
        vm.expectRevert(bytes("Contract is paused"));
        ebs.burnToMint(address(token), 1 ether, "");
        vm.stopPrank();
    }

    // -------- Rate limiting ---------------------------------------------

    function test_rateLimit_per_tx_reverts() public {
        // collateralRatio = 12000, protocolFee = 45 -> need ebsMinted > MAX_MINT_PER_TX (100K).
        // historicalBurnValue is 0 by default so no bonus inflation.
        // ebsMinted = (amount * price * 10000) / (12000 * 1e18) * (1 - 0.45/10000)
        // For price = 0.01 ether and 18-dec token:
        //   amount = MAX_MINT_PER_TX * 12000 / (price * 10000) * 1e18 / 1e18 / 0.9955
        //   ≈ 100k * 1.2 / 0.01 * (1 + small) ≈ 12_054_274 tokens
        uint256 huge = 12_500_000 * 1 ether;
        token.mint(alice, huge);

        vm.startPrank(alice);
        token.approve(address(ebs), huge);
        vm.expectRevert(bytes("Exceeds max mint per tx"));
        ebs.burnToMint(address(token), huge, "");
        vm.stopPrank();
    }

    function test_rateLimit_per_hour_reverts_on_11th_max_tx() public {
        // One burn at MAX_MINT_PER_TX = 100K EBS. After 10 such burns the
        // hourly cap (1M) is hit; the 11th must revert.
        uint256 perBurnTokens = _tokensFor(99_500 * 1 ether); // < 100K cap, leaves headroom
        token.mint(alice, perBurnTokens * 11);

        vm.startPrank(alice);
        token.approve(address(ebs), type(uint256).max);

        for (uint256 i = 0; i < 10; i++) {
            ebs.burnToMint(address(token), perBurnTokens, "");
        }

        vm.expectRevert(bytes("Hourly mint limit exceeded"));
        ebs.burnToMint(address(token), perBurnTokens, "");
        vm.stopPrank();
    }

    function test_rateLimit_per_hour_resets_next_hour() public {
        uint256 perBurnTokens = _tokensFor(99_500 * 1 ether);
        token.mint(alice, perBurnTokens * 11);

        vm.startPrank(alice);
        token.approve(address(ebs), type(uint256).max);
        for (uint256 i = 0; i < 10; i++) {
            ebs.burnToMint(address(token), perBurnTokens, "");
        }

        // Move into the next hour: cap should reset.
        vm.warp(block.timestamp + 1 hours + 1);
        ebs.burnToMint(address(token), perBurnTokens, "");
        vm.stopPrank();
    }

    // -------- Helpers ----------------------------------------------------

    /// @dev Solve `targetEBS = (tokens * price * 10000) / (12000 * 1e18) * (10000-fee)/10000`.
    function _tokensFor(uint256 targetEBS) internal view returns (uint256) {
        uint256 fee = ebs.protocolFee();
        uint256 cr = ebs.collateralRatio();
        // gross = targetEBS * 10000 / (10000 - fee)
        uint256 gross = (targetEBS * 10000) / (10000 - fee);
        // tokens = gross * cr * 1e18 / (price * 10000)
        return (gross * cr * 1e18) / (ONE_TOKEN_PRICE * 10000);
    }
}
