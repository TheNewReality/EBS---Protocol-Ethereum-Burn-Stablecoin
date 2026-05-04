// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title EBSStealthRegistry
 * @notice On-chain registry for EBS stealth meta-addresses.
 * @dev Inspired by ERC-5564. Users register (spendPubKey, viewPubKey) once.
 *      Senders look up recipient keys, generate one-time address, send EBS there,
 *      then call announceStealthTransfer() so recipient can scan.
 */
contract EBSStealthRegistry {
    struct StealthMetaAddress {
        bytes spendPubKey;  // 33 bytes, compressed secp256k1
        bytes viewPubKey;   // 33 bytes, compressed secp256k1
        uint256 registeredAt;
    }

    mapping(address => StealthMetaAddress) public stealthKeys;

    event StealthMetaAddressRegistered(address indexed user, bytes spendPubKey, bytes viewPubKey);
    event StealthTransfer(address indexed stealthAddress, bytes ephemeralPubKey, uint256 amount);

    function registerStealthKeys(bytes calldata spendPubKey, bytes calldata viewPubKey) external {
        require(spendPubKey.length == 33, "Invalid spend key length");
        require(viewPubKey.length == 33, "Invalid view key length");
        stealthKeys[msg.sender] = StealthMetaAddress(spendPubKey, viewPubKey, block.timestamp);
        emit StealthMetaAddressRegistered(msg.sender, spendPubKey, viewPubKey);
    }

    function announceStealthTransfer(address stealthAddress, bytes calldata ephemeralPubKey, uint256 amount) external {
        require(ephemeralPubKey.length == 33, "Invalid ephemeral key length");
        require(stealthAddress != address(0), "Invalid stealth address");
        emit StealthTransfer(stealthAddress, ephemeralPubKey, amount);
    }

    function getStealthKeys(address user) external view returns (bytes memory spendPubKey, bytes memory viewPubKey, uint256 registeredAt) {
        StealthMetaAddress memory k = stealthKeys[user];
        return (k.spendPubKey, k.viewPubKey, k.registeredAt);
    }

    function hasRegistered(address user) external view returns (bool) {
        return stealthKeys[user].registeredAt > 0;
    }
}
