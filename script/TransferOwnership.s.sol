// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";

// Интерфейсы контрактов для передачи ownership
interface IOwnable {
    function transferOwnership(address newOwner) external;
    function owner() external view returns (address);
}

interface IEBSStablecoin {
    function transferOwnership(address newOwner) external;
    function owner() external view returns (address);
}

interface IBurnVerifier {
    function transferOwnership(address newOwner) external;
    function owner() external view returns (address);
}

interface IEBSETHPool {
    function transferOwnership(address newOwner) external;
    function owner() external view returns (address);
}

interface IMultiSourceOracle {
    function transferOwnership(address newOwner) external;
    function owner() external view returns (address);
}

interface ITimelockController {
    function admin() external view returns (address);
    function minDelay() external view returns (uint256);
}

/**
 * @title TransferOwnership
 * @notice Скрипт передачи ownership контрактов на Timelock или Multisig
 * @dev Запуск: forge script script/TransferOwnership.s.sol --rpc-url <URL> --broadcast
 *
 * ВАЖНО: Перед запуском убедитесь, что:
 * 1. Timelock или Multisig уже развернуты
 * 2. Деплоер является текущим owner всех контрактов
 * 3. Вы понимаете, что после передачи деплоер потеряет контроль
 */
contract TransferOwnership is Script {
    // Адреса контрактов
    address public burnVerifier;
    address public ebsToken;
    address public ethPool;
    address public oracle;

    // Новый владелец (Timelock или Gnosis Safe)
    address public newOwner;

    // Режим передачи
    // true — передать на Timelock, false — напрямую на multisig
    bool public useTimelock;

    function setUp() public {
        burnVerifier = vm.envOr("BURN_VERIFIER", address(0));
        ebsToken = vm.envOr("EBS_TOKEN", address(0));
        ethPool = vm.envOr("ETH_POOL", address(0));
        oracle = vm.envOr("ORACLE", address(0));
        newOwner = vm.envOr("NEW_OWNER", address(0));
        useTimelock = vm.envOr("USE_TIMELOCK", true);

        require(newOwner != address(0), "NEW_OWNER not set");
        require(burnVerifier != address(0), "BURN_VERIFIER not set");
        require(ebsToken != address(0), "EBS_TOKEN not set");
        require(ethPool != address(0), "ETH_POOL not set");
    }

    function run() external {
        vm.startBroadcast();

        console.log("========================================================");
        console.log("  Transfer Ownership to Timelock/Multisig");
        console.log("========================================================");
        console.log("");
        console.log("Current deployer: %s", msg.sender);
        console.log("New owner: %s", newOwner);
        console.log("Using Timelock: %s", useTimelock ? "YES" : "NO (direct multisig)");
        console.log("");

        // Проверка, что деплоер — владелец всех контрактов
        _verifyOwnership(burnVerifier, "BurnVerifier");
        _verifyOwnership(ebsToken, "EBSStablecoin");
        _verifyOwnership(ethPool, "EBSETHPool");

        if (oracle != address(0)) {
            _verifyOwnership(oracle, "MultiSourceOracle");
        }

        console.log("--- Verifying timelock configuration...");

        if (useTimelock) {
            uint256 delay = ITimelockController(newOwner).minDelay();
            address timelockAdmin = ITimelockController(newOwner).admin();
            console.log("  Timelock admin: %s", timelockAdmin);
            console.log("  Timelock delay: %s seconds (%s hours)", delay, delay / 3600);
            console.log("");
        }

        // Передача ownership
        console.log("--- Transferring ownership...");

        console.log("  Transfer BurnVerifier...");
        IOwnable(burnVerifier).transferOwnership(newOwner);

        console.log("  Transfer EBSStablecoin...");
        IOwnable(ebsToken).transferOwnership(newOwner);

        console.log("  Transfer EBSETHPool...");
        IOwnable(ethPool).transferOwnership(newOwner);

        if (oracle != address(0)) {
            console.log("  Transfer MultiSourceOracle...");
            IOwnable(oracle).transferOwnership(newOwner);
        }

        vm.stopBroadcast();

        console.log("");
        console.log("========================================================");
        console.log("  OWNERSHIP TRANSFER COMPLETE!");
        console.log("========================================================");
        console.log("");
        console.log("IMPORTANT NEXT STEPS:");
        console.log("");

        if (useTimelock) {
            console.log("  1. New owner (Timelock) must call acceptOwnership() on each contract");
            console.log("     Or use two-step ownership if contracts support it");
            console.log("");
            console.log("  2. Schedule operations through Timelock:");
            console.log("     forge script script/ScheduleTimelock.s.sol --rpc-url <URL> --broadcast");
            console.log("");
            console.log("  3. After minDelay, execute operations:");
            console.log("     forge script script/ExecuteTimelock.s.sol --rpc-url <URL> --broadcast");
        } else {
            console.log("  1. New owner (Multisig) must call acceptOwnership() on each contract");
            console.log("  2. Deployer no longer has admin privileges");
        }

        console.log("");
        console.log("Contracts transferred:");
        console.log("  BurnVerifier:   %s", burnVerifier);
        console.log("  EBSStablecoin:  %s", ebsToken);
        console.log("  EBSETHPool:     %s", ethPool);
        if (oracle != address(0)) {
            console.log("  MultiSourceOracle: %s", oracle);
        }
    }

    /**
     * @notice Проверка, что деплоер — владелец контракта
     */
    function _verifyOwnership(address contractAddr, string memory name) internal view {
        address owner = IOwnable(contractAddr).owner();
        require(owner == msg.sender, string.concat("Deployer is not owner of ", name));
        console.log("  [OK] %s owner verified: %s", name, owner);
    }
}
