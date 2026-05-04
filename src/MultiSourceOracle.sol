// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title MultiSourceOracle
 * @notice Multi-source price oracle with 2-of-3 consensus validation
 * @dev Integrates Chainlink, NodeReal, and Nodit for price feeds
 *
 * SECURITY FEATURES:
 * - Requires minimum 2 out of 3 sources to agree
 * - Maximum 1% deviation between sources
 * - 1-hour price freshness requirement
 * - Circuit breaker for anomalies
 * - Timelock for price updates (24 hours)
 */
contract MultiSourceOracle {

    // ============================================
    // STATE
    // ============================================

    address public owner;
    address public pendingOwner;

    /// @notice Price data from multiple sources
    struct PriceData {
        uint256 chainlinkPrice;      // Price from Chainlink
        uint256 noderealPrice;       // Price from NodeReal
        uint256 noditPrice;          // Price from Nodit
        uint256 timestamp;           // Last update time
        bool chainlinkActive;        // Is Chainlink source active
        bool noderealActive;         // Is NodeReal source active
        bool noditActive;            // Is Nodit source active
    }

    /// @notice Token address => Price data
    mapping(address => PriceData) public prices;

    /// @notice Pending price updates (timelock)
    mapping(address => PriceData) public pendingPrices;
    mapping(address => uint256) public pendingPriceTimestamps;

    /// @notice Constants
    uint256 public constant MAX_PRICE_DEVIATION = 100;      // 1% (basis points)
    uint256 public constant MIN_SOURCES = 2;                // Minimum 2 of 3
    uint256 public constant MAX_PRICE_AGE = 1 hours;        // Maximum price age
    uint256 public constant PRICE_UPDATE_DELAY = 24 hours;  // Timelock delay
    uint256 public constant PENDING_UPDATE_EXPIRATION = 7 days;

    /// @notice Emergency pause
    bool public paused;

    // ============================================
    // EVENTS
    // ============================================

    event PriceUpdateScheduled(
        address indexed token,
        uint256 chainlinkPrice,
        uint256 noderealPrice,
        uint256 noditPrice,
        uint256 executeTime
    );

    event PriceUpdateExecuted(
        address indexed token,
        uint256 validatedPrice,
        uint256 sourcesUsed
    );

    event CircuitBreakerTriggered(
        address indexed token,
        string reason,
        uint256 deviation
    );

    event SourceStatusChanged(
        address indexed token,
        string source,
        bool active
    );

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

    modifier whenNotPaused() {
        require(!paused, "Contract is paused");
        _;
    }

    // ============================================
    // CONSTRUCTOR
    // ============================================

    constructor() {
        owner = msg.sender;
    }

    // ============================================
    // PRICE UPDATE FUNCTIONS
    // ============================================

    /**
     * @notice Schedule a price update (with timelock)
     * @param token Token address
     * @param chainlinkPrice Price from Chainlink (18 decimals)
     * @param noderealPrice Price from NodeReal (18 decimals)
     * @param noditPrice Price from Nodit (18 decimals)
     * @param chainlinkActive Is Chainlink source active
     * @param noderealActive Is NodeReal source active
     * @param noditActive Is Nodit source active
     */
    function schedulePriceUpdate(
        address token,
        uint256 chainlinkPrice,
        uint256 noderealPrice,
        uint256 noditPrice,
        bool chainlinkActive,
        bool noderealActive,
        bool noditActive
    ) external onlyOwner whenNotPaused {
        require(token != address(0), "Invalid token");

        // Count active sources
        uint256 activeSources = 0;
        if (chainlinkActive && chainlinkPrice > 0) activeSources++;
        if (noderealActive && noderealPrice > 0) activeSources++;
        if (noditActive && noditPrice > 0) activeSources++;

        require(activeSources >= MIN_SOURCES, "Insufficient active sources");

        // Store pending update
        pendingPrices[token] = PriceData({
            chainlinkPrice: chainlinkPrice,
            noderealPrice: noderealPrice,
            noditPrice: noditPrice,
            timestamp: block.timestamp,
            chainlinkActive: chainlinkActive,
            noderealActive: noderealActive,
            noditActive: noditActive
        });

        pendingPriceTimestamps[token] = block.timestamp + PRICE_UPDATE_DELAY;

        emit PriceUpdateScheduled(
            token,
            chainlinkPrice,
            noderealPrice,
            noditPrice,
            block.timestamp + PRICE_UPDATE_DELAY
        );
    }

    /**
     * @notice Execute pending price update (after timelock)
     * @param token Token address
     */
    function executePriceUpdate(address token) external whenNotPaused {
        require(pendingPriceTimestamps[token] > 0, "No pending update");
        require(block.timestamp >= pendingPriceTimestamps[token], "Timelock not expired");
        require(
            block.timestamp <= pendingPriceTimestamps[token] + PENDING_UPDATE_EXPIRATION,
            "Update expired"
        );

        PriceData memory pending = pendingPrices[token];

        // Validate price consensus
        (uint256 validatedPrice, uint256 sourcesUsed) = _validatePriceConsensus(pending);

        // Check for anomalies (circuit breaker)
        PriceData memory current = prices[token];
        if (current.timestamp > 0) {
            uint256 oldPrice = _getValidatedPrice(current);
            if (oldPrice > 0) {
                uint256 deviation = validatedPrice > oldPrice ?
                    ((validatedPrice - oldPrice) * 10000) / oldPrice :
                    ((oldPrice - validatedPrice) * 10000) / oldPrice;

                // If deviation > 10%, trigger circuit breaker
                if (deviation > 1000) { // 10%
                    paused = true;
                    emit Paused(msg.sender);
                    emit CircuitBreakerTriggered(token, "Price deviation > 10%", deviation);
                    return;
                }
            }
        }

        // Apply update
        prices[token] = pending;
        prices[token].timestamp = block.timestamp;

        delete pendingPrices[token];
        delete pendingPriceTimestamps[token];

        emit PriceUpdateExecuted(token, validatedPrice, sourcesUsed);
    }

    /**
     * @notice Cancel expired pending update
     */
    function cancelExpiredPriceUpdate(address token) external {
        require(pendingPriceTimestamps[token] > 0, "No pending update");
        require(
            block.timestamp > pendingPriceTimestamps[token] + PENDING_UPDATE_EXPIRATION,
            "Not expired yet"
        );

        delete pendingPrices[token];
        delete pendingPriceTimestamps[token];
    }

    // ============================================
    // PRICE QUERY FUNCTIONS
    // ============================================

    /**
     * @notice Get validated price with multi-source consensus
     * @param token Token address
     * @return validatedPrice Consensus price (18 decimals)
     */
    function getValidatedPrice(address token) external view returns (uint256 validatedPrice) {
        PriceData memory data = prices[token];
        require(data.timestamp > 0, "Price not set");
        require(block.timestamp - data.timestamp <= MAX_PRICE_AGE, "Price too stale");

        (validatedPrice, ) = _validatePriceConsensus(data);
        return validatedPrice;
    }

    /**
     * @notice Get price data for a token
     */
    function getPriceData(address token) external view returns (
        uint256 chainlinkPrice,
        uint256 noderealPrice,
        uint256 noditPrice,
        uint256 timestamp,
        bool chainlinkActive,
        bool noderealActive,
        bool noditActive
    ) {
        PriceData memory data = prices[token];
        return (
            data.chainlinkPrice,
            data.noderealPrice,
            data.noditPrice,
            data.timestamp,
            data.chainlinkActive,
            data.noderealActive,
            data.noditActive
        );
    }

    // ============================================
    // INTERNAL VALIDATION
    // ============================================

    /**
     * @notice Validate price consensus from multiple sources
     * @dev Requires minimum 2 of 3 sources with max 1% deviation
     */
    function _validatePriceConsensus(PriceData memory data)
        internal
        pure
        returns (uint256 validatedPrice, uint256 sourcesUsed)
    {
        uint256 totalPrice = 0;
        uint256 activeCount = 0;

        // Collect active prices
        if (data.chainlinkActive && data.chainlinkPrice > 0) {
            totalPrice += data.chainlinkPrice;
            activeCount++;
        }
        if (data.noderealActive && data.noderealPrice > 0) {
            totalPrice += data.noderealPrice;
            activeCount++;
        }
        if (data.noditActive && data.noditPrice > 0) {
            totalPrice += data.noditPrice;
            activeCount++;
        }

        require(activeCount >= MIN_SOURCES, "Insufficient price sources");

        // Calculate average price
        uint256 avgPrice = totalPrice / activeCount;

        // Validate deviation for each active source
        if (data.chainlinkActive && data.chainlinkPrice > 0) {
            _checkDeviation(data.chainlinkPrice, avgPrice);
        }
        if (data.noderealActive && data.noderealPrice > 0) {
            _checkDeviation(data.noderealPrice, avgPrice);
        }
        if (data.noditActive && data.noditPrice > 0) {
            _checkDeviation(data.noditPrice, avgPrice);
        }

        return (avgPrice, activeCount);
    }

    /**
     * @notice Check if price deviation is within acceptable range
     */
    function _checkDeviation(uint256 price, uint256 avgPrice) internal pure {
        uint256 deviation = price > avgPrice ?
            ((price - avgPrice) * 10000) / avgPrice :
            ((avgPrice - price) * 10000) / avgPrice;

        require(deviation <= MAX_PRICE_DEVIATION, "Price deviation too high");
    }

    /**
     * @notice Get validated price from price data
     */
    function _getValidatedPrice(PriceData memory data) internal pure returns (uint256) {
        (uint256 validatedPrice, ) = _validatePriceConsensus(data);
        return validatedPrice;
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /**
     * @notice Toggle source status
     */
    function setSourceStatus(
        address token,
        bool chainlinkActive,
        bool noderealActive,
        bool noditActive
    ) external onlyOwner {
        PriceData storage data = prices[token];
        data.chainlinkActive = chainlinkActive;
        data.noderealActive = noderealActive;
        data.noditActive = noditActive;

        if (chainlinkActive) emit SourceStatusChanged(token, "Chainlink", true);
        if (noderealActive) emit SourceStatusChanged(token, "NodeReal", true);
        if (noditActive) emit SourceStatusChanged(token, "Nodit", true);
    }

    /**
     * @notice Emergency pause
     */
    function pause() external onlyOwner {
        require(!paused, "Already paused");
        paused = true;
        emit Paused(msg.sender);
    }

    /**
     * @notice Unpause
     */
    function unpause() external onlyOwner {
        require(paused, "Not paused");
        paused = false;
        emit Unpaused(msg.sender);
    }

    /**
     * @notice Transfer ownership (2-step)
     */
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Invalid owner");
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    /**
     * @notice Accept ownership
     */
    function acceptOwnership() external {
        require(msg.sender == pendingOwner, "Not pending owner");
        emit OwnershipTransferred(owner, pendingOwner);
        owner = pendingOwner;
        pendingOwner = address(0);
    }
}
