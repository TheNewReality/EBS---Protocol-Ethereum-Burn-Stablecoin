// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../interfaces/IHyliBurnVerifier.sol";

/**
 * @title HyliMockVerifier
 * @notice Mock ZK verifier for TESTNET ONLY
 * @dev DO NOT USE ON MAINNET - This always returns true for testing purposes
 *
 * For mainnet, replace with real Noir-generated verifier contract
 */
contract HyliMockVerifier is IHyliBurnVerifier {

    address public owner;
    bool public verificationEnabled = true;

    // Track verification calls for testing
    uint256 public verificationCount;
    mapping(address => uint256) public userVerifications;

    event VerificationCalled(address indexed user, address indexed token, uint256 amount, uint256 blockNumber);
    event VerificationToggled(bool enabled);

    constructor() {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    /**
     * @notice Mock verification - always returns true if enabled
     * @dev For testnet testing only
     */
    function verifyBurnProof(
        address user,
        address token,
        uint256 amount,
        uint256 blockNumber
    ) external override returns (bool) {
        verificationCount++;
        userVerifications[user]++;

        emit VerificationCalled(user, token, amount, blockNumber);

        return verificationEnabled;
    }

    /**
     * @notice Mock verification with raw proof data
     * @dev For testnet testing only
     */
    function verify(
        bytes calldata proof,
        uint256[] calldata publicInputs
    ) external override returns (bool) {
        require(proof.length > 0, "Empty proof");
        require(publicInputs.length == 4, "Invalid public inputs");

        verificationCount++;

        return verificationEnabled;
    }

    /**
     * @notice Toggle verification for testing failure scenarios
     */
    function setVerificationEnabled(bool enabled) external onlyOwner {
        verificationEnabled = enabled;
        emit VerificationToggled(enabled);
    }

    /**
     * @notice Get verification stats
     */
    function getStats() external view returns (uint256 totalVerifications, bool enabled) {
        return (verificationCount, verificationEnabled);
    }
}
