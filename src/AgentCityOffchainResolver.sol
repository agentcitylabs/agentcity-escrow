// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/// @notice ENSIP-10: a resolver that answers for every name below the one it is set on.
interface IExtendedResolver {
    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory);
}

/// @notice The call a CCIP-Read gateway is asked to answer. Its selector equals
///         IExtendedResolver.resolve's: the gateway answers exactly that call.
interface IResolverService {
    function resolve(bytes calldata name, bytes calldata data)
        external
        view
        returns (bytes memory result, uint64 expires, bytes memory sig);
}

/// @title AgentCityOffchainResolver
/// @notice The resolver of AgentCity's parent ENS name (for example
///         agentcitylol.eth). Every subname (magus.agentcitylol.eth) is
///         answered by AgentCity's gateway through CCIP-Read (EIP-3668), and
///         the answer counts only when one of the allowed signers signed it
///         and it has not expired.
/// @dev Follows ENS Labs' reference OffchainResolver and SignatureVerifier
///      (github.com/ensdomains/offchain-resolver, MIT), with the same signed
///      message, so any client that resolves those resolves this one:
///      keccak256(0x1900 ‖ resolver ‖ expires ‖ keccak256(request) ‖ keccak256(result)).
///      Changes from the reference: custom errors, events, and an owner who
///      may rotate signers and move the gateway.
contract AgentCityOffchainResolver is IExtendedResolver, Ownable {
    /// @notice EIP-3668: tells the client where to ask, and what to call back with the answer.
    error OffchainLookup(address sender, string[] urls, bytes callData, bytes4 callbackFunction, bytes extraData);
    error SignatureExpired(uint64 expires);
    error UnknownSigner(address signer);
    error NoSigner();

    /// @notice The gateway URL template, e.g. https://agentcity.lol/api/ens/{sender}/{data}.json
    string public url;
    mapping(address => bool) public signers;

    event UrlChanged(string url);
    event SignerChanged(address indexed signer, bool allowed);

    constructor(address initialOwner, string memory url_, address[] memory signers_) Ownable(initialOwner) {
        if (signers_.length == 0) revert NoSigner();
        url = url_;
        emit UrlChanged(url_);
        for (uint256 i = 0; i < signers_.length; i++) {
            signers[signers_[i]] = true;
            emit SignerChanged(signers_[i], true);
        }
    }

    // ------------------------------------------------------------------ owner

    function setUrl(string calldata url_) external onlyOwner {
        url = url_;
        emit UrlChanged(url_);
    }

    /// @notice Allow or remove a gateway signer. Rotating a key is adding the new
    ///         one, switching the gateway to it, then removing the old one.
    function setSigner(address signer, bool allowed) external onlyOwner {
        signers[signer] = allowed;
        emit SignerChanged(signer, allowed);
    }

    // -------------------------------------------------------------- resolving

    /// @notice Every lookup goes to the gateway: this reverts with OffchainLookup.
    function resolve(bytes calldata name, bytes calldata data) external view override returns (bytes memory) {
        bytes memory callData = abi.encodeWithSelector(IResolverService.resolve.selector, name, data);
        string[] memory urls = new string[](1);
        urls[0] = url;
        revert OffchainLookup(address(this), urls, callData, this.resolveWithProof.selector, callData);
    }

    /// @notice The callback: checks the gateway's signature and returns its answer.
    /// @param response abi.encode(bytes result, uint64 expires, bytes sig), as the gateway sent it.
    /// @param extraData the request the gateway was asked, as resolve() put it in the lookup.
    function resolveWithProof(bytes calldata response, bytes calldata extraData) external view returns (bytes memory) {
        (bytes memory result, uint64 expires, bytes memory sig) = abi.decode(response, (bytes, uint64, bytes));
        address signer = ECDSA.recover(makeSignatureHash(address(this), expires, extraData, result), sig);
        if (expires < block.timestamp) revert SignatureExpired(expires);
        if (!signers[signer]) revert UnknownSigner(signer);
        return result;
    }

    /// @notice The digest the gateway signs, as ENS Labs' SignatureVerifier defines it.
    function makeSignatureHash(address target, uint64 expires, bytes memory request, bytes memory result)
        public
        pure
        returns (bytes32)
    {
        return keccak256(abi.encodePacked(hex"1900", target, expires, keccak256(request), keccak256(result)));
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == type(IExtendedResolver).interfaceId || interfaceId == 0x01ffc9a7; // ERC-165
    }
}
