// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "../contracts/FlashClosePosition.sol";

/**
 * @title DeployFlashClosePosition
 * @notice 部署 Flash Close Position 合约的脚本
 */
contract DeployFlashClosePosition is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        // 从环境变量或配置文件读取地址
        address morpho = vm.envAddress("MORPHO_ADDRESS");
        address poolManager = vm.envAddress("POOL_MANAGER_ADDRESS");
        address fxUSD = vm.envAddress("FXUSD_ADDRESS");
        address revenuePool = vm.envAddress("REVENUE_POOL_ADDRESS");

        console.log("Deploying FlashClosePosition...");
        console.log("Deployer:", deployer);
        console.log("Morpho:", morpho);
        console.log("PoolManager:", poolManager);
        console.log("FxUSD:", fxUSD);
        console.log("RevenuePool:", revenuePool);

        vm.startBroadcast(deployerPrivateKey);

        FlashClosePosition flashClose = new FlashClosePosition(
            morpho,
            poolManager,
            fxUSD,
            revenuePool
        );

        console.log("FlashClosePosition deployed at:", address(flashClose));

        vm.stopBroadcast();

        // 保存部署地址
        saveDeploymentAddress(address(flashClose));
    }

    function saveDeploymentAddress(address deployed) internal {
        string memory json = "deployment";
        vm.serializeAddress(json, "FlashClosePosition", deployed);
        string memory finalJson = vm.serializeString(json, "network", vm.envString("NETWORK"));
        vm.writeJson(finalJson, "./deployments/deployment.json");
        console.log("Deployment address saved to ./deployments/deployment.json");
    }
}


