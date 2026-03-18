// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/mocks/MockPriceOracle.sol";
import "../contracts/core/pool/AaveFundingPool.sol";

/**
 * @title FixWBTCOracle
 * @notice 修复 WBTC Pool 的价格预言机
 */
contract FixWBTCOracle is Script {
    // WBTC Pool 地址
    address public constant WBTC_POOL = 0x811b2Aa27FdF45C649EB4f92D6caD4B5aF5Cb6f2;
    
    // BTC 价格 $100,000 (18 decimals)
    uint256 public constant BTC_PRICE = 100000 * 1e18;
    
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        console.log("Deployer:", deployer);
        console.log("WBTC Pool:", WBTC_POOL);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // 部署新的 MockPriceOracle
        MockPriceOracle oracle = new MockPriceOracle(BTC_PRICE, BTC_PRICE, BTC_PRICE);
        console.log("New MockPriceOracle deployed at:", address(oracle));
        
        // 测试预言机
        (uint256 anchor, uint256 min, uint256 max) = oracle.getPrice();
        console.log("Oracle anchor price:", anchor);
        console.log("Oracle min price:", min);
        console.log("Oracle max price:", max);
        
        uint256 exchangePrice = oracle.getExchangePrice();
        console.log("Oracle exchange price:", exchangePrice);
        
        // 更新 WBTC Pool 的预言机
        AaveFundingPool pool = AaveFundingPool(WBTC_POOL);
        pool.updatePriceOracle(address(oracle));
        console.log("WBTC Pool oracle updated");
        
        // 验证更新
        address newOracle = pool.priceOracle();
        console.log("WBTC Pool new oracle:", newOracle);
        
        vm.stopBroadcast();
        
        console.log("\n=== Oracle Fix Complete ===");
    }
}
