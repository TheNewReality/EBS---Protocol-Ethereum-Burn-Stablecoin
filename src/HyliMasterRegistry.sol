// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title HyliMasterRegistry
 * @notice Global state registry for HYLI protocol
 * @dev Stores only the latest CID for each user identity
 * Each update requires prevCid (state chain)
 * Compatible with HYLI.org protocol
 * Multichain: works on any L2, Master Chain = Optimism/Sepolia
 */
contract HyliMasterRegistry {

    // ============================================
    // STRUCTS
    // ============================================

    struct GlobalState {
        bytes32 currentCid;      // Current IPFS CID (as bytes32)
        bytes32 parentCid;       // Previous CID (for chain verification)
        uint256 version;         // Incremental version number
        uint256 lastUpdated;     // Block timestamp
        uint256 lastChainId;     // Chain ID where last updated
        address controller;      // Address that made the update
    }

    // ============================================
    // STATE
    // ============================================

    /// @notice Identity hash → Global state
    mapping(bytes32 => GlobalState) public registry;

    /// @notice ZK verifier contract address
    address public zkVerifier;

    /// @notice Contract owner
    address public owner;

    /// @notice Pending owner (two-step transfer)
    address public pendingOwner;

    // ============================================
    // EVENTS
    // ============================================

    event GlobalStateUpdated(
        bytes32 indexed identityHash,
        bytes32 newCid,
        bytes32 parentCid,
        uint256 version,
        uint256 chainId
    );

    event OwnershipTransferStarted(
        address indexed previousOwner,
        address indexed newOwner
    );

    event OwnershipTransferred(
        address indexed previousOwner,
        address indexed newOwner
    );

    event ZkVerifierUpdated(
        address indexed oldVerifier,
        address indexed newVerifier
    );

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

    constructor(address _zkVerifier) {
        owner = msg.sender;
        zkVerifier = _zkVerifier;
    }

    // ============================================
    // CORE FUNCTIONS
    // ============================================

    /**
     * @notice Commit new state to registry
     * @param identityHash Keccak256 hash of user identity (wallet address)
     * @param newCid New IPFS CID (as bytes32)
     * @param prevCid Previous CID (must match current state)
     * @param zkProof ZK proof bytes (optional if zkVerifier not set)
     */
    function commitState(
        bytes32 identityHash,
        bytes32 newCid,
        bytes32 prevCid,
        bytes calldata zkProof
    ) external {
        GlobalState storage state = registry[identityHash];

        // Verify chain sequence
        require(state.currentCid == prevCid, "HYLI: Chain sequence broken");

        // Verify ZK proof if verifier is set
        if (zkVerifier != address(0)) {
            uint256[] memory publicInputs = new uint256[](3);
            publicInputs[0] = uint256(identityHash);
            publicInputs[1] = uint256(newCid);
            publicInputs[2] = uint256(prevCid);

            (bool success, bytes memory data) = zkVerifier.staticcall(
                abi.encodeWithSignature("verify(bytes,uint256[])", zkProof, publicInputs)
            );

            require(success && abi.decode(data, (bool)), "ZK: Invalid proof");
        }

        // Update state
        state.currentCid = newCid;
        state.parentCid = prevCid;
        state.version += 1;
        state.lastUpdated = block.timestamp;
        state.lastChainId = block.chainid;
        state.controller = msg.sender;

        emit GlobalStateUpdated(identityHash, newCid, prevCid, state.version, block.chainid);
    }

    /**
     * @notice Get current state for identity
     * @param identityHash Identity hash
     * @return GlobalState struct
     */
    function getState(bytes32 identityHash) external view returns (GlobalState memory) {
        return registry[identityHash];
    }

    /**
     * @notice Get current CID for identity
     * @param identityHash Identity hash
     * @return bytes32 Current CID
     */
    function getCurrentCid(bytes32 identityHash) external view returns (bytes32) {
        return registry[identityHash].currentCid;
    }

    /**
     * @notice Get version for identity
     * @param identityHash Identity hash
     * @return uint256 Version number
     */
    function getVersion(bytes32 identityHash) external view returns (uint256) {
        return registry[identityHash].version;
    }

    /**
     * @notice Check if identity has been registered
     * @param identityHash Identity hash
     * @return bool True if registered
     */
    function isRegistered(bytes32 identityHash) external view returns (bool) {
        return registry[identityHash].version > 0;
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /**
     * @notice Set ZK verifier contract
     * @param _verifier New verifier address (address(0) to disable)
     */
    function setZkVerifier(address _verifier) external onlyOwner {
        emit ZkVerifierUpdated(zkVerifier, _verifier);
        zkVerifier = _verifier;
    }

    /**
     * @notice Transfer ownership (step 1)
     * @param newOwner New owner address
     */
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Invalid owner");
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
}
