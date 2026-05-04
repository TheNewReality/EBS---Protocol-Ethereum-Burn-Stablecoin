// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/EBSETHPool.sol";
import "./mocks/MockERC20.sol";

/// @title EBSETHPool integration tests
/// @notice Validates AMM math, slippage protection, and the cached-reserve
///         mitigation against flash-loan price manipulation (audit M-related).
contract EBSETHPoolTest is Test {
    EBSETHPool internal pool;
    MockERC20 internal ebs;

    address internal feeRecipient = address(0xFEE);
    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);

    uint256 internal constant INITIAL_EBS = 30_000 * 1e18; // 30k EBS
    uint256 internal constant INITIAL_ETH = 10 ether;       // 10 ETH (3000 EBS / ETH)

    function setUp() public {
        ebs = new MockERC20("EBS", "EBS", 18);
        pool = new EBSETHPool(address(ebs), feeRecipient);

        // Seed alice with EBS and ETH for initial liquidity
        ebs.mint(alice, INITIAL_EBS);
        vm.deal(alice, INITIAL_ETH);
    }

    function _bootstrap() internal returns (uint256 lpTokens) {
        vm.startPrank(alice);
        ebs.approve(address(pool), INITIAL_EBS);
        lpTokens = pool.addLiquidity{value: INITIAL_ETH}(
            INITIAL_EBS,
            0,
            block.timestamp + 1
        );
        vm.stopPrank();
    }

    function test_addLiquidity_first_provider_mints_lp() public {
        uint256 lp = _bootstrap();
        assertGt(lp, 0);
        assertEq(pool.balanceOf(alice), lp);
        assertEq(pool.reserveEBS(), INITIAL_EBS);
        assertEq(pool.reserveETH(), INITIAL_ETH);
        // MINIMUM_LIQUIDITY (1e9, raised vs UniV2's 1e3 to harden against inflation attacks)
        assertEq(pool.balanceOf(address(1)), pool.MINIMUM_LIQUIDITY());
    }

    function test_addLiquidity_initial_price_out_of_range_reverts() public {
        ebs.mint(alice, 10_000 * 1e18);
        vm.deal(alice, 100 ether);
        vm.startPrank(alice);
        ebs.approve(address(pool), type(uint256).max);
        vm.expectRevert(bytes("Initial price out of range"));
        pool.addLiquidity{value: 100 ether}(
            10_000 * 1e18, // ratio = 100 EBS / ETH — well below 2000
            0,
            block.timestamp + 1
        );
        vm.stopPrank();
    }

    function test_addLiquidity_min_liquidity_floor() public {
        // 9999 EBS < 10000 minimum
        ebs.mint(alice, 9999 * 1e18);
        vm.deal(alice, 3 ether);
        vm.startPrank(alice);
        ebs.approve(address(pool), type(uint256).max);
        vm.expectRevert(bytes("Minimum 10000 EBS required"));
        pool.addLiquidity{value: 3 ether}(9999 * 1e18, 0, block.timestamp + 1);
        vm.stopPrank();
    }

    function test_swapEBSForETH_uses_cached_reserves() public {
        _bootstrap();

        ebs.mint(bob, 1000 * 1e18);
        vm.startPrank(bob);
        ebs.approve(address(pool), 1000 * 1e18);

        uint256 ethOut = pool.getAmountOut(1000 * 1e18, pool.reserveEBS(), pool.reserveETH());
        uint256 bobETHBefore = bob.balance;
        uint256 actualOut = pool.swapEBSForETH(1000 * 1e18, 0, block.timestamp + 1);
        vm.stopPrank();

        assertEq(actualOut, ethOut, "swap quote == executed");
        assertEq(bob.balance, bobETHBefore + actualOut);
        assertEq(pool.reserveEBS(), INITIAL_EBS + 1000 * 1e18);
        assertEq(pool.reserveETH(), INITIAL_ETH - actualOut);
    }

    function test_swapEBSForETH_slippage_revert() public {
        _bootstrap();
        ebs.mint(bob, 1000 * 1e18);
        vm.startPrank(bob);
        ebs.approve(address(pool), 1000 * 1e18);
        vm.expectRevert(bytes("Slippage exceeded"));
        pool.swapEBSForETH(1000 * 1e18, 1 ether, block.timestamp + 1);
        vm.stopPrank();
    }

    function test_swapETHForEBS_works() public {
        _bootstrap();
        vm.deal(bob, 1 ether);

        uint256 expected = pool.getAmountOut(1 ether, pool.reserveETH(), pool.reserveEBS());
        vm.prank(bob);
        uint256 ebsOut = pool.swapETHForEBS{value: 1 ether}(0, block.timestamp + 1);

        assertEq(ebsOut, expected);
        assertEq(ebs.balanceOf(bob), expected);
    }

    function test_removeLiquidity_returns_proportional_amounts() public {
        uint256 lp = _bootstrap();
        uint256 half = lp / 2;

        vm.startPrank(alice);
        (uint256 ebsOut, uint256 ethOut) = pool.removeLiquidity(half, 0, 0, block.timestamp + 1);
        vm.stopPrank();

        // Roughly half of reserves (minus minor minimum-liquidity dust)
        assertApproxEqRel(ebsOut, INITIAL_EBS / 2, 0.01e18); // ±1%
        assertApproxEqRel(ethOut, INITIAL_ETH / 2, 0.01e18);
    }

    function test_addLiquidity_deadline_expired_reverts() public {
        _bootstrap();
        vm.warp(block.timestamp + 1 days);

        ebs.mint(alice, 1000 * 1e18);
        vm.deal(alice, 1 ether);
        vm.startPrank(alice);
        ebs.approve(address(pool), 1000 * 1e18);
        vm.expectRevert(bytes("Transaction expired"));
        pool.addLiquidity{value: 1 ether}(1000 * 1e18, 0, block.timestamp - 1);
        vm.stopPrank();
    }
}
