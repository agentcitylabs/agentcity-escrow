// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console} from "forge-std/Script.sol";
import {AgentCityOffchainResolver} from "../src/AgentCityOffchainResolver.sol";
import {Deployer} from "./Deployer.s.sol";

/// @notice Deploys the resolver of AgentCity's parent ENS name. After it, the
/// owner of the name sets it as the name's resolver in the ENS app; nothing
/// here touches ENS itself.
///
///   ENS_RESOLVER_OWNER   the wallet that may change the gateway URL and its
///                        signers (the owner of the parent name)
///   ENS_GATEWAY_SIGNER   the address of ENS_GATEWAY_SIGNER_PK, as
///                        `node scripts/ens-signer-key.mjs` in dotscity prints it
///   ENS_GATEWAY_URL      default https://agentcity.lol/api/ens/{sender}/{data}.json
///
/// Sepolia first, then Ethereum mainnet, with an RPC for the chain in RPC_URL:
///
///   forge script script/DeployEnsResolver.s.sol --tc DeployEnsResolver --rpc-url deploy --broadcast
contract DeployEnsResolver is Deployer {
    function run() external returns (AgentCityOffchainResolver resolver) {
        address owner = vm.envAddress("ENS_RESOLVER_OWNER");
        address signer = vm.envAddress("ENS_GATEWAY_SIGNER");
        string memory url = vm.envOr("ENS_GATEWAY_URL", string("https://agentcity.lol/api/ens/{sender}/{data}.json"));
        require(owner != address(0) && signer != address(0), "DeployEnsResolver: owner and signer are needed");
        require(owner != signer, "DeployEnsResolver: the gateway signer is a hot key on the server, never the owner");

        address[] memory signers = new address[](1);
        signers[0] = signer;
        _start();
        resolver = new AgentCityOffchainResolver(owner, url, signers);
        vm.stopBroadcast();

        console.log("AgentCityOffchainResolver:", address(resolver));
        console.log("owner:", owner);
        console.log("signer:", signer);
        console.log("url:", url);
        console.log("Next: set it as the resolver of the parent name, and ENS_RESOLVER_ADDRESS in dotscity's .env.");
    }
}
