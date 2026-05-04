// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/BurnVerifier.sol";
import "../src/EBSStablecoin.sol";
import "../src/EBSETHPool.sol";

/**
 * @title DeployFull
 * @notice Полное развертывание протокола EBS с начальной ликвидностью
 * @dev Запуск: forge script script/DeployFull.s.sol --rpc-url <URL> --broadcast
 *
 * Объединяет деплой и настройку в одной транзакции (для тестовых сетей).
 * Для mainnet использовать раздельные скрипты DeployCore + ConfigureProtocol.
 */
contract DeployFull is Script {
    // Конфигурация из переменных окружения
    address public feeRecipient;
    bool public strictMode;
    uint256 public initialEBSAmount;
    uint256 public initialETHAmount;

    // Адреса DEX (для mainnet заменить)
    address public uniswapV2Router;
    address public uniswapV3Router;
    address public sushiswapRouter;

    function setUp() public {
        feeRecipient = vm.envOr("FEE_RECIPIENT", msg.sender);
        strictMode = vm.envOr("STRICT_MODE", false);

        // Начальная ликвидность: 10,000 EBS + 4 ETH
        initialEBSAmount = vm.envOr("INITIAL_EBS", uint256(10000e18));
        initialETHAmount = vm.envOr("INITIAL_ETH", uint256(4 ether));

        // Sepolia заглушки
        uniswapV2Router = vm.envOr("UNISWAP_V2_ROUTER", address(1));
        uniswapV3Router = vm.envOr("UNISWAP_V3_ROUTER", address(1));
        sushiswapRouter = vm.envOr("SUSHISWAP_ROUTER", address(1));
    }

    function run() external {
        vm.startBroadcast();

        console.log("========================================================");
        console.log("  EBS Protocol - Full Deployment");
        console.log("========================================================");
        console.log("");
        console.log("Deployer: %s", msg.sender);
        console.log("Fee Recipient: %s", feeRecipient);
        console.log("Strict Mode: %s", strictMode ? "YES" : "NO");
        console.log("Initial Liquidity: %s EBS + %s ETH", initialEBSAmount, initialETHAmount);
        console.log("");

        // ============================================
        // Шаг 1: BurnVerifier
        // ============================================
        console.log("=== Step 1: BurnVerifier ===");

        BurnVerifier burnVerifier = new BurnVerifier(
            uniswapV2Router,
            uniswapV3Router,
            sushiswapRouter,
            strictMode
        );

        console.log("[OK] BurnVerifier: %s", address(burnVerifier));

        // Настройка адресов сжиганий
        burnVerifier.approveBurnAddress(0x000000000000000000000000000000000000dEaD);

        // Настройка DEX
        _configureDEX(burnVerifier);

        console.log("");

        // ============================================
        // Шаг 2: EBSStablecoin
        // ============================================
        console.log("=== Step 2: EBSStablecoin ===");

        EBSStablecoin ebsToken = new EBSStablecoin(feeRecipient, address(burnVerifier));

        console.log("[OK] EBSStablecoin: %s", address(ebsToken));

        // Настройка начальных цен (тестовые значения)
        _configureTokenPrices(ebsToken);

        console.log("");

        // ============================================
        // Шаг 3: EBSETHPool
        // ============================================
        console.log("=== Step 3: EBSETHPool ===");

        EBSETHPool ethPool = new EBSETHPool(address(ebsToken), feeRecipient);

        console.log("[OK] EBSETHPool: %s", address(ethPool));
        console.log("");

        // ============================================
        // Шаг 4: Начальная ликвидность
        // ============================================
        console.log("=== Step 4: Initial Liquidity ===");

        // Требуется, чтобы у деплоера были EBS токены
        // В production: сначала чеканить через burnToMint
        ebsToken.approve(address(ethPool), initialEBSAmount);
        ethPool.addLiquidity{value: initialETHAmount}(
            initialEBSAmount,
            0,
            block.timestamp + 1 hours
        );

        console.log("[OK] Liquidity added: %s EBS + %s ETH", initialEBSAmount, initialETHAmount);
        console.log("");

        vm.stopBroadcast();

        // ============================================
        // Итоговая сводка
        // ============================================
        console.log("========================================================");
        console.log("  FULL DEPLOYMENT COMPLETE!");
        console.log("========================================================");
        console.log("");
        console.log("Contracts:");
        console.log("  BurnVerifier:   %s", address(burnVerifier));
        console.log("  EBSStablecoin:  %s", address(ebsToken));
        console.log("  EBSETHPool:     %s", address(ethPool));
        console.log("");
        console.log("Pool Parameters:");
        (uint256 reserveEBS, uint256 reserveETH, , , ) = ethPool.getPoolInfo();
        console.log("  EBS Reserve: %s", reserveEBS);
        console.log("  ETH Reserve: %s", reserveETH);
        console.log("");
        console.log("For mainnet:");
        console.log("  1. Set STRICT_MODE=true");
        console.log("  2. Set real DEX router addresses");
        console.log("  3. Configure Hyli verifier");
        console.log("  4. Update prices via oracles");
    }

    /**
     * @notice Настройка DEX контрактов в BurnVerifier
     */
    function _configureDEX(BurnVerifier verifier) internal {
        if (uniswapV2Router != address(1)) {
            verifier.approveDEXContract(uniswapV2Router);
        }
        if (uniswapV3Router != address(1)) {
            verifier.approveDEXContract(uniswapV3Router);
        }
        if (sushiswapRouter != address(1)) {
            verifier.approveDEXContract(sushiswapRouter);
        }
    }

    /**
     * @notice Настройка начальных цен токенов
     */
    function _configureTokenPrices(EBSStablecoin ebsToken) internal {
        // WETH — базовая цена 1:1
        address weth = vm.envOr("WETH", 0x7b79995e5f793A07Bc00c21412e50Ecae098E7f9);
        ebsToken.approveToken(weth, 1e18, 18);
        console.log("  [OK] WETH approved (price: 1 ETH)");

        // USDC
        address usdc = vm.envOr("USDC", 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238);
        ebsToken.approveToken(usdc, 1e18, 6);
        console.log("  [OK] USDC approved");

        // WBTC (если указан)
        address wbtc = vm.envOr("WBTC", address(0));
        if (wbtc != address(0)) {
            ebsToken.approveToken(wbtc, 1e18, 8);
            console.log("  [OK] WBTC approved");
        }
    }
}
