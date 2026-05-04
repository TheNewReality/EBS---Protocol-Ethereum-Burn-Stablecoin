// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";

// Импортируем интерфейсы контрактов для вызова функций
interface IEBSStablecoin {
    function approve(address spender, uint256 amount) external returns (bool);
    function approveToken(address token, uint256 priceInETH, uint8 decimals) external;
    function executePriceUpdate(address token) external;
    function pendingPriceUpdates(address token) external view returns (uint256);
    function pendingPriceTimestamps(address token) external view returns (uint256);
    function owner() external view returns (address);
}

interface IBurnVerifier {
    function approveBurnAddress(address burnAddress) external;
    function approveDEXContract(address dexContract) external;
    function setStrictMode(bool enabled) external;
    function setHyliBurnVerifier(address verifier) external;
    function owner() external view returns (address);
}

interface IEBSETHPool {
    function addLiquidity(uint256 ebsAmount, uint256 minLPTokens, uint256 deadline) external payable returns (uint256);
    function scheduleFeePercentUpdate(uint256 newFeePercent) external;
    function executeFeePercentUpdate() external;
    function owner() external view returns (address);
}

/**
 * @title ConfigureProtocol
 * @notice Скрипт пост-настройки протокола после развертывания
 * @dev Запуск: forge script script/ConfigureProtocol.s.sol --rpc-url <URL> --broadcast
 *
 * Выполняет:
 * 1. Настройку BurnVerifier (адреса сжиганий, DEX, Hyli)
 * 2. Добавление начальных цен токенов в EBSStablecoin
 * 3. Опциональное добавление начальной ликвидности в пул
 */
contract ConfigureProtocol is Script {
    // Адреса контрактов (установить через env vars или вручную)
    address public burnVerifier;
    address public ebsToken;
    address public ethPool;

    // Адрес деплоера (должен быть owner всех контрактов)
    address public deployer;

    // Начальная ликвидность
    uint256 public initialEBSAmount;
    uint256 public initialETHAmount;

    // Функция для установки параметров через env vars
    function setUp() public {
        // Чтение адресов из переменных окружения
        burnVerifier = vm.envOr("BURN_VERIFIER", address(0));
        ebsToken = vm.envOr("EBS_TOKEN", address(0));
        ethPool = vm.envOr("ETH_POOL", address(0));
        deployer = vm.envOr("DEPLOYER", msg.sender);

        // Начальная ликвидность: 10,000 EBS + 4 ETH (соотношение 2500:1)
        initialEBSAmount = vm.envOr("INITIAL_EBS", uint256(10000e18));
        initialETHAmount = vm.envOr("INITIAL_ETH", uint256(4 ether));

        // Проверка адресов контрактов
        require(burnVerifier != address(0), "BURN_VERIFIER not set");
        require(ebsToken != address(0), "EBS_TOKEN not set");
        require(ethPool != address(0), "ETH_POOL not set");
    }

    function run() external {
        vm.startBroadcast();

        // Проверка, что деплоер — владелец контрактов
        require(IEBSStablecoin(ebsToken).owner() == deployer, "Deployer not owner of EBSStablecoin");
        require(IBurnVerifier(burnVerifier).owner() == deployer, "Deployer not owner of BurnVerifier");
        require(IEBSETHPool(ethPool).owner() == deployer, "Deployer not owner of EBSETHPool");

        console.log("========================================================");
        console.log("  EBS Protocol Configuration");
        console.log("========================================================");
        console.log("");

        // ============================================
        // Шаг 1: Настройка BurnVerifier
        // ============================================
        console.log("--- Step 1: Configuring BurnVerifier");

        // Добавление стандартных адресов сжиганий
        address[] memory burnAddresses = _getStandardBurnAddresses();
        for (uint256 i = 0; i < burnAddresses.length; i++) {
            IBurnVerifier(burnVerifier).approveBurnAddress(burnAddresses[i]);
            console.log("  [OK] Burn address added: %s", burnAddresses[i]);
        }
        console.log("");

        // Добавление стандартных DEX контрактов
        address[] memory dexContracts = _getStandardDEXAddresses();
        for (uint256 i = 0; i < dexContracts.length; i++) {
            IBurnVerifier(burnVerifier).approveDEXContract(dexContracts[i]);
            console.log("  [OK] DEX contract added: %s", dexContracts[i]);
        }
        console.log("");

        // Опционально: настройка Hyli верификатора (для mainnet)
        address hyliVerifier = vm.envOr("HYLI_VERIFIER", address(0));
        if (hyliVerifier != address(0)) {
            IBurnVerifier(burnVerifier).setHyliBurnVerifier(hyliVerifier);
            IBurnVerifier(burnVerifier).setStrictMode(true);
            console.log("  [OK] Hyli verifier configured, strict mode enabled");
        } else {
            console.log("  [--] Hyli verifier not specified, strict mode disabled");
        }
        console.log("");

        // ============================================
        // Шаг 2: Настройка цен токенов в EBSStablecoin
        // ============================================
        console.log("--- Step 2: Configuring token prices");

        // WETH (Sepolia: 0x7b79995e5f793A07Bc00c21412e50Ecae098E7f9)
        address weth = vm.envOr("WETH", 0x7b79995e5f793A07Bc00c21412e50Ecae098E7f9);
        uint256 wethPrice = vm.envOr("WETH_PRICE", uint256(1e18)); // 1 ETH = 1 ETH (базовая цена)
        uint8 wethDecimals = 18;

        IEBSStablecoin(ebsToken).approveToken(weth, wethPrice, wethDecimals);
        console.log("  [OK] WETH approved: price %s wei, decimals %d", wethPrice, wethDecimals);

        // Опционально: USDC (Sepolia: 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238)
        address usdc = vm.envOr("USDC", 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238);
        uint256 usdcPrice = vm.envOr("USDC_PRICE", uint256(1e18)); // Будет обновлено оракулом
        uint8 usdcDecimals = 6;

        IEBSStablecoin(ebsToken).approveToken(usdc, usdcPrice, usdcDecimals);
        console.log("  [OK] USDC approved: decimals %d", usdcDecimals);

        // Опционально: WBTC (Sepolia: если доступен)
        address wbtc = vm.envOr("WBTC", address(0));
        if (wbtc != address(0)) {
            uint256 wbtcPrice = vm.envOr("WBTC_PRICE", uint256(1e18));
            uint8 wbtcDecimals = 8;
            IEBSStablecoin(ebsToken).approveToken(wbtc, wbtcPrice, wbtcDecimals);
            console.log("  [OK] WBTC approved: decimals %d", wbtcDecimals);
        } else {
            console.log("  [--] WBTC not specified");
        }
        console.log("");

        // Выполнение обновления цен (требуется подождать 24 часа после approveToken)
        console.log("  [!] To execute price updates, wait 24 hours");
        console.log("      Then run: IEBSStablecoin(ebsToken).executePriceUpdate(token)");
        console.log("");

        // ============================================
        // Шаг 3: Опциональное добавление начальной ликвидности
        // ============================================
        console.log("--- Step 3: Initial liquidity");

        bool addLiquidity = vm.envOr("ADD_INITIAL_LIQUIDITY", false);
        if (addLiquidity) {
            console.log("  Adding initial liquidity:");
            console.log("    EBS: %s", initialEBSAmount);
            console.log("    ETH: %s", initialETHAmount);

            // Требуется, чтобы у деплоера были EBS токены
            // В реальности: сначала нужно чеканить EBS через burnToMint
            IEBSStablecoin(ebsToken).approve(ethPool, initialEBSAmount);
            IEBSETHPool(ethPool).addLiquidity{value: initialETHAmount}(
                initialEBSAmount,
                0,
                block.timestamp + 1 hours
            );

            console.log("  [OK] Initial liquidity added");
        } else {
            console.log("  [--] Initial liquidity not added");
            console.log("      Set ADD_INITIAL_LIQUIDITY=true to add");
        }
        console.log("");

        vm.stopBroadcast();

        console.log("========================================================");
        console.log("  PROTOCOL CONFIGURATION COMPLETE!");
        console.log("========================================================");
        console.log("");
        console.log("BurnVerifier:   %s", burnVerifier);
        console.log("EBSStablecoin:  %s", ebsToken);
        console.log("EBSETHPool:     %s", ethPool);
    }

    /**
     * @notice Возвращает стандартные адреса сжиганий
     */
    function _getStandardBurnAddresses() internal pure returns (address[] memory) {
        address[] memory burns = new address[](3);
        burns[0] = 0x000000000000000000000000000000000000dEaD; // DEAD
        burns[1] = address(0); // Zero
        burns[2] = 0x0000000000000000000000000000000000000000; // Null
        return burns;
    }

    /**
     * @notice Возвращает стандартные DEX адреса
     */
    function _getStandardDEXAddresses() internal pure returns (address[] memory) {
        // Эти адреса для mainnet Ethereum. Для других сетей изменить.
        address[] memory dexes = new address[](4);
        dexes[0] = 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D; // Uniswap V2 Router
        dexes[1] = 0xE592427A0AEce92De3Edee1F18E0157C05861564; // Uniswap V3 Router
        dexes[2] = 0xd9e1cE17f2641f24aE83637ab66a2cca9C378B9F; // SushiSwap Router
        dexes[3] = 0x3fC91A3afd70395Cd496C647d5a6CC9D4B2b7FAD; // Uniswap V3 Router 02
        return dexes;
    }
}
