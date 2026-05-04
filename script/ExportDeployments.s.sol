// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";

/**
 * @title ExportDeployments
 * @notice Экспортирует адреса деплоя в JSON для frontend
 * @dev Запустить после DeployCore.s.sol:
 *   forge script script/ExportDeployments.s.sol --rpc-url sepolia --broadcast
 */
contract ExportDeployments is Script {
    function run() external {
        // Читаем адреса из.env или передаем через constructor
        // Для автоматического экспорта используем vm.envAddress
        
        address burnVerifier = vm.envAddress("BURN_VERIFIER_ADDR");
        address ebsStablecoin = vm.envAddress("EBS_STABLECOIN_ADDR");
        address ethPool = vm.envAddress("ETH_POOL_ADDR");
        address multiSourceOracle = vm.envAddress("MULTI_SOURCE_ORACLE_ADDR");
        
        string memory network = vm.envString("NETWORK");
        
        // Генерируем JSON
        string memory json = string(abi.encodePacked(
            '{"network":"', network, '",',
            '"burnVerifier":"', vm.toString(burnVerifier), '",',
            '"ebsStablecoin":"', vm.toString(ebsStablecoin), '",',
            '"ethPool":"', vm.toString(ethPool), '",',
            '"multiSourceOracle":"', vm.toString(multiSourceOracle), '",',
            '"timestamp":', vm.toString(block.timestamp), '}'
        ));
        
        // Записываем в файл
        vm.writeFile(string(abi.encodePacked("./deploy-", network, ".json")), json);
        
        console.log("Deployment config written to deploy-", network, ".json");
    }
}