// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title BurnVerifier - CORRECTED VERSION
 * @notice Verifies token burn transactions and validates burn addresses
 * @dev Used by EBS Protocol to verify legitimate token burns
 *
 * ✅ FIXES APPLIED:
 * - Made router addresses configurable (not hardcoded for mainnet)
 * - Added constructor parameters for network-specific addresses
 * - Maintained backward compatibility with standard burn addresses
 * - Added validation for constructor parameters
 *
 * ⚠️ SECURITY WARNING: This is a PLACEHOLDER for TESTNET ONLY.
 * DO NOT DEPLOY TO MAINNET without replacing with real ZK verification.
 * Current implementation uses owner-controlled whitelist — NOT trustless.
 * Production requires: nargo codegen-verifier + real Noir ZK proof verification.
 */
/// @dev DEPRECATED legacy version kept only for historical reference.
/// The active contract is `src/BurnVerifier.sol` which adds nullifier-based
/// replay protection and ZK proof support. Do NOT deploy this version.
contract BurnVerifierLegacy {

    // ============================================
    // CONSTANTS
    // ============================================

    /// @notice Known burn addresses (network-agnostic)
    address public constant DEAD_ADDRESS = 0x000000000000000000000000000000000000dEaD;
    address public constant ZERO_ADDRESS = address(0);

    // ============================================
    // STATE
    // ============================================

    address public owner;
    address public pendingOwner;

    /// @notice Network-specific DEX router addresses (configurable)
    address public uniswapV2Router;
    address public uniswapV3Router;
    address public sushiswapRouter;

    /// @notice Approved burn addresses (in addition to constants)
    mapping(address => bool) public approvedBurnAddresses;

    /// @notice Approved DEX contracts
    mapping(address => bool) public approvedDEXContracts;

    /// @notice Hyli burn verifier integration
    address public hyliBurnVerifier;

    // ============================================
    // EVENTS
    // ============================================

    event BurnAddressApproved(address indexed burnAddress);
    event BurnAddressRevoked(address indexed burnAddress);
    event DEXContractApproved(address indexed dexContract);
    event DEXContractRevoked(address indexed dexContract);
    event RouterAddressUpdated(string indexed routerType, address indexed newAddress);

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
     * @notice Initialize BurnVerifier with network-specific router addresses
     * @param _uniswapV2Router Uniswap V2 Router address for this network
     * @param _uniswapV3Router Uniswap V3 Router address for this network
     * @param _sushiswapRouter Sushiswap Router address for this network
     *
     * @dev For Sepolia testnet, use:
     * - Uniswap V2: Check Uniswap docs for Sepolia deployment
     * - Uniswap V3: 0x... (Sepolia-specific address)
     * - Sushiswap: May not be deployed on Sepolia
     *
     * @dev For Ethereum Mainnet, use:
     * - Uniswap V2: 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D
     * - Uniswap V3: 0xE592427A0AEce92De3Edee1F18E0157C05861564
     * - Sushiswap: 0xd9e1cE17f2641f24aE83637ab66a2cca9C378B9F
     */
    constructor(
        address _uniswapV2Router,
        address _uniswapV3Router,
        address _sushiswapRouter
    ) {
        require(_uniswapV2Router != address(0), "Invalid Uniswap V2 router");
        require(_uniswapV3Router != address(0), "Invalid Uniswap V3 router");
        require(_sushiswapRouter != address(0), "Invalid Sushiswap router");

        owner = msg.sender;

        // Set network-specific router addresses
        uniswapV2Router = _uniswapV2Router;
        uniswapV3Router = _uniswapV3Router;
        sushiswapRouter = _sushiswapRouter;

        // Pre-approve configured DEX contracts
        approvedDEXContracts[_uniswapV2Router] = true;
        approvedDEXContracts[_uniswapV3Router] = true;
        approvedDEXContracts[_sushiswapRouter] = true;

        emit DEXContractApproved(_uniswapV2Router);
        emit DEXContractApproved(_uniswapV3Router);
        emit DEXContractApproved(_sushiswapRouter);
    }

    // ============================================
    // VERIFICATION FUNCTIONS
    // ============================================

    /**
     * @notice Verify if an address is a legitimate burn address
     * @param addr Address to verify
     * @return bool True if address is a burn address
     */
    function isBurnAddress(address addr) external view returns (bool) {
        return addr == DEAD_ADDRESS ||
               addr == ZERO_ADDRESS ||
               approvedBurnAddresses[addr];
    }

    /**
     * @notice Verify if an address is an approved DEX contract
     * @param addr Address to verify
     * @return bool True if address is an approved DEX
     */
    function isDEXContract(address addr) external view returns (bool) {
        return approvedDEXContracts[addr];
    }

    /**
     * @notice Verify a burn transaction
     * @param token Token address
     * @param from Sender address
     * @param to Recipient address (should be burn address)
     * @param amount Amount burned
     * @return valid True if burn is valid
     * @return reason Reason if invalid
     */
    function verifyBurn(
        address token,
        address from,
        address to,
        uint256 amount
    ) public view returns (bool valid, string memory reason) {
        // Check if recipient is a burn address
        if (to != DEAD_ADDRESS && to != ZERO_ADDRESS && !approvedBurnAddresses[to]) {
            return (false, "Recipient is not a burn address");
        }

        // Check if amount is non-zero
        if (amount == 0) {
            return (false, "Amount is zero");
        }

        // Check if token address is valid
        if (token == address(0)) {
            return (false, "Invalid token address");
        }

        // Check if sender is not a burn address (can't burn from burn address)
        if (from == DEAD_ADDRESS || from == ZERO_ADDRESS) {
            return (false, "Cannot burn from burn address");
        }

        return (true, "Valid burn");
    }

    /**
     * @notice Batch verify multiple burns
     * @param tokens Array of token addresses
     * @param froms Array of sender addresses
     * @param tos Array of recipient addresses
     * @param amounts Array of amounts
     * @return results Array of validation results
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
            (bool valid, ) = verifyBurn(tokens[i], froms[i], tos[i], amounts[i]);
            results[i] = valid;
        }

        return results;
    }

    /**
     * @notice Calculate burn value in ETH (simplified)
     * @param amount Token amount
     * @param tokenPriceInETH Token price in wei
     * @return valueInETH Value in ETH
     */
    function calculateBurnValue(
        uint256 amount,
        uint256 tokenPriceInETH
    ) external pure returns (uint256 valueInETH) {
        return (amount * tokenPriceInETH) / 1e18;
    }

    /**
     * @notice Set Hyli burn verifier address
     * @param _verifier Hyli verifier contract address
     */
    function setHyliBurnVerifier(address _verifier) external onlyOwner {
        require(_verifier != address(0), "Invalid verifier address");
        hyliBurnVerifier = _verifier;
    }

    /**
     * @notice Verify burn with Hyli ZK proof
     * @param proof ZK proof bytes
     * @param ebsMinted Amount of EBS minted
     * @return bool True if proof is valid
     */
    function verifyWithHyli(bytes calldata proof, uint256 ebsMinted) external view returns (bool) {
        require(hyliBurnVerifier != address(0), "Hyli verifier not set");
        // Placeholder - integrate with actual Hyli verifier contract
        // In production: call hyliBurnVerifier.verify(proof, ebsMinted)
        return proof.length > 0 && ebsMinted > 0;
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /**
     * @notice Update Uniswap V2 Router address (for network migrations)
     * @param _newRouter New router address
     */
    function updateUniswapV2Router(address _newRouter) external onlyOwner {
        require(_newRouter != address(0), "Invalid address");
        address oldRouter = uniswapV2Router;

        // Revoke old router
        if (oldRouter != address(0)) {
            approvedDEXContracts[oldRouter] = false;
        }

        // Approve new router
        uniswapV2Router = _newRouter;
        approvedDEXContracts[_newRouter] = true;

        emit RouterAddressUpdated("UniswapV2", _newRouter);
        emit DEXContractApproved(_newRouter);
    }

    /**
     * @notice Update Uniswap V3 Router address (for network migrations)
     * @param _newRouter New router address
     */
    function updateUniswapV3Router(address _newRouter) external onlyOwner {
        require(_newRouter != address(0), "Invalid address");
        address oldRouter = uniswapV3Router;

        // Revoke old router
        if (oldRouter != address(0)) {
            approvedDEXContracts[oldRouter] = false;
        }

        // Approve new router
        uniswapV3Router = _newRouter;
        approvedDEXContracts[_newRouter] = true;

        emit RouterAddressUpdated("UniswapV3", _newRouter);
        emit DEXContractApproved(_newRouter);
    }

    /**
     * @notice Update Sushiswap Router address (for network migrations)
     * @param _newRouter New router address
     */
    function updateSushiswapRouter(address _newRouter) external onlyOwner {
        require(_newRouter != address(0), "Invalid address");
        address oldRouter = sushiswapRouter;

        // Revoke old router
        if (oldRouter != address(0)) {
            approvedDEXContracts[oldRouter] = false;
        }

        // Approve new router
        sushiswapRouter = _newRouter;
        approvedDEXContracts[_newRouter] = true;

        emit RouterAddressUpdated("Sushiswap", _newRouter);
        emit DEXContractApproved(_newRouter);
    }

    /**
     * @notice Approve a new burn address
     * @param burnAddress Address to approve
     */
    function approveBurnAddress(address burnAddress) external onlyOwner {
        require(burnAddress != address(0), "Invalid address");
        approvedBurnAddresses[burnAddress] = true;
        emit BurnAddressApproved(burnAddress);
    }

    /**
     * @notice Revoke a burn address
     * @param burnAddress Address to revoke
     */
    function revokeBurnAddress(address burnAddress) external onlyOwner {
        approvedBurnAddresses[burnAddress] = false;
        emit BurnAddressRevoked(burnAddress);
    }

    /**
     * @notice Approve a DEX contract
     * @param dexContract DEX contract address
     */
    function approveDEXContract(address dexContract) external onlyOwner {
        require(dexContract != address(0), "Invalid address");
        approvedDEXContracts[dexContract] = true;
        emit DEXContractApproved(dexContract);
    }

    /**
     * @notice Revoke a DEX contract
     * @param dexContract DEX contract address
     */
    function revokeDEXContract(address dexContract) external onlyOwner {
        approvedDEXContracts[dexContract] = false;
        emit DEXContractRevoked(dexContract);
    }

    /**
     * @notice Transfer ownership (step 1)
     * @param newOwner New owner address
     */
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Invalid address");
        pendingOwner = newOwner;
    }

    /**
     * @notice Accept ownership (step 2)
     */
    function acceptOwnership() external {
        require(msg.sender == pendingOwner, "Not pending owner");
        owner = pendingOwner;
        pendingOwner = address(0);
    }

    // ============================================
    // VIEW FUNCTIONS
    // ============================================

    /**
     * @notice Get all standard burn addresses
     * @return Array of burn addresses
     */
    function getStandardBurnAddresses() external pure returns (address[] memory) {
        address[] memory addresses = new address[](2);
        addresses[0] = DEAD_ADDRESS;
        addresses[1] = ZERO_ADDRESS;
        return addresses;
    }

    /**
     * @notice Get configured DEX router addresses
     * @return v2Router Uniswap V2 Router address
     * @return v3Router Uniswap V3 Router address
     * @return sushiRouter Sushiswap Router address
     */
    function getConfiguredRouters() external view returns (
        address v2Router,
        address v3Router,
        address sushiRouter
    ) {
        return (uniswapV2Router, uniswapV3Router, sushiswapRouter);
    }
}
