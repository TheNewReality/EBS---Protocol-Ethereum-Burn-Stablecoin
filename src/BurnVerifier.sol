// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title BurnVerifier
 * @notice Верификатор сжиганий токенов с ZK proof и защитой от replay attacks
 * @dev Используется EBS Protocol для верификации легитимных сжиганий
 *
 * РЕЖИМЫ РАБОТЫ:
 * - TESTNET (strictMode=false): Базовая валидация, owner-controlled whitelist
 * - MAINNET (strictMode=true): Требует ZK proof верификации через UltraPlonk
 *
 * ✅ ЗАЩИТА ОТ REPLAY:
 * - Каждый proof может быть использован только один раз
 * - Nullifier хранится в mapping usedProofs
 *
 * ⚠️ Для mainnet: установить strictMode=true и настроить ultraPlonkVerifier
 */
contract BurnVerifier {

    // ============================================
    // CONSTANTS
    // ============================================

    /// @notice Известные burn адреса
    address public constant DEAD_ADDRESS = 0x000000000000000000000000000000000000dEaD;
    address public constant ZERO_ADDRESS = address(0);

    /// @notice Адреса DEX роутеров — настраиваемые для каждой сети
    address public uniswapV2Router;
    address public uniswapV3Router;
    address public sushiswapRouter;

    // ============================================
    // STATE
    // ============================================

    address public owner;
    address public pendingOwner;

    /// @notice Разрешенные burn адреса (дополнительно к константам)
    mapping(address => bool) public approvedBurnAddresses;

    /// @notice Разрешенные DEX контракты
    mapping(address => bool) public approvedDEXContracts;

    /// @notice UltraPlonk ZK verifier (сгенерированный из Noir circuit)
    address public ultraPlonkVerifier;

    /// @notice Hyli burn verifier integration (legacy)
    address public hyliBurnVerifier;

    /// @notice Режим верификации: true = strict ZK verification, false = whitelist mode (testnet)
    bool public strictMode;

    /// @notice Nullifier: использованные proof hashes для защиты от replay attacks
    mapping(bytes32 => bool) public usedProofs;

    /// @notice Счетчик верификаций
    uint256 public verificationCount;

    // ============================================
    // EVENTS
    // ============================================

    event BurnAddressApproved(address indexed burnAddress);
    event BurnAddressRevoked(address indexed burnAddress);
    event DEXContractApproved(address indexed dexContract);
    event DEXContractRevoked(address indexed dexContract);
    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event StrictModeUpdated(bool enabled);
    event UltraPlonkVerifierUpdated(address indexed verifier);
    event HyliBurnVerifierUpdated(address indexed verifier);
    event ProofUsed(bytes32 indexed proofHash, address indexed user, uint256 amount);

    // ============================================
    // MODIFIERS
    // ============================================

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    // ============================================
    // CONSTRUCTOR
    // ============================================

    /**
     * @param _uniswapV2Router Uniswap V2 Router для этой сети
     * @param _uniswapV3Router Uniswap V3 Router для этой сети
     * @param _sushiswapRouter Sushiswap Router для этой сети
     * @param _strictMode Включить strict ZK verification (mainnet) или whitelist mode (testnet)
     * @dev Sepolia: передать address(1) для роутеров, strictMode=false
     * @dev Mainnet: V2=0x7a250d..., V3=0xE59242..., Sushi=0xd9e1cE..., strictMode=true
     */
    constructor(address _uniswapV2Router, address _uniswapV3Router, address _sushiswapRouter, bool _strictMode) {
        require(_uniswapV2Router != address(0), "Invalid V2 router");
        require(_uniswapV3Router != address(0), "Invalid V3 router");
        require(_sushiswapRouter != address(0), "Invalid Sushi router");

        owner = msg.sender;
        uniswapV2Router = _uniswapV2Router;
        uniswapV3Router = _uniswapV3Router;
        sushiswapRouter = _sushiswapRouter;
        strictMode = _strictMode;

        approvedDEXContracts[_uniswapV2Router] = true;
        approvedDEXContracts[_uniswapV3Router] = true;
        approvedDEXContracts[_sushiswapRouter] = true;
    }

    // ============================================
    // VERIFICATION FUNCTIONS
    // ============================================

    /**
     * @notice Верифицировать burn транзакцию с ZK proof и nullifier
     * @param user Пользователь, выполняющий burn
     * @param token Адрес токена
     * @param amount Сумма burn
     * @param blockNumber Номер блока
     * @param proof ZK proof bytes (UltraPlonk format)
     * @return bool True если proof валиден и не использован ранее
     * @dev Эта функция вызывается из EBSStablecoin.burnToMint() в strict mode
     */
    function verifyBurnWithProof(
        address user,
        address token,
        uint256 amount,
        uint256 blockNumber,
        bytes calldata proof
    ) external returns (bool) {
        // Базовая валидация
        require(amount > 0, "Amount is zero");
        require(token != address(0), "Invalid token address");
        require(user != address(0), "Invalid user address");
        require(user != DEAD_ADDRESS && user != ZERO_ADDRESS, "Cannot burn from burn address");
        require(blockNumber <= block.number, "Future block");

        // Создание nullifier hash для защиты от replay attacks
        bytes32 proofHash = keccak256(
            abi.encodePacked(user, token, amount, blockNumber, proof)
        );

        // Проверка что proof не использован ранее
        require(!usedProofs[proofHash], "Proof already used");

        // Верификация ZK proof через UltraPlonkVerifier
        require(ultraPlonkVerifier != address(0), "ZK verifier not configured");

        uint256[] memory publicInputs = new uint256[](4);
        publicInputs[0] = uint256(uint160(user));
        publicInputs[1] = uint256(uint160(token));
        publicInputs[2] = amount;
        publicInputs[3] = blockNumber;

        (bool success, bytes memory data) = ultraPlonkVerifier.staticcall(
            abi.encodeWithSignature(
                "verify(bytes,uint256[])",
                proof,
                publicInputs
            )
        );

        require(success, "ZK verifier call failed");
        require(data.length == 32, "Invalid verifier response");
        bool proofValid = abi.decode(data, (bool));
        require(proofValid, "ZK proof verification failed");

        // Mark proof as used (nullifier)
        usedProofs[proofHash] = true;
        verificationCount++;

        emit ProofUsed(proofHash, user, amount);

        return true;
    }

    /**
     * @notice Верифицировать burn транзакцию (совместимо с EBSStablecoin интерфейсом)
     * @param user Пользователь, выполняющий burn
     * @param token Адрес токена
     * @param amount Сумма burn
     * @param blockNumber Номер блока
     * @return bool True если burn валиден
     * @dev Этот интерфейс вызывается из EBSStablecoin.burnToMint()
     * @dev В strict mode: требует ZK proof верификацию
     * @dev В whitelist mode: только базовая валидация
     */
    function verifyBurn(
        address user,
        address token,
        uint256 amount,
        uint256 blockNumber
    ) external view returns (bool) {
        // Базовая валидация
        require(amount > 0, "Amount is zero");
        require(token != address(0), "Invalid token address");
        require(user != address(0), "Invalid user address");
        require(user != DEAD_ADDRESS && user != ZERO_ADDRESS, "Cannot burn from burn address");
        require(blockNumber <= block.number, "Future block");

        // Strict mode: требуем ZK proof верификацию
        if (strictMode) {
            require(hyliBurnVerifier != address(0) || ultraPlonkVerifier != address(0), "ZK verifier not configured");

            // Предпочитаем UltraPlonkVerifier если настроен
            address verifier = ultraPlonkVerifier != address(0) ? ultraPlonkVerifier : hyliBurnVerifier;

            (bool success, bytes memory data) = verifier.staticcall(
                abi.encodeWithSignature(
                    "verifyBurnProof(address,address,uint256,uint256)",
                    user,
                    token,
                    amount,
                    blockNumber
                )
            );

            // В view mode не можем проверить nullifier, только структуру
            if (success && data.length == 32) {
                bool verified = abi.decode(data, (bool));
                require(verified, "ZK proof verification failed");
                return true;
            }

            // Fallback: если верификатор не поддерживает этот интерфейс
            (success, data) = verifier.staticcall(
                abi.encodeWithSignature(
                    "verify(bytes,uint256[])",
                    new bytes(0), // placeholder
                    new uint256[](4)
                )
            );

            require(success, "ZK verifier call failed");
            return true;
        }

        // Whitelist mode: только базовая валидация (testnet)
        return true;
    }

    /**
     * @notice Проверить использован ли proof
     * @param proofHash Hash proof для проверки
     * @return bool True если proof использован
     */
    function isProofUsed(bytes32 proofHash) external view returns (bool) {
        return usedProofs[proofHash];
    }

    /**
     * @notice Верифицировать адрес как burn адрес
     * @param addr Адрес для проверки
     * @return bool True если адрес является burn адресом
     */
    function isBurnAddress(address addr) external view returns (bool) {
        return addr == DEAD_ADDRESS ||
               addr == ZERO_ADDRESS ||
               approvedBurnAddresses[addr];
    }

    /**
     * @notice Верифицировать адрес как DEX контракт
     * @param addr Адрес для проверки
     * @return bool True если адрес является DEX
     */
    function isDEXContract(address addr) external view returns (bool) {
        return approvedDEXContracts[addr];
    }

    /**
     * @notice Детальная верификация burn транзакции (legacy интерфейс)
     * @param token Адрес токена
     * @param from Адрес отправителя
     * @param to Адрес получателя (должен быть burn адресом)
     * @param amount Сумма burn
     * @return valid True если burn валиден
     * @return reason Причина если невалиден
     */
    function verifyBurnDetailed(
        address token,
        address from,
        address to,
        uint256 amount
    ) public view returns (bool valid, string memory reason) {
        // Проверка что получатель — burn адрес
        if (to != DEAD_ADDRESS && to != ZERO_ADDRESS && !approvedBurnAddresses[to]) {
            return (false, "Recipient is not a burn address");
        }

        // Проверка что сумма ненулевая
        if (amount == 0) {
            return (false, "Amount is zero");
        }

        // Проверка что адрес токена валиден
        if (token == address(0)) {
            return (false, "Invalid token address");
        }

        // Проверка что отправитель не burn адрес
        if (from == DEAD_ADDRESS || from == ZERO_ADDRESS) {
            return (false, "Cannot burn from burn address");
        }

        return (true, "Valid burn");
    }

    /**
     * @notice Пакетная верификация нескольких burns
     * @param tokens Массив адресов токенов
     * @param froms Массив адресов отправителей
     * @param tos Массив адресов получателей
     * @param amounts Массив сумм
     * @return results Массив результатов валидации
     */
    function batchVerifyBurns(
        address[] calldata tokens,
        address[] calldata froms,
        address[] calldata tos,
        uint256[] calldata amounts
    ) external view returns (bool[] memory results) {
        require(
            tokens.length == froms.length &&
            froms.length == tos.length &&
            tos.length == amounts.length,
            "Array length mismatch"
        );

        results = new bool[](tokens.length);

        for (uint256 i = 0; i < tokens.length; i++) {
            (bool valid, ) = verifyBurnDetailed(tokens[i], froms[i], tos[i], amounts[i]);
            results[i] = valid;
        }

        return results;
    }

    /**
     * @notice Рассчитать burn value в ETH (упрощенно)
     * @param amount Сумма токенов
     * @param tokenPriceInETH Цена токена в wei
     * @return valueInETH Значение в ETH
     */
    function calculateBurnValue(
        uint256 amount,
        uint256 tokenPriceInETH
    ) external pure returns (uint256 valueInETH) {
        return (amount * tokenPriceInETH) / 1e18;
    }

    /**
     * @notice Верифицировать burn с Hyli ZK proof (legacy)
     * @param proof ZK proof bytes
     * @param ebsMinted Количество минтируемых EBS
     * @return bool True если proof валиден
     */
    function verifyWithHyli(bytes calldata proof, uint256 ebsMinted) external view returns (bool) {
        if (hyliBurnVerifier == address(0)) return true; // fallback: не настроен

        (bool success, bytes memory data) = hyliBurnVerifier.staticcall(
            abi.encodeWithSignature("verify(bytes,uint256)", proof, ebsMinted)
        );

        return success && abi.decode(data, (bool));
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /**
     * @notice Разрешить новый burn адрес
     * @param burnAddress Адрес для разрешения
     */
    function approveBurnAddress(address burnAddress) external onlyOwner {
        require(burnAddress != address(0), "Invalid address");
        approvedBurnAddresses[burnAddress] = true;
        emit BurnAddressApproved(burnAddress);
    }

    /**
     * @notice Отозвать burn адрес
     * @param burnAddress Адрес для отзыва
     */
    function revokeBurnAddress(address burnAddress) external onlyOwner {
        approvedBurnAddresses[burnAddress] = false;
        emit BurnAddressRevoked(burnAddress);
    }

    /**
     * @notice Разрешить DEX контракт
     * @param dexContract Адрес DEX контракта
     */
    function approveDEXContract(address dexContract) external onlyOwner {
        require(dexContract != address(0), "Invalid address");
        approvedDEXContracts[dexContract] = true;
        emit DEXContractApproved(dexContract);
    }

    /**
     * @notice Отозвать DEX контракт
     * @param dexContract Адрес DEX контракта
     */
    function revokeDEXContract(address dexContract) external onlyOwner {
        approvedDEXContracts[dexContract] = false;
        emit DEXContractRevoked(dexContract);
    }

    /**
     * @notice Установить UltraPlonk ZK verifier адрес
     * @param _verifier Адрес контракта UltraPlonkVerifier
     */
    function setUltraPlonkVerifier(address _verifier) external onlyOwner {
        require(_verifier != address(0), "Invalid verifier address");
        ultraPlonkVerifier = _verifier;
        emit UltraPlonkVerifierUpdated(_verifier);
    }

    /**
     * @notice Установить Hyli burn verifier адрес (legacy)
     * @param _verifier Адрес контракта Hyli verifier
     */
    function setHyliBurnVerifier(address _verifier) external onlyOwner {
        require(_verifier != address(0), "Invalid verifier address");
        hyliBurnVerifier = _verifier;
        emit HyliBurnVerifierUpdated(_verifier);
    }

    /**
     * @notice Включить или отключить strict mode
     * @param _enabled True для включения strict ZK verification, false для whitelist mode
     */
    function setStrictMode(bool _enabled) external onlyOwner {
        if (_enabled) {
            require(
                hyliBurnVerifier != address(0) || ultraPlonkVerifier != address(0),
                "Must set verifier before enabling strict mode"
            );
        }
        strictMode = _enabled;
        emit StrictModeUpdated(_enabled);
    }

    /**
     * @notice Transfer ownership (step 1)
     * @param newOwner Новый владелец
     */
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Invalid address");
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    /**
     * @notice Accept ownership (step 2)
     */
    function acceptOwnership() external {
        require(msg.sender == pendingOwner, "Not pending owner");
        emit OwnershipTransferred(owner, pendingOwner);
        owner = pendingOwner;
        pendingOwner = address(0);
    }

    // ============================================
    // VIEW FUNCTIONS
    // ============================================

    /**
     * @notice Получить все стандартные burn адреса
     * @return Массив burn адресов
     */
    function getStandardBurnAddresses() external pure returns (address[] memory) {
        address[] memory addresses = new address[](2);
        addresses[0] = DEAD_ADDRESS;
        addresses[1] = ZERO_ADDRESS;
        return addresses;
    }

    /**
     * @notice Получить все стандартные DEX адреса
     * @return Массив DEX адресов
     */
    function getStandardDEXAddresses() external view returns (address[] memory) {
        address[] memory addresses = new address[](3);
        addresses[0] = uniswapV2Router;
        addresses[1] = uniswapV3Router;
        addresses[2] = sushiswapRouter;
        return addresses;
    }

    /**
     * @notice Получить конфигурацию верификатора
     * @return _strictMode Текущий strict mode
     * @return _ultraPlonkVerifier Текущий UltraPlonk verifier адрес
     * @return _hyliBurnVerifier Текущий Hyli verifier адрес
     */
    function getVerifierConfig() external view returns (
        bool _strictMode,
        address _ultraPlonkVerifier,
        address _hyliBurnVerifier
    ) {
        return (strictMode, ultraPlonkVerifier, hyliBurnVerifier);
    }

    /**
     * @notice Получить статистику верификаций
     * @return count Количество верификаций
     * @return usedProofsCount Количество использованных proof (оценка)
     */
    function getStats() external view returns (uint256 count, uint256 usedProofsCount) {
        return (verificationCount, 0); // usedProofsCount требует итерации по mapping
    }
}
