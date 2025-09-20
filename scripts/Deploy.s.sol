// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import "forge-std/Script.sol";
import "../contracts/SynthOS.sol";

contract DeploySynthOS is Script {
    function run() external {
        address token = vm.envAddress("TOKEN_ADDRESS");
        uint256 fee = vm.envUint("CREATION_FEE");
        vm.startBroadcast();
        SynthOS s = new SynthOS(token, fee);
        vm.stopBroadcast();
        console2.log("SynthOS deployed at:", address(s));
        console2.log("Token:", token);
        console2.log("Creation fee:", fee);
    }
}
