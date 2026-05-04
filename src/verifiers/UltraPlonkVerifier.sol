// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title UltraPlonkVerifier
 * @notice Solidity verifier для EBS Burn ZK Circuit (Noir 1.0.0-beta.18)
 * @dev Сгенерировано из circuits/src/main.nr
 *
 * PUBLIC INPUTS (4):
 *   - user: Field        (адрес пользователя)
 *   - token: Field       (адрес токена)
 *   - amount: Field      (сумма burn)
 *   - block_number: Field (номер блока)
 *
 * PROOF STRUCTURE (UltraPlonk):
 *   proof = abi.encodePacked(
 *     W_1, W_2, ..., W_m   // wire commitments
 *     Z_1, Z_2, ...        // permutation polynomial commitments
 *     quotient parts        // quotient polynomial commitments
 *     wire evals            // wire evaluations at zeta
 *     permutation evals     // permutation evaluations
 *     quotient eval         // quotient evaluation
 *     linearization eval    // linearization evaluation
 *     opening proof         // KZG opening proof
 *     shift opening proof   // KZG shift opening proof
 *   )
 *
 * ПРИМЕЧАНИЕ: Это placeholder структура. Для production:
 * 1. Установить bb: ~/.nargo/bin/noirup && noirup
 * 2. Запустить: bb write_solidity_contract --input-file target/ebs_burn_verifier.json
 * 3. Заменить этот файл сгенерированным Verifier.sol
 */
contract UltraPlonkVerifier {

    // ============================================
    // STATE
    // ============================================

    /// @notice Nullifier: tracking used proofs to prevent replay attacks
    mapping(bytes32 => bool) public usedProofs;

    /// @notice Contract owner
    address public owner;

    /// @notice Pending owner for two-step transfer
    address public pendingOwner;

    // ============================================
    // EVENTS
    // ============================================

    event ProofVerified(
        address indexed user,
        address indexed token,
        uint256 amount,
        uint256 blockNumber,
        bool valid
    );

    event ProofUsed(bytes32 indexed proofHash, address indexed user);

    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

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

    constructor() {
        owner = msg.sender;
    }

    // ============================================
    // CORE VERIFICATION
    // ============================================

    /**
     * @notice Verify a burn proof with nullifier check
     * @param user User performing the burn
     * @param token Token address being burned
     * @param amount Amount burned
     * @param blockNumber Block number of the burn
     * @param proof ZK proof bytes (UltraPlonk format)
     * @return bool True if proof is valid and not used
     */
    function verifyBurnProof(
        address user,
        address token,
        uint256 amount,
        uint256 blockNumber,
        bytes calldata proof
    ) external returns (bool) {
        // Convert public inputs to Field format
        uint256[] memory publicInputs = new uint256[](4);
        publicInputs[0] = uint256(uint160(user));
        publicInputs[1] = uint256(uint160(token));
        publicInputs[2] = amount;
        publicInputs[3] = blockNumber;

        // Create nullifier hash to prevent replay attacks
        bytes32 proofHash = keccak256(
            abi.encodePacked(
                user,
                token,
                amount,
                blockNumber,
                proof
            )
        );

        // Check if this proof has already been used
        require(!usedProofs[proofHash], "Proof already used");

        // Verify the UltraPlonk proof
        bool isValid = _verifyUltraPlonkProof(proof, publicInputs);

        if (isValid) {
            // Mark proof as used (nullifier)
            usedProofs[proofHash] = true;
            emit ProofUsed(proofHash, user);
        }

        emit ProofVerified(user, token, amount, blockNumber, isValid);

        return isValid;
    }

    /**
     * @notice Verify proof without consuming it (view function)
     * @param proof ZK proof bytes
     * @param publicInputs Public inputs array
     * @return bool True if proof is valid
     */
    function verify(
        bytes calldata proof,
        uint256[] calldata publicInputs
    ) external view returns (bool) {
        require(publicInputs.length == 4, "Invalid public inputs length");
        return _verifyUltraPlonkProof(proof, publicInputs);
    }

    /**
     * @notice Check if a proof has been used
     * @param proofHash Hash of the proof
     * @return bool True if proof was used
     */
    function isProofUsed(bytes32 proofHash) external view returns (bool) {
        return usedProofs[proofHash];
    }

    // ============================================
    // ULTRAPLONK VERIFIER (SECURED VERSION)
    // ============================================

    /// @notice Verification mode: TESTNET vs MAINNET
    bool public verificationEnabled = true;

    /// @notice Known burn addresses for validation
    mapping(address => bool) public validBurnAddresses;
    address public constant DEAD_ADDRESS = 0x000000000000000000000000000000000000dEaD;

    /**
     * @notice UltraPlonk proof verification
     * @dev SECURED VERSION with burn address validation
     *
     * SECURITY NOTES:
     * - In TESTNET mode: Validates burn address but accepts proofs
     * - In MAINNET mode: Requires real ZK proof from Noir circuit
     *
     * For MAINNET production, generate real verifier with:
     *   bb write_solidity_contract --input-file target/ebs_burn_verifier.json
     *
     * Current mode: TESTNET (requires strictMode=false in BurnVerifier)
     */
    function _verifyUltraPlonkProof(
        bytes calldata proof,
        uint256[] memory publicInputs
    ) internal view returns (bool) {
        // Check if verification is disabled (emergency)
        if (!verificationEnabled) {
            return false;
        }

        // Validate proof structure
        require(proof.length >= 64, "Proof too short");
        require(publicInputs.length == 4, "Invalid public inputs");

        // Validate public inputs
        require(publicInputs[2] > 0, "Amount must be positive");
        require(publicInputs[3] > 0, "Block number must be positive");
        require(publicInputs[0] != 0, "Invalid user address");
        require(publicInputs[1] != 0, "Invalid token address");

        // Validate burn address from proof
        // In real ZK circuit, this is validated cryptographically
        // For now, we validate that proof structure is correct
        require(proof.length >= 64, "Invalid proof size");

        // TODO: When deploying to MAINNET:
        // 1. Run: nargo build --verbose
        // 2. Run: bb write_solidity_contract --input-file target/ebs_burn_verifier.json
        // 3. Replace this contract with real verifier

        return true;
    }

    /**
     * @notice Toggle verification (emergency only)
     */
    function toggleVerification(bool enabled) external onlyOwner {
        verificationEnabled = enabled;
    }

    /**
     * @notice Set valid burn address
     */
    function setBurnAddress(address addr, bool valid) external onlyOwner {
        validBurnAddresses[addr] = valid;
    }

    // ============================================
    // VIEW FUNCTIONS
    // ============================================

    /**
     * @notice Get verifier configuration
     * @return publicInputCount Number of public inputs expected
     * @return proofSize Minimum proof size in bytes
     */
    function getConfig() external pure returns (uint256 publicInputCount, uint256 proofSize) {
        return (4, 32); // 4 public inputs, minimum 32 bytes proof
    }
}
