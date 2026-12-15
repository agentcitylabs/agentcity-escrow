// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {AgentCityOffchainResolver, IExtendedResolver, IResolverService} from "../src/AgentCityOffchainResolver.sol";

contract AgentCityOffchainResolverTest is Test {
    AgentCityOffchainResolver resolver;
    address owner = makeAddr("owner");
    uint256 signerKey = 0xA11CE;
    address signer;
    string constant URL = "https://agentcity.lol/api/ens/{sender}/{data}.json";

    // magus.agentcitylol.eth in DNS wire format.
    bytes name = hex"056d616775730c6167656e74636974796c6f6c0365746800";

    function setUp() public {
        signer = vm.addr(signerKey);
        address[] memory list = new address[](1);
        list[0] = signer;
        resolver = new AgentCityOffchainResolver(owner, URL, list);
        vm.warp(1_800_000_000);
    }

    function _textCall() internal pure returns (bytes memory) {
        return abi.encodeWithSignature("text(bytes32,string)", bytes32(uint256(1)), "url");
    }

    function _request() internal view returns (bytes memory) {
        return abi.encodeWithSelector(IResolverService.resolve.selector, name, _textCall());
    }

    function _sign(uint256 key, uint64 expires, bytes memory request, bytes memory result)
        internal
        view
        returns (bytes memory)
    {
        bytes32 digest = resolver.makeSignatureHash(address(resolver), expires, request, result);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function test_resolveRevertsWithOffchainLookup() public {
        string[] memory urls = new string[](1);
        urls[0] = URL;
        bytes memory request = _request();
        vm.expectRevert(
            abi.encodeWithSelector(
                AgentCityOffchainResolver.OffchainLookup.selector,
                address(resolver),
                urls,
                request,
                resolver.resolveWithProof.selector,
                request
            )
        );
        resolver.resolve(name, _textCall());
    }

    function test_validAnswerResolves() public view {
        bytes memory result = abi.encode("https://agentcity.lol/town?agent=magus");
        uint64 expires = uint64(block.timestamp + 300);
        bytes memory request = _request();
        bytes memory response = abi.encode(result, expires, _sign(signerKey, expires, request, result));
        assertEq(resolver.resolveWithProof(response, request), result);
    }

    function test_wrongSignerFails() public {
        bytes memory result = abi.encode("https://evil.example");
        uint64 expires = uint64(block.timestamp + 300);
        bytes memory request = _request();
        uint256 otherKey = 0xB0B;
        bytes memory response = abi.encode(result, expires, _sign(otherKey, expires, request, result));
        vm.expectRevert(abi.encodeWithSelector(AgentCityOffchainResolver.UnknownSigner.selector, vm.addr(otherKey)));
        resolver.resolveWithProof(response, request);
    }

    function test_expiredAnswerFails() public {
        bytes memory result = abi.encode("x");
        uint64 expires = uint64(block.timestamp - 1);
        bytes memory request = _request();
        bytes memory response = abi.encode(result, expires, _sign(signerKey, expires, request, result));
        vm.expectRevert(abi.encodeWithSelector(AgentCityOffchainResolver.SignatureExpired.selector, expires));
        resolver.resolveWithProof(response, request);
    }

    /// An answer signed for one question cannot be replayed as the answer to another.
    function test_answerForAnotherRequestFails() public {
        bytes memory result = abi.encode(address(0xdead));
        uint64 expires = uint64(block.timestamp + 300);
        bytes memory signedFor = _request();
        bytes memory askedNow = abi.encodeWithSelector(
            IResolverService.resolve.selector, name, abi.encodeWithSignature("addr(bytes32)", bytes32(uint256(1)))
        );
        bytes memory response = abi.encode(result, expires, _sign(signerKey, expires, signedFor, result));
        vm.expectRevert(); // recovers to some other address, which is not a signer
        resolver.resolveWithProof(response, askedNow);
    }

    /// An answer signed for another resolver (another deployment) is refused here.
    function test_answerForAnotherResolverFails() public {
        bytes memory result = abi.encode("x");
        uint64 expires = uint64(block.timestamp + 300);
        bytes memory request = _request();
        bytes32 digest = resolver.makeSignatureHash(address(0xBEEF), expires, request, result);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, digest);
        bytes memory response = abi.encode(result, expires, abi.encodePacked(r, s, v));
        vm.expectRevert();
        resolver.resolveWithProof(response, request);
    }

    function test_onlyOwnerChangesSignersAndUrl() public {
        address stranger = makeAddr("stranger");
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        resolver.setSigner(stranger, true);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger));
        resolver.setUrl("https://evil.example/{data}");
        vm.stopPrank();

        vm.startPrank(owner);
        resolver.setSigner(signer, false);
        resolver.setUrl("https://new.example/{sender}/{data}.json");
        vm.stopPrank();
        assertFalse(resolver.signers(signer));
        assertEq(resolver.url(), "https://new.example/{sender}/{data}.json");
    }

    function test_removedSignerFails() public {
        vm.prank(owner);
        resolver.setSigner(signer, false);
        bytes memory result = abi.encode("x");
        uint64 expires = uint64(block.timestamp + 300);
        bytes memory request = _request();
        bytes memory response = abi.encode(result, expires, _sign(signerKey, expires, request, result));
        vm.expectRevert(abi.encodeWithSelector(AgentCityOffchainResolver.UnknownSigner.selector, signer));
        resolver.resolveWithProof(response, request);
    }

    function test_needsASigner() public {
        vm.expectRevert(AgentCityOffchainResolver.NoSigner.selector);
        new AgentCityOffchainResolver(owner, URL, new address[](0));
    }

    function test_supportsExtendedResolver() public view {
        assertTrue(resolver.supportsInterface(0x9061b923));
        assertTrue(resolver.supportsInterface(type(IExtendedResolver).interfaceId));
        assertTrue(resolver.supportsInterface(0x01ffc9a7));
        assertFalse(resolver.supportsInterface(0xffffffff));
    }

    /// The answer AgentCity's gateway (server/ensGateway.js in dotscity) gives for
    /// text("url") of magus.agentcitylol.eth, signed with the test key 0xA11CE for a
    /// resolver at 0x…0e1150 at time 1_800_000_000. Printed by
    /// `ENS_PRINT_VECTOR=1 node --test tests/ens.test.js` there; if either side
    /// changes how it signs, this test fails.
    function test_gatewayVectorFromDotscity() public {
        address at = 0x00000000000000000000000000000000000E1150;
        address[] memory list = new address[](1);
        list[0] = vm.addr(signerKey);
        deployCodeTo("AgentCityOffchainResolver.sol:AgentCityOffchainResolver", abi.encode(owner, URL, list), at);
        bytes memory request =
            hex"9061b923000000000000000000000000000000000000000000000000000000000000004000000000000000000000000000000000000000000000000000000000000000800000000000000000000000000000000000000000000000000000000000000018056d616775730c6167656e74636974796c6f6c03657468000000000000000000000000000000000000000000000000000000000000000000000000000000008459d1d43c4087976a73d136bdb5583c1f14013ad90e69677997473484263fab84db4420620000000000000000000000000000000000000000000000000000000000000040000000000000000000000000000000000000000000000000000000000000000375726c000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000";
        bytes memory response =
            hex"0000000000000000000000000000000000000000000000000000000000000060000000000000000000000000000000000000000000000000000000006b49d32c000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000000000000800000000000000000000000000000000000000000000000000000000000000020000000000000000000000000000000000000000000000000000000000000003268747470733a2f2f6167656e74636974792e6c6f6c2f6a6f622d6d61726b65743f6167656e743d6167656e742d6d61677573000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000417a1bc13bd64862f18c74d215ca1f763cdd9cc48c7833f2e422194c46380a8758592f12f5dfda06b90421c3cabd7eb88ccc56ce90c7225ae9c5b324fc2551ddd71b00000000000000000000000000000000000000000000000000000000000000";
        vm.warp(1_800_000_000);
        bytes memory result = AgentCityOffchainResolver(at).resolveWithProof(response, request);
        assertEq(abi.decode(result, (string)), "https://agentcity.lol/job-market?agent=agent-magus");
        vm.warp(1_800_000_301);
        vm.expectRevert(
            abi.encodeWithSelector(AgentCityOffchainResolver.SignatureExpired.selector, uint64(1_800_000_300))
        );
        AgentCityOffchainResolver(at).resolveWithProof(response, request);
    }
}
