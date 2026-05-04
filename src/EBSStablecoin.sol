// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title EBS Stablecoin - Standalone для Remix
 * @notice Burn-to-Mint стейблкоин с интеграцией исторических данных
 * @dev Готов к деплою через Remix IDE + MetaMask на Sepolia
 */
contract EBSStablecoin {

    // ============================================
    // ERC20 STATE
    // ============================================

    string public constant name = "Ethereum Burn Stablecoin";
    string public constant symbol = "EBS";
    uint8 public constant decimals = 18;
    uint256 private _totalSupply;

    mapping(address => uint256) private _balances;
    mapping(address => mapping(address => uint256)) private _allowances;

    // ============================================
    // BURN PROTOCOL STATE
    // ============================================

    address public owner;
    address public pendingOwner;
    address public feeRecipient;

    /// @notice Reentrancy guard
    uint256 private _locked = 1;

    /// @notice Emergency pause
    bool public paused;

    /// @notice Price update timelock (24 hours)
    uint256 public constant PRICE_UPDATE_DELAY = 24 hours;

    /// @notice Historical data of burned tokens
    struct HistoricalBurnData {
        uint256 uniswapV2Burned;
        uint256 uniswapV3Burned;
        uint256 curveBurned;
        uint256 deadAddressBurned;
        uint256 zeroAddressBurned;
        uint256 lastUpdate;
    }

    HistoricalBurnData public historicalData;
    HistoricalBurnData public pendingHistoricalData;
    uint256 public pendingHistoricalDataTimestamp;
    uint256 public constant HISTORICAL_UPDATE_DELAY = 48 hours;

    /// @notice Supported tokens for burn-to-mint
    mapping(address => bool) public approvedTokens;
    mapping(address => bool) public everApprovedTokens;
    mapping(address => uint256) public tokenPricesInETH;   // Цена в wei (18 decimals)
    mapping(address => uint8)   public tokenDecimals;      // Decimals каждого токена
    mapping(address => uint256) public tokenPriceTimestamps; // Время последнего обновления цены

    /// @notice Max price age (24 hours)
    uint256 public constant MAX_PRICE_AGE = 24 hours;

    /// @notice Circuit breaker: max price deviation (10%)
    uint256 public constant MAX_PRICE_DEVIATION = 1000; // basis points: 1000/10000

    /// @notice Expiration for pending updates (7 days after timelock)
    uint256 public constant PENDING_UPDATE_EXPIRATION = 7 days;

    /// @notice Timelock for price updates
    mapping(address => uint256) public pendingPriceUpdates;
    mapping(address => uint256) public pendingPriceTimestamps;

    /// @notice Параметры протокола
    uint256 public collateralRatio    = 12000; // 120%
    uint256 public protocolFee        = 45;    // 0.45%
    uint256 public historicalBonusRate = 1000; // 10%
    uint256 public constant MAX_HISTORICAL_BONUS_RATE = 1000; // 10%
    uint256 public constant MAX_HISTORICAL_INCREASE = 1000 * 1e18; // 1000 ETH max per update

    /// @notice Статистика
    uint256 public totalMinted;
    uint256 public totalBurnedByUsers;
    uint256 public historicalBurnValue;

    /// @notice Максимальный supply EBS (100M)
    uint256 public constant MAX_SUPPLY = 100_000_000 * 1e18;

    /// @notice Минимальная сумма сжигания (0.001 ETH эквивалент)
    uint256 public constant MIN_BURN_AMOUNT = 1e15;

    /// @notice Адреса сжигания
    address public constant DEAD_ADDRESS = 0x000000000000000000000000000000000000dEaD;

    /// @notice BurnVerifier contract address (immutable, required for security)
    address public immutable burnVerifier;

    /// @notice MultiSourceOracle для получения цен с консенсусом
    address public priceOracle;

    // ============================================
    // RATE LIMITING
    // ============================================

    /// @notice Максимальный mint за одну транзакцию (100K EBS)
    uint256 public constant MAX_MINT_PER_TX = 100_000 * 1e18;

    /// @notice Максимальный mint за час (1M EBS)
    uint256 public constant MAX_MINT_PER_HOUR = 1_000_000 * 1e18;

    /// @notice Объем mint за каждый час
    mapping(uint256 => uint256) public hourlyMintVolume;

    event RateLimitHit(address indexed user, uint256 amount, uint256 limit);
    event PriceOracleUpdated(address indexed oldOracle, address indexed newOracle);

    // ============================================
    // EVENTS
    // ============================================

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    event TokenBurned(
        address indexed user,
        address indexed token,
        uint256 tokenAmount,
        uint256 ebsMinted,
        uint256 fee,
        uint256 bonus
    );

    event HistoricalDataUpdated(
        uint256 uniswapV2,
        uint256 uniswapV3,
        uint256 curve,
        uint256 deadAddress,
        uint256 zeroAddress
    );
    event CircuitBreakerTriggered(
        address indexed token,
        uint256 oldPrice,
        uint256 newPrice,
        uint256 deviation
    );
    event PriceUpdateExpired(address indexed token, uint256 expiredPrice, uint256 timestamp);
    event CollateralRatioUpdateExpired(uint256 expiredRatio, uint256 timestamp);
    event ProtocolFeeUpdateExpired(uint256 expiredFee, uint256 timestamp);
    event HistoricalDataUpdateExpired(uint256 timestamp);

    event HistoricalDataUpdateScheduled(
        uint256 uniswapV2,
        uint256 uniswapV3,
        uint256 curve,
        uint256 deadAddress,
        uint256 zeroAddress,
        uint256 executeTime
    );

    event TokenApproved(address indexed token, uint256 priceInETH);
    event TokenRevoked(address indexed token);
    event PriceUpdateScheduled(address indexed token, uint256 newPrice, uint256 executeTime);
    event PriceUpdateExecuted(address indexed token, uint256 newPrice);
    event CollateralRatioUpdated(uint256 oldRatio, uint256 newRatio);
    event CollateralRatioScheduled(uint256 currentRatio, uint256 newRatio, uint256 executeTime);
    event ProtocolFeeUpdated(uint256 oldFee, uint256 newFee);
    event ProtocolFeeScheduled(uint256 currentFee, uint256 newFee, uint256 executeTime);
    event FeeRecipientUpdated(address indexed oldRecipient, address indexed newRecipient);
    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event Paused(address indexed by);
    event Unpaused(address indexed by);

    // ============================================
    // MODIFIERS
    // ============================================

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    modifier nonReentrant() {
        require(_locked == 1, "Reentrant call");
        _locked = 2;
        _;
        _locked = 1;
    }

    modifier whenNotPaused() {
        require(!paused, "Contract is paused");
        _;
    }

    // ============================================
    // CONSTRUCTOR
    // ============================================

    constructor(address _feeRecipient, address _burnVerifier) {
        require(_feeRecipient != address(0), "Invalid fee recipient");
        require(_burnVerifier != address(0), "BurnVerifier required");
        owner = msg.sender;
        feeRecipient = _feeRecipient;
        burnVerifier = _burnVerifier;
        // Все EBS минтятся только через burnToMint() с реальным обеспечением
    }

    // ============================================
    // ERC20 FUNCTIONS
    // ============================================

    function totalSupply() public view returns (uint256) { return _totalSupply; }

    function balanceOf(address account) public view returns (uint256) { return _balances[account]; }

    function transfer(address to, uint256 amount) public returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function allowance(address owner_, address spender) public view returns (uint256) {
        return _allowances[owner_][spender];
    }

    function approve(address spender, uint256 amount) public returns (bool) {
        _approve(msg.sender, spender, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        return true;
    }

    // ============================================
    // CORE BURN-TO-MINT LOGIC
    // ============================================

    /**
     * @notice Сжечь токен → получить EBS
     * @param token Адрес токена для сжигания
     * @param amount Количество токенов (в нативных decimals токена)
     * @param proof ZK proof bytes (требуется в strict mode)
     */
    function burnToMint(address token, uint256 amount, bytes calldata proof) external nonReentrant whenNotPaused returns (uint256 ebsMinted) {
        require(approvedTokens[token], "Token not approved");
        require(amount > 0, "Zero amount");

        uint256 priceInETH = _getPrice(token);

        uint8 tDecimals = tokenDecimals[token];
        require(tDecimals > 0, "Decimals not set");

        uint256 normalizedAmount = _normalize(amount, tDecimals);
        require(normalizedAmount >= MIN_BURN_AMOUNT, "Amount below minimum");

        uint256 grossEBS = (normalizedAmount * priceInETH * 10000) / (collateralRatio * 1e18);
        uint256 fee = (grossEBS * protocolFee) / 10000;
        ebsMinted = grossEBS - fee;

        if (historicalBurnValue > 0) {
            ebsMinted += (ebsMinted * historicalBonusRate) / 10000;
        }

        require(_totalSupply + ebsMinted + fee <= MAX_SUPPLY, "Exceeds max supply");

        uint256 currentHour = block.timestamp / 1 hours;
        require(ebsMinted <= MAX_MINT_PER_TX, "Exceeds max mint per tx");
        require(hourlyMintVolume[currentHour] + ebsMinted <= MAX_MINT_PER_HOUR, "Hourly mint limit exceeded");

        // CEI PATTERN: Effects BEFORE Interactions, but Interactions BEFORE Mint
        // 1. UPDATE STATE (Effects)
        totalBurnedByUsers += amount;
        totalMinted += ebsMinted;
        hourlyMintVolume[currentHour] += ebsMinted;

        // 2. INTERACT WITH EXTERNAL CONTRACTS (before mint to prevent reentrancy)
        _safeTransferFrom(token, msg.sender, address(this), amount);
        _safeTransfer(token, DEAD_ADDRESS, amount);

        // 3. MINT (after interactions for security)
        _mint(msg.sender, ebsMinted);
        if (fee > 0) _mint(feeRecipient, fee);

        // 4. VERIFY BURN (last - can fail without draining funds)
        _verifyBurn(token, amount, proof);

        emit TokenBurned(msg.sender, token, amount, ebsMinted, fee, 0);
        return ebsMinted;
    }

    /**
     * @notice Получить цену токена из оракула или локального хранилища
     */
    function _getPrice(address token) internal view returns (uint256) {
        if (priceOracle != address(0)) {
            (bool success, bytes memory data) = priceOracle.staticcall(
                abi.encodeWithSignature("getValidatedPrice(address)", token)
            );
            if (success && data.length == 32) {
                uint256 oraclePrice = abi.decode(data, (uint256));
                require(oraclePrice > 0, "Oracle price is zero");
                return oraclePrice;
            }
        }
        uint256 price = tokenPricesInETH[token];
        require(price > 0, "Price not set");
        require(block.timestamp - tokenPriceTimestamps[token] <= MAX_PRICE_AGE, "Price too stale");
        return price;
    }

    /**
     * @notice Верифицировать burn через BurnVerifier
     */
    function _verifyBurn(address token, uint256 amount, bytes calldata proof) internal {
        (bool success, bytes memory data) = burnVerifier.call(
            abi.encodeWithSignature(
                "verifyBurnWithProof(address,address,uint256,uint256,bytes)",
                msg.sender, token, amount, block.number, proof
            )
        );
        if (!success) {
            (success, data) = burnVerifier.call(
                abi.encodeWithSignature(
                    "verifyBurn(address,address,uint256,uint256)",
                    msg.sender, token, amount, block.number
                )
            );
        }
        require(success, "Verifier call failed");
        require(data.length == 32, "Invalid return data");
        require(abi.decode(data, (bool)), "Burn verification failed");
    }

    /**
     * @notice Расчёт количества EBS (view функция)
     */
    function calculateMint(address token, uint256 amount) external view returns (
        uint256 ebsAmount,
        uint256 fee,
        uint256 bonus
    ) {
        require(approvedTokens[token], "Token not approved");

        uint8 tDecimals = tokenDecimals[token];
        require(tDecimals > 0, "Decimals not set");

        uint256 normalizedAmount = _normalize(amount, tDecimals);
        uint256 valueInETH = (normalizedAmount * tokenPricesInETH[token]) / 1e18;
        uint256 grossEBS = (valueInETH * 10000) / collateralRatio;

        fee = (grossEBS * protocolFee) / 10000;
        ebsAmount = grossEBS - fee;

        if (historicalBurnValue > 0) {
            bonus = (ebsAmount * historicalBonusRate) / 10000;
            ebsAmount += bonus;
        }

        return (ebsAmount, fee, bonus);
    }

    // ============================================
    // ИСТОРИЧЕСКИЕ ДАННЫЕ
    // ============================================

    function scheduleHistoricalDataUpdate(
        uint256 uniswapV2,
        uint256 uniswapV3,
        uint256 curve,
        uint256 deadAddr,
        uint256 zeroAddr
    ) external onlyOwner {
        // Исторические данные могут только расти
        require(uniswapV2 >= historicalData.uniswapV2Burned, "Cannot decrease uniswapV2");
        require(uniswapV3 >= historicalData.uniswapV3Burned, "Cannot decrease uniswapV3");
        require(curve    >= historicalData.curveBurned,      "Cannot decrease curve");
        require(deadAddr >= historicalData.deadAddressBurned,"Cannot decrease deadAddr");
        require(zeroAddr >= historicalData.zeroAddressBurned,"Cannot decrease zeroAddr");

        // Защита от manipulation: максимальное увеличение за один update
        require(uniswapV2 <= historicalData.uniswapV2Burned + MAX_HISTORICAL_INCREASE, "UniswapV2 increase too large");
        require(uniswapV3 <= historicalData.uniswapV3Burned + MAX_HISTORICAL_INCREASE, "UniswapV3 increase too large");
        require(curve    <= historicalData.curveBurned + MAX_HISTORICAL_INCREASE,      "Curve increase too large");
        require(deadAddr <= historicalData.deadAddressBurned + MAX_HISTORICAL_INCREASE,"DeadAddr increase too large");
        require(zeroAddr <= historicalData.zeroAddressBurned + MAX_HISTORICAL_INCREASE,"ZeroAddr increase too large");

        pendingHistoricalData = HistoricalBurnData({
            uniswapV2Burned:    uniswapV2,
            uniswapV3Burned:    uniswapV3,
            curveBurned:        curve,
            deadAddressBurned:  deadAddr,
            zeroAddressBurned:  zeroAddr,
            lastUpdate:         block.timestamp
        });

        pendingHistoricalDataTimestamp = block.timestamp + HISTORICAL_UPDATE_DELAY;

        emit HistoricalDataUpdateScheduled(
            uniswapV2, uniswapV3, curve, deadAddr, zeroAddr,
            pendingHistoricalDataTimestamp
        );
    }

    function executeHistoricalDataUpdate() external {
        require(pendingHistoricalDataTimestamp > 0, "No pending update");
        require(block.timestamp >= pendingHistoricalDataTimestamp, "Timelock not expired");
        require(block.timestamp <= pendingHistoricalDataTimestamp + PENDING_UPDATE_EXPIRATION, "Update expired");

        historicalData = pendingHistoricalData;
        historicalBurnValue = _calculateHistoricalValue();

        delete pendingHistoricalDataTimestamp;

        emit HistoricalDataUpdated(
            historicalData.uniswapV2Burned,
            historicalData.uniswapV3Burned,
            historicalData.curveBurned,
            historicalData.deadAddressBurned,
            historicalData.zeroAddressBurned
        );
    }

    /// @notice Отменить истекший pending historical data update
    function cancelExpiredHistoricalDataUpdate() external {
        require(pendingHistoricalDataTimestamp > 0, "No pending update");
        require(block.timestamp > pendingHistoricalDataTimestamp + PENDING_UPDATE_EXPIRATION, "Not expired yet");
        emit HistoricalDataUpdateExpired(pendingHistoricalDataTimestamp);
        delete pendingHistoricalData;
        delete pendingHistoricalDataTimestamp;
    }

    function getHistoricalData() external view returns (
        uint256 uniswapV2, uint256 uniswapV3, uint256 curve,
        uint256 deadAddr, uint256 zeroAddr, uint256 lastUpdate, uint256 totalValue
    ) {
        return (
            historicalData.uniswapV2Burned,
            historicalData.uniswapV3Burned,
            historicalData.curveBurned,
            historicalData.deadAddressBurned,
            historicalData.zeroAddressBurned,
            historicalData.lastUpdate,
            historicalBurnValue
        );
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /**
     * @notice Одобрить токен для burning
     * @param token    Адрес токена
     * @param priceInETH Цена в wei (18 decimals)
     * @param tDecimals  Decimals токена (6 для USDC, 8 для WBTC, 18 для WETH/LINK)
     */
    function approveToken(address token, uint256 priceInETH, uint8 tDecimals) external onlyOwner {
        require(token != address(0), "Invalid token");
        require(priceInETH > 0, "Invalid price");
        require(tDecimals > 0 && tDecimals <= 18, "Invalid decimals");

        // Валидируем decimals против реального значения токена
        (bool success, bytes memory data) = token.staticcall(abi.encodeWithSelector(0x313ce567));
        if (success && data.length >= 32) {
            uint8 actualDecimals = abi.decode(data, (uint8));
            require(actualDecimals == tDecimals, "Decimals mismatch with token");
        }

        tokenDecimals[token] = tDecimals;

        // Mark as ever approved for rescueToken protection
        everApprovedTokens[token] = true;

        // Все токены (новые и существующие) проходят через timelock для консистентности
        pendingPriceUpdates[token] = priceInETH;
        pendingPriceTimestamps[token] = block.timestamp + PRICE_UPDATE_DELAY;

        // Initialize timestamp to prevent staleness check failure on first use
        if (tokenPriceTimestamps[token] == 0) {
            tokenPriceTimestamps[token] = block.timestamp;
        }

        // Токен становится approved только после executePriceUpdate
        if (tokenPricesInETH[token] == 0) {
            emit TokenApproved(token, priceInETH);
        }
        emit PriceUpdateScheduled(token, priceInETH, block.timestamp + PRICE_UPDATE_DELAY);
    }

    /**
     * @notice Выполнить отложенное обновление цены (после 24ч timelock)
     * @dev Circuit breaker: автоматически паузит контракт при отклонении >10%
     * @dev Owner-only to prevent front-running attacks
     */
    function executePriceUpdate(address token) external onlyOwner {
        require(pendingPriceTimestamps[token] > 0, "No pending update");
        require(block.timestamp >= pendingPriceTimestamps[token], "Timelock not expired");
        require(block.timestamp <= pendingPriceTimestamps[token] + PENDING_UPDATE_EXPIRATION, "Update expired");

        uint256 newPrice = pendingPriceUpdates[token];
        uint256 oldPrice = tokenPricesInETH[token];

        // Circuit breaker: проверка отклонения цены
        if (oldPrice > 0) {
            uint256 deviation;
            if (newPrice > oldPrice) {
                deviation = ((newPrice - oldPrice) * 10000) / oldPrice;
            } else {
                deviation = ((oldPrice - newPrice) * 10000) / oldPrice;
            }

            // Если отклонение >10%, активировать circuit breaker
            if (deviation > MAX_PRICE_DEVIATION) {
                paused = true;
                emit Paused(msg.sender);
                emit CircuitBreakerTriggered(token, oldPrice, newPrice, deviation);
                // Не применяем обновление цены, требуется ручное вмешательство owner
                return;
            }
        }

        tokenPricesInETH[token] = newPrice;
        tokenPriceTimestamps[token] = block.timestamp; // Обновляем timestamp

        // Активируем токен после первого обновления цены
        approvedTokens[token] = true;

        delete pendingPriceUpdates[token];
        delete pendingPriceTimestamps[token];

        emit PriceUpdateExecuted(token, newPrice);
    }

    /// @notice Отменить истекший pending price update
    function cancelExpiredPriceUpdate(address token) external {
        require(pendingPriceTimestamps[token] > 0, "No pending update");
        require(block.timestamp > pendingPriceTimestamps[token] + PENDING_UPDATE_EXPIRATION, "Not expired yet");
        emit PriceUpdateExpired(token, pendingPriceUpdates[token], pendingPriceTimestamps[token]);
        delete pendingPriceUpdates[token];
        delete pendingPriceTimestamps[token];
    }

    /**
     * @notice Запланировать обновление цены токена (с timelock и проверкой изменения)
     */
    function updateTokenPrice(address token, uint256 newPriceInETH) external onlyOwner {
        require(approvedTokens[token], "Token not approved");
        require(newPriceInETH > 0, "Invalid price");

        uint256 currentPrice = tokenPricesInETH[token];
        if (currentPrice > 0) {
            // Максимальное изменение цены: -50% / +50%
            uint256 maxPrice = (currentPrice * 15000) / 10000;
            uint256 minPrice = (currentPrice * 5000)  / 10000;
            require(newPriceInETH <= maxPrice && newPriceInETH >= minPrice, "Price change too large");
        }

        pendingPriceUpdates[token] = newPriceInETH;
        pendingPriceTimestamps[token] = block.timestamp + PRICE_UPDATE_DELAY;

        emit PriceUpdateScheduled(token, newPriceInETH, block.timestamp + PRICE_UPDATE_DELAY);
    }

    function revokeToken(address token) external onlyOwner {
        approvedTokens[token] = false;
        tokenPricesInETH[token] = 0;
        tokenDecimals[token] = 0;
        delete pendingPriceUpdates[token];
        delete pendingPriceTimestamps[token];
        emit TokenRevoked(token);
    }

    /// @notice Pending collateral ratio update (timelock protection)
    uint256 public pendingCollateralRatio;
    uint256 public pendingCollateralRatioTimestamp;

    function setCollateralRatio(uint256 newRatio) external onlyOwner {
        require(newRatio >= 12000 && newRatio <= 20000, "Ratio must be 120%-200%");
        pendingCollateralRatio = newRatio;
        pendingCollateralRatioTimestamp = block.timestamp + PRICE_UPDATE_DELAY;
        emit CollateralRatioScheduled(collateralRatio, newRatio, block.timestamp + PRICE_UPDATE_DELAY);
    }

    function executeCollateralRatioUpdate() external {
        require(pendingCollateralRatioTimestamp > 0, "No pending update");
        require(block.timestamp >= pendingCollateralRatioTimestamp, "Timelock not expired");
        require(block.timestamp <= pendingCollateralRatioTimestamp + PENDING_UPDATE_EXPIRATION, "Update expired");
        uint256 oldRatio = collateralRatio;
        collateralRatio = pendingCollateralRatio;
        delete pendingCollateralRatio;
        delete pendingCollateralRatioTimestamp;
        emit CollateralRatioUpdated(oldRatio, collateralRatio);
    }

    /// @notice Отменить истекший pending collateral ratio update
    function cancelExpiredCollateralRatioUpdate() external {
        require(pendingCollateralRatioTimestamp > 0, "No pending update");
        require(block.timestamp > pendingCollateralRatioTimestamp + PENDING_UPDATE_EXPIRATION, "Not expired yet");
        emit CollateralRatioUpdateExpired(pendingCollateralRatio, pendingCollateralRatioTimestamp);
        delete pendingCollateralRatio;
        delete pendingCollateralRatioTimestamp;
    }

    /// @notice Pending protocol fee update (timelock protection)
    uint256 public pendingProtocolFee;
    uint256 public pendingProtocolFeeTimestamp;

    function setProtocolFee(uint256 newFee) external onlyOwner {
        require(newFee <= 500, "Fee too high");
        pendingProtocolFee = newFee;
        pendingProtocolFeeTimestamp = block.timestamp + PRICE_UPDATE_DELAY;
        emit ProtocolFeeScheduled(protocolFee, newFee, block.timestamp + PRICE_UPDATE_DELAY);
    }

    function executeProtocolFeeUpdate() external {
        require(pendingProtocolFeeTimestamp > 0, "No pending update");
        require(block.timestamp >= pendingProtocolFeeTimestamp, "Timelock not expired");
        require(block.timestamp <= pendingProtocolFeeTimestamp + PENDING_UPDATE_EXPIRATION, "Update expired");
        uint256 oldFee = protocolFee;
        protocolFee = pendingProtocolFee;
        delete pendingProtocolFee;
        delete pendingProtocolFeeTimestamp;
        emit ProtocolFeeUpdated(oldFee, protocolFee);
    }

    /// @notice Отменить истекший pending protocol fee update
    function cancelExpiredProtocolFeeUpdate() external {
        require(pendingProtocolFeeTimestamp > 0, "No pending update");
        require(block.timestamp > pendingProtocolFeeTimestamp + PENDING_UPDATE_EXPIRATION, "Not expired yet");
        emit ProtocolFeeUpdateExpired(pendingProtocolFee, pendingProtocolFeeTimestamp);
        delete pendingProtocolFee;
        delete pendingProtocolFeeTimestamp;
    }

    /// @notice Шаг 1: предложить нового владельца
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Invalid owner");
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    /// @notice Шаг 2: новый владелец принимает ownership
    function acceptOwnership() external {
        require(msg.sender == pendingOwner, "Not pending owner");
        emit OwnershipTransferred(owner, pendingOwner);
        owner = pendingOwner;
        pendingOwner = address(0);
    }

    function pause() external onlyOwner {
        require(!paused, "Already paused");
        paused = true;
        emit Paused(msg.sender);
    }

    function unpause() external onlyOwner {
        require(paused, "Not paused");
        paused = false;
        emit Unpaused(msg.sender);
    }

    function setFeeRecipient(address newRecipient) external onlyOwner {
        require(newRecipient != address(0), "Invalid recipient");
        emit FeeRecipientUpdated(feeRecipient, newRecipient);
        feeRecipient = newRecipient;
    }

    /**
     * @notice Установить адрес MultiSourceOracle для получения цен
     * @param _oracle Адрес контракта MultiSourceOracle
     */
    function setPriceOracle(address _oracle) external onlyOwner {
        emit PriceOracleUpdated(priceOracle, _oracle);
        priceOracle = _oracle;
    }

    function setHistoricalBonusRate(uint256 newRate) external onlyOwner {
        require(newRate <= MAX_HISTORICAL_BONUS_RATE, "Bonus rate too high");
        historicalBonusRate = newRate;
    }

    /// @notice Вывести случайно отправленные токены (не EBS, не approved burn tokens)
    function rescueToken(address token, address to, uint256 amount) external onlyOwner {
        require(to != address(0), "Invalid recipient");
        require(token != address(this), "Cannot rescue EBS");
        require(!everApprovedTokens[token], "Cannot rescue burn tokens");
        require(amount > 0, "Zero amount");
        _safeTransfer(token, to, amount);
    }

    function getProtocolStats() external view returns (
        uint256 supply,
        uint256 _totalMinted,
        uint256 _totalBurned,
        uint256 _historicalValue,
        uint256 _collateralRatio
    ) {
        return (_totalSupply, totalMinted, totalBurnedByUsers, historicalBurnValue, collateralRatio);
    }

    // ============================================
    // INTERNAL HELPERS
    // ============================================

    function _normalize(uint256 amount, uint8 tDecimals) internal pure returns (uint256) {
        require(tDecimals <= 18, "Decimals too high");
        if (tDecimals < 18) {
            // Gas-optimized: use switch instead of exponentiation
            if (tDecimals == 6)  return amount * 1000000000000;         // USDC, USDT
            if (tDecimals == 8)  return amount * 10000000000;           // WBTC
            if (tDecimals == 9)  return amount * 1000000000;            // Common 9-decimal tokens
            if (tDecimals == 12) return amount * 1000000;               // Some stablecoins
            if (tDecimals == 15) return amount * 1000;                  // Rare 15-decimal tokens
            // Fallback for other decimal values
            return amount * (10 ** (18 - tDecimals));
        }
        return amount;
    }

    /// @notice Weight applied to historical burn value (0.001 ETH per burned token)
    uint256 public constant HISTORICAL_WEIGHT_DENOMINATOR = 1000;

    function _calculateHistoricalValue() internal view returns (uint256) {
        uint256 totalBurned =
            historicalData.uniswapV2Burned +
            historicalData.uniswapV3Burned +
            historicalData.curveBurned +
            historicalData.deadAddressBurned +
            historicalData.zeroAddressBurned;
        // Each burned token contributes 0.001 ETH to historical value
        // This represents a conservative estimate of average burn token value
        return totalBurned / HISTORICAL_WEIGHT_DENOMINATOR;
    }

    function _transfer(address from, address to, uint256 amount) internal {
        require(from != address(0), "Transfer from zero");
        require(to != address(0), "Transfer to zero");
        uint256 fromBalance = _balances[from];
        require(fromBalance >= amount, "Insufficient balance");
        unchecked {
            _balances[from] = fromBalance - amount;
            _balances[to] += amount;
        }
        emit Transfer(from, to, amount);
    }

    function _mint(address to, uint256 amount) internal {
        require(to != address(0), "Mint to zero");
        require(_totalSupply + amount <= MAX_SUPPLY, "Exceeds max supply");
        _totalSupply += amount;
        unchecked { _balances[to] += amount; }
        emit Transfer(address(0), to, amount);
    }

    function _approve(address owner_, address spender, uint256 amount) internal {
        require(owner_ != address(0), "Approve from zero");
        require(spender != address(0), "Approve to zero");
        _allowances[owner_][spender] = amount;
        emit Approval(owner_, spender, amount);
    }

    function _spendAllowance(address owner_, address spender, uint256 amount) internal {
        uint256 currentAllowance = allowance(owner_, spender);
        if (currentAllowance != type(uint256).max) {
            require(currentAllowance >= amount, "Insufficient allowance");
            unchecked { _approve(owner_, spender, currentAllowance - amount); }
        }
    }

    function _safeTransferFrom(address token, address from, address to, uint256 amount) internal {
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(0x23b872dd, from, to, amount)
        );
        require(success && (data.length == 0 || abi.decode(data, (bool))), "TransferFrom failed");
    }

    function _safeTransfer(address token, address to, uint256 amount) internal {
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(0xa9059cbb, to, amount)
        );
        require(success && (data.length == 0 || abi.decode(data, (bool))), "Transfer failed");
    }

}
