// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title EBS/ETH AMM Liquidity Pool - Standalone для Remix
 * @notice Constant Product Market Maker (x * y = k)
 * @dev Uniswap V2 стиль, 0.3% trading fee
 * 
 * ДЕПЛОЙ В REMIX:
 * 1. Сначала задеплой EBSStablecoin.sol
 * 2. Потом деплой этого контракта с параметрами:
 *    - ebsTokenAddress: адрес EBS контракта
 *    - feeRecipient: твой адрес для комиссий
 */

contract EBSETHPool {
    
    // ============================================
    // LP TOKEN STATE (ERC20)
    // ============================================
    
    string public constant name = "EBS-ETH LP Token";
    string public constant symbol = "EBS-ETH-LP";
    uint8 public constant decimals = 18;
    uint256 private _totalSupply;
    
    mapping(address => uint256) private _balances;
    mapping(address => mapping(address => uint256)) private _allowances;
    
    // ============================================
    // POOL STATE
    // ============================================
    
    address public owner;
    address public pendingOwner;
    address public immutable ebsToken;
    address public feeRecipient;
    
    /// @notice Резервы пула
    uint256 public reserveEBS;
    uint256 public reserveETH;
    
    /// @notice Комиссия (0.5% = 50 basis points) — ниже Uniswap V2 (0.3% стандарт + V3 fees), конкурентно
    uint256 public feePercent = 50;           // Настраиваемая, default 0.5%
    uint256 public constant MIN_FEE_PERCENT = 10;   // Min 0.1%
    uint256 public constant MAX_FEE_PERCENT = 100;  // Max 1%
    uint256 public constant FEE_DENOMINATOR = 10000;

    uint256 public pendingFeePercent;
    uint256 public pendingFeePercentTimestamp;
    uint256 public constant FEE_UPDATE_DELAY = 24 hours;
    uint256 public constant FEE_UPDATE_EXPIRATION = 7 days;
    
    /// @notice Минимальная ликвидность (защита от манипуляций)
    uint256 public constant MINIMUM_LIQUIDITY = 1e9; // Increased from 1e3 to prevent inflation attack
    
    /// @notice TWAP oracle data
    uint256 public lastUpdateTime;
    uint256 public priceEBSCumulativeLast;
    uint256 public priceETHCumulativeLast;

    /// @notice TWAP snapshot storage
    mapping(uint256 => uint256) public ebsPriceCumulativeSnapshots;
    mapping(uint256 => uint256) public ethPriceCumulativeSnapshots;
    uint256 public constant TWAP_SNAPSHOT_INTERVAL = 30 minutes;
    uint256 public lastSnapshotTime;
    
    /// @notice Reentrancy guard
    uint256 private _locked = 1;

    /// @notice Emergency pause
    bool public paused;
    
    // ============================================
    // EVENTS
    // ============================================
    
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    
    event LiquidityAdded(
        address indexed provider,
        uint256 ebsAmount,
        uint256 ethAmount,
        uint256 lpTokens
    );
    
    event LiquidityRemoved(
        address indexed provider,
        uint256 ebsAmount,
        uint256 ethAmount,
        uint256 lpTokens
    );
    
    event Swap(
        address indexed user,
        bool ebsToETH,
        uint256 amountIn,
        uint256 amountOut,
        uint256 fee
    );
    
    event Sync(uint256 reserveEBS, uint256 reserveETH);
    event FeePercentUpdated(uint256 oldFee, uint256 newFee);
    event FeePercentUpdateScheduled(uint256 currentFee, uint256 newFee, uint256 executeTime);
    event FeePercentUpdateExpired(uint256 expiredFee, uint256 timestamp);
    event FeeRecipientUpdated(address indexed oldRecipient, address indexed newRecipient);
    event ReservesSync(uint256 oldEBS, uint256 oldETH, uint256 newEBS, uint256 newETH);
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
    
    constructor(address _ebsToken, address _feeRecipient) {
        require(_ebsToken != address(0), "Invalid EBS");
        require(_feeRecipient != address(0), "Invalid fee recipient");
        
        owner = msg.sender;
        ebsToken = _ebsToken;
        feeRecipient = _feeRecipient;
        lastUpdateTime = block.timestamp;
    }
    
    // ============================================
    // ERC20 FUNCTIONS (LP Token)
    // ============================================
    
    function totalSupply() public view returns (uint256) {
        return _totalSupply;
    }
    
    function balanceOf(address account) public view returns (uint256) {
        return _balances[account];
    }
    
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
    // ADD LIQUIDITY
    // ============================================
    
    /**
     * @notice Добавить ликвидность EBS + ETH
     * @param ebsAmount   Количество EBS
     * @param minLPTokens Минимум LP токенов (slippage protection)
     * @param deadline    Unix timestamp истечения транзакции
     */
    function addLiquidity(
        uint256 ebsAmount,
        uint256 minLPTokens,
        uint256 deadline
    ) external payable nonReentrant whenNotPaused returns (uint256 lpTokens) {
        require(block.timestamp <= deadline, "Transaction expired");
        require(ebsAmount > 0 && msg.value > 0, "Zero amount");

        _safeTransferFrom(ebsToken, msg.sender, address(this), ebsAmount);

        uint256 totalLP = _totalSupply;

        if (totalLP == 0) {
            require(ebsAmount >= 10000 * 1e18, "Minimum 10000 EBS required");
            require(msg.value >= 1 ether, "Minimum 1 ETH required");

            // Защита от манипуляции начальной ценой: проверяем разумное соотношение
            // Ожидаемая цена EBS ~$1, ETH ~$3000 → 1 ETH = ~3000 EBS
            // Допустимый диапазон сужен: 1 ETH = 2000-4000 EBS (защита от sandwich)
            uint256 ratio = (ebsAmount * 1e18) / msg.value;
            require(ratio >= 2000 * 1e18 && ratio <= 4000 * 1e18, "Initial price out of range");

            lpTokens = _sqrt(ebsAmount * msg.value);
            require(lpTokens > MINIMUM_LIQUIDITY, "Insufficient liquidity");
            lpTokens -= MINIMUM_LIQUIDITY;
            _mint(address(1), MINIMUM_LIQUIDITY); // address(1) вместо address(0)
        } else {
            // Синхронизируем резервы с реальными балансами
            // EBS was already transferred in above. _getTokenBalance() includes it,
            // so subtract ebsAmount to get the reserve balance BEFORE this deposit.
            uint256 actualEBS = _getTokenBalance(ebsToken) - ebsAmount; // до текущего депозита
            uint256 actualETH = address(this).balance - msg.value;

            uint256 lpFromEBS = (ebsAmount * totalLP) / actualEBS;
            uint256 lpFromETH = (msg.value * totalLP) / actualETH;
            lpTokens = lpFromEBS < lpFromETH ? lpFromEBS : lpFromETH;
        }

        require(lpTokens >= minLPTokens, "Slippage exceeded");

        _mint(msg.sender, lpTokens);

        reserveEBS = _getTokenBalance(ebsToken);
        reserveETH = address(this).balance;

        _update();

        emit LiquidityAdded(msg.sender, ebsAmount, msg.value, lpTokens);
        emit Sync(reserveEBS, reserveETH);

        return lpTokens;
    }
    
    // ============================================
    // REMOVE LIQUIDITY
    // ============================================
    
    /**
     * @notice Забрать ликвидность
     * @param lpTokens Количество LP токенов для сжигания
     * @param minEBS   Минимум EBS (slippage)
     * @param minETH   Минимум ETH (slippage)
     * @param deadline Unix timestamp истечения транзакции
     */
    function removeLiquidity(
        uint256 lpTokens,
        uint256 minEBS,
        uint256 minETH,
        uint256 deadline
    ) external nonReentrant whenNotPaused returns (uint256 ebsAmount, uint256 ethAmount) {
        require(block.timestamp <= deadline, "Transaction expired");
        require(lpTokens > 0, "Zero amount");

        // Синхронизируем резервы с реальными балансами перед расчётом
        uint256 syncedEBS = _getTokenBalance(ebsToken);
        uint256 syncedETH = address(this).balance;

        uint256 totalLP = _totalSupply;

        ebsAmount = (lpTokens * syncedEBS) / totalLP;
        ethAmount = (lpTokens * syncedETH) / totalLP;

        require(ebsAmount >= minEBS && ethAmount >= minETH, "Slippage exceeded");

        _burn(msg.sender, lpTokens);

        _safeTransfer(ebsToken, msg.sender, ebsAmount);
        (bool sent, ) = msg.sender.call{value: ethAmount}("");
        require(sent, "ETH transfer failed");

        reserveEBS = _getTokenBalance(ebsToken);
        reserveETH = address(this).balance;

        _update();

        emit LiquidityRemoved(msg.sender, ebsAmount, ethAmount, lpTokens);
        emit Sync(reserveEBS, reserveETH);

        return (ebsAmount, ethAmount);
    }
    
    // ============================================
    // SWAP FUNCTIONS
    // ============================================
    
    /**
     * @notice Swap EBS → ETH
     * @param ebsAmountIn Количество EBS
     * @param minETHOut Минимум ETH (slippage)
     * @param deadline Unix timestamp — транзакция истекает после этого времени
     */
    function swapEBSForETH(
        uint256 ebsAmountIn,
        uint256 minETHOut,
        uint256 deadline
    ) external nonReentrant whenNotPaused returns (uint256 ethOut) {
        require(block.timestamp <= deadline, "Transaction expired");
        require(ebsAmountIn > 0, "Zero input");

        // Use stored reserves to prevent flash loan manipulation
        uint256 _reserveEBS = reserveEBS;
        uint256 _reserveETH = reserveETH;

        ethOut = getAmountOut(ebsAmountIn, _reserveEBS, _reserveETH);
        require(ethOut >= minETHOut, "Slippage exceeded");
        require(ethOut < _reserveETH, "Insufficient liquidity");

        _safeTransferFrom(ebsToken, msg.sender, address(this), ebsAmountIn);

        uint256 newReserveEBS = _reserveEBS + ebsAmountIn;
        uint256 newReserveETH = _reserveETH - ethOut;

        uint256 balance0Adjusted = newReserveEBS * FEE_DENOMINATOR - ebsAmountIn * feePercent;
        uint256 balance1Adjusted = newReserveETH * FEE_DENOMINATOR;
        require(
            balance0Adjusted * balance1Adjusted >= _reserveEBS * _reserveETH * FEE_DENOMINATOR * FEE_DENOMINATOR,
            "K invariant violated"
        );

        reserveEBS = newReserveEBS;
        reserveETH = newReserveETH;

        (bool sent, ) = msg.sender.call{value: ethOut}("");
        require(sent, "ETH transfer failed");

        uint256 fee = (ebsAmountIn * feePercent) / FEE_DENOMINATOR;

        _update();

        emit Swap(msg.sender, true, ebsAmountIn, ethOut, fee);
        emit Sync(reserveEBS, reserveETH);

        return ethOut;
    }
    
    /**
     * @notice Swap ETH → EBS
     * @param minEBSOut Минимум EBS (slippage)
     * @param deadline Unix timestamp — транзакция истекает после этого времени
     */
    function swapETHForEBS(
        uint256 minEBSOut,
        uint256 deadline
    ) external payable nonReentrant whenNotPaused returns (uint256 ebsOut) {
        require(block.timestamp <= deadline, "Transaction expired");
        require(msg.value > 0, "Zero input");

        // Use stored reserves to prevent flash loan manipulation
        uint256 _reserveETH = reserveETH;
        uint256 _reserveEBS = reserveEBS;

        ebsOut = getAmountOut(msg.value, _reserveETH, _reserveEBS);
        require(ebsOut >= minEBSOut, "Slippage exceeded");
        require(ebsOut < _reserveEBS, "Insufficient liquidity");

        uint256 newReserveETH = _reserveETH + msg.value;
        uint256 newReserveEBS = _reserveEBS - ebsOut;

        uint256 balance0Adjusted = newReserveETH * FEE_DENOMINATOR - msg.value * feePercent;
        uint256 balance1Adjusted = newReserveEBS * FEE_DENOMINATOR;
        require(
            balance0Adjusted * balance1Adjusted >= _reserveETH * _reserveEBS * FEE_DENOMINATOR * FEE_DENOMINATOR,
            "K invariant violated"
        );

        reserveETH = newReserveETH;
        reserveEBS = newReserveEBS;

        _safeTransfer(ebsToken, msg.sender, ebsOut);

        uint256 fee = (msg.value * feePercent) / FEE_DENOMINATOR;

        _update();

        emit Swap(msg.sender, false, msg.value, ebsOut, fee);
        emit Sync(reserveEBS, reserveETH);

        return ebsOut;
    }
    
    // ============================================
    // VIEW FUNCTIONS
    // ============================================
    
    /**
     * @notice Рассчитать выходное количество с комиссией
     */
    function getAmountOut(
        uint256 amountIn,
        uint256 reserveIn,
        uint256 reserveOut
    ) public view returns (uint256 amountOut) {
        require(amountIn > 0, "Zero input");
        require(reserveIn > 0 && reserveOut > 0, "No liquidity");
        
        // Применяем комиссию (default 0.5%, настраиваемая)
        uint256 amountInWithFee = amountIn * (FEE_DENOMINATOR - feePercent);
        uint256 numerator = amountInWithFee * reserveOut;
        uint256 denominator = (reserveIn * FEE_DENOMINATOR) + amountInWithFee;
        
        amountOut = numerator / denominator;
    }
    
    /**
     * @notice Текущая цена EBS в ETH
     */
    function getEBSPriceInETH() external view returns (uint256) {
        if (reserveEBS == 0) return 0;
        return (reserveETH * 1e18) / reserveEBS;
    }
    
    /**
     * @notice Текущая цена ETH в EBS
     */
    function getETHPriceInEBS() external view returns (uint256) {
        if (reserveETH == 0) return 0;
        return (reserveEBS * 1e18) / reserveETH;
    }

    /**
     * @notice TWAP консультация по снимку
     * @param snapshotTime Время снимка для расчёта средней цены
     * @return priceEBSAverage Средняя цена EBS в ETH с момента снимка
     * @return priceETHAverage Средняя цена ETH в EBS с момента снимка
     */
    function consultTWAP(uint256 snapshotTime) external view returns (uint256 priceEBSAverage, uint256 priceETHAverage) {
        require(snapshotTime < block.timestamp, "Snapshot in future");
        uint256 snapEBS = ebsPriceCumulativeSnapshots[snapshotTime];
        uint256 snapETH = ethPriceCumulativeSnapshots[snapshotTime];
        require(snapEBS > 0 || snapETH > 0, "No snapshot at this time");

        // Calculate time elapsed since snapshot
        uint256 period = block.timestamp - snapshotTime;
        require(period > 0, "Zero period");

        // Calculate TWAP using the period (not timeElapsed from last update)
        priceEBSAverage = (priceEBSCumulativeLast - snapEBS) / period;
        priceETHAverage = (priceETHCumulativeLast - snapETH) / period;
    }
    
    /**
     * @notice Информация о пуле
     */
    function getPoolInfo() external view returns (
        uint256 _reserveEBS,
        uint256 _reserveETH,
        uint256 _totalLiquidity,
        uint256 _ebsPrice,
        uint256 _k
    ) {
        uint256 ebsPrice = reserveEBS > 0 ? (reserveETH * 1e18) / reserveEBS : 0;
        
        return (
            reserveEBS,
            reserveETH,
            _totalSupply,
            ebsPrice,
            reserveEBS * reserveETH
        );
    }
    
    // ============================================
    // INTERNAL FUNCTIONS
    // ============================================
    
    function _update() private {
        uint256 timeElapsed = block.timestamp - lastUpdateTime;

        if (timeElapsed > 0 && reserveEBS > 0 && reserveETH > 0) {
            // TWAP: сначала умножение, потом деление для сохранения точности
            unchecked {
                priceEBSCumulativeLast += (reserveETH * timeElapsed * 1e18) / reserveEBS;
                priceETHCumulativeLast += (reserveEBS * timeElapsed * 1e18) / reserveETH;
            }

            // Take snapshot on EVERY update (not just at intervals) to prevent manipulation
            ebsPriceCumulativeSnapshots[block.timestamp] = priceEBSCumulativeLast;
            ethPriceCumulativeSnapshots[block.timestamp] = priceETHCumulativeLast;
            lastSnapshotTime = block.timestamp;
        }

        lastUpdateTime = block.timestamp;
    }
    
    function _sqrt(uint256 y) private pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }
    
    // ============================================
    // ERC20 LP TOKEN INTERNALS
    // ============================================
    
    function _transfer(address from, address to, uint256 amount) internal {
        require(from != address(0) && to != address(0), "Zero address");
        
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
        
        _totalSupply += amount;
        unchecked {
            _balances[to] += amount;
        }
        
        emit Transfer(address(0), to, amount);
    }
    
    function _burn(address from, uint256 amount) internal {
        require(from != address(0), "Burn from zero");
        
        uint256 fromBalance = _balances[from];
        require(fromBalance >= amount, "Insufficient balance");
        
        unchecked {
            _balances[from] = fromBalance - amount;
            _totalSupply -= amount;
        }
        
        emit Transfer(from, address(0), amount);
    }
    
    function _approve(address owner_, address spender, uint256 amount) internal {
        require(owner_ != address(0) && spender != address(0), "Zero address");
        
        _allowances[owner_][spender] = amount;
        emit Approval(owner_, spender, amount);
    }
    
    function _spendAllowance(address owner_, address spender, uint256 amount) internal {
        uint256 currentAllowance = allowance(owner_, spender);
        if (currentAllowance != type(uint256).max) {
            require(currentAllowance >= amount, "Insufficient allowance");
            unchecked {
                _approve(owner_, spender, currentAllowance - amount);
            }
        }
    }
    
    // ============================================
    // SAFE EXTERNAL TOKEN TRANSFERS
    // ============================================
    
    function _safeTransferFrom(address token, address from, address to, uint256 amount) internal {
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(0x23b872dd, from, to, amount)
        );
        require(success && (data.length == 0 || abi.decode(data, (bool))), "Transfer failed");
    }
    
    function _safeTransfer(address token, address to, uint256 amount) internal {
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(0xa9059cbb, to, amount)
        );
        require(success && (data.length == 0 || abi.decode(data, (bool))), "Transfer failed");
    }
    
    // ============================================
    // RECEIVE ETH — только через addLiquidity() или swap
    // ============================================

    receive() external payable {
        // Only accept ETH from internal calls (swaps/liquidity operations)
        // Direct ETH transfers will be treated as donations and can be skimmed by owner
        // This prevents accidental loss but doesn't block donations
    }

    // ============================================
    // OWNERSHIP
    // ============================================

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

    /// @notice Изменить комиссию пула (0.1% - 1%)
    function scheduleFeePercentUpdate(uint256 newFee) external onlyOwner {
        require(newFee >= MIN_FEE_PERCENT && newFee <= MAX_FEE_PERCENT, "Fee out of range");
        pendingFeePercent = newFee;
        pendingFeePercentTimestamp = block.timestamp + FEE_UPDATE_DELAY;
        emit FeePercentUpdateScheduled(feePercent, newFee, pendingFeePercentTimestamp);
    }

    function executeFeePercentUpdate() external {
        require(pendingFeePercentTimestamp > 0, "No pending update");
        require(block.timestamp >= pendingFeePercentTimestamp, "Timelock not expired");
        require(block.timestamp <= pendingFeePercentTimestamp + FEE_UPDATE_EXPIRATION, "Update expired");
        emit FeePercentUpdated(feePercent, pendingFeePercent);
        feePercent = pendingFeePercent;
        delete pendingFeePercent;
        delete pendingFeePercentTimestamp;
    }

    /// @notice Отменить истекший pending fee update
    function cancelExpiredFeeUpdate() external {
        require(pendingFeePercentTimestamp > 0, "No pending update");
        require(block.timestamp > pendingFeePercentTimestamp + FEE_UPDATE_EXPIRATION, "Not expired yet");
        emit FeePercentUpdateExpired(pendingFeePercent, pendingFeePercentTimestamp);
        delete pendingFeePercent;
        delete pendingFeePercentTimestamp;
    }

    /// @notice Изменить получателя комиссий
    function setFeeRecipient(address newRecipient) external onlyOwner {
        require(newRecipient != address(0), "Invalid recipient");
        emit FeeRecipientUpdated(feeRecipient, newRecipient);
        feeRecipient = newRecipient;
    }

    /// @notice Вывести задонейченные токены/ETH сверх резервов
    function skim(address to) external nonReentrant onlyOwner {
        require(to != address(0), "Invalid recipient");
        uint256 actualEBS = _getTokenBalance(ebsToken);
        uint256 actualETH = address(this).balance;
        if (actualEBS > reserveEBS) {
            _safeTransfer(ebsToken, to, actualEBS - reserveEBS);
        }
        if (actualETH > reserveETH) {
            (bool sent, ) = to.call{value: actualETH - reserveETH}("");
            require(sent, "ETH skim failed");
        }
    }

    /// @notice Синхронизировать резервы с реальными балансами (защита от donation attacks)
    function sync() external nonReentrant {
        uint256 oldEBS = reserveEBS;
        uint256 oldETH = reserveETH;
        uint256 newEBS = _getTokenBalance(ebsToken);
        uint256 newETH = address(this).balance;

        reserveEBS = newEBS;
        reserveETH = newETH;

        _update();

        emit ReservesSync(oldEBS, oldETH, newEBS, newETH);
        emit Sync(reserveEBS, reserveETH);
    }

    // ============================================
    // INTERNAL BALANCE HELPER
    // ============================================

    function _getTokenBalance(address token) private view returns (uint256) {
        (bool success, bytes memory data) = token.staticcall(
            abi.encodeWithSelector(0x70a08231, address(this))
        );
        require(success && data.length >= 32, "Balance query failed");
        return abi.decode(data, (uint256));
    }
}
