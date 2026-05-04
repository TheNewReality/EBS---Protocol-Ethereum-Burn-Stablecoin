// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/BurnVerifier.sol";
import "../src/EBSStablecoin.sol";
import "../src/EBSETHPool.sol";

/**
 * @title DeployCore
 * @notice Основной скрипт развертывания контрактов EBS Protocol
 * @dev Запуск: forge script script/DeployCore.s.sol --rpc-url <URL> --broadcast --verify
 *
 * Порядок деплоя:
 * 1. BurnVerifier — верификатор сжиганий
 * 2. EBSStablecoin — стейблкоин с привязкой к BurnVerifier
 * 3. EBSETHPool — пул ликвидности EBS/ETH
 */
contract DeployCore is Script {
    // Адрес получателя комиссий (по умолчанию — деплоер)
    address public feeRecipient;

    // Флаги конфигурации
    bool public strictMode;

    // Адреса DEX роутеров (для Sepolia используем заглушки)
    address public uniswapV2Router;
    address public uniswapV3Router;
    address public sushiswapRouter;

    function setUp() public {
        // Используем деплоера как получателя комиссий
        feeRecipient = msg.sender;

        // По умолчанию режим testnet (не строгий)
        strictMode = false;

        // Заглушки для Sepolia (нет реальных DEX)
        // Для mainnet заменить на реальные адреса:
        // V2: 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D
        // V3: 0xE592427A0AEce92De3Edee1F18E0157C05861564
        // Sushi: 0xd9e1cE17f2641f24aE83637ab66a2cca9C378B9F
        uniswapV2Router = address(1);
        uniswapV3Router = address(1);
        sushiswapRouter = address(1);
    }

    function run() external returns (address burnVerifier, address ebsToken, address ethPool) {
        // Начало транзакции с использованием приватного ключа
        vm.startBroadcast();

        console.log("========================================================");
        console.log("  EBS Protocol - Contract Deployment");
        console.log("========================================================");
        console.log("");
        console.log("Deployer: %s", msg.sender);
        console.log("Fee Recipient: %s", feeRecipient);
        console.log("Strict Mode: %s", strictMode ? "YES (mainnet)" : "NO (testnet)");
        console.log("");

        // Шаг 1: Развертывание BurnVerifier
        console.log("--- Step 1: Deploying BurnVerifier...");

        burnVerifier = address(new BurnVerifier(
            uniswapV2Router,
            uniswapV3Router,
            sushiswapRouter,
            strictMode
        ));

        console.log("[OK] BurnVerifier deployed: %s", burnVerifier);
        console.log("");

        // Шаг 2: Развертывание EBSStablecoin
        console.log("--- Step 2: Deploying EBSStablecoin...");

        ebsToken = address(new EBSStablecoin(feeRecipient, burnVerifier));

        console.log("[OK] EBSStablecoin deployed: %s", ebsToken);
        console.log("");

        // Шаг 3: Развертывание EBSETHPool
        console.log("--- Step 3: Deploying EBSETHPool...");

        ethPool = address(new EBSETHPool(ebsToken, feeRecipient));

        console.log("[OK] EBSETHPool deployed: %s", ethPool);
        console.log("");

        // Завершение транзакции
        vm.stopBroadcast();

        // Вывод итоговой сводки
        console.log("========================================================");
        console.log("  DEPLOYMENT COMPLETE!");
        console.log("========================================================");
        console.log("");
        console.log("Contract Addresses:");
        console.log("  BurnVerifier:   %s", burnVerifier);
        console.log("  EBSStablecoin:  %s", ebsToken);
        console.log("  EBSETHPool:     %s", ethPool);
        console.log("");
        console.log("Next steps:");
        console.log("  1. Run ConfigureProtocol.s.sol for setup");
        console.log("  2. Add initial token prices");
        console.log("  3. Add initial liquidity to pool");
    }
}
