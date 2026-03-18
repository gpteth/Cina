// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "./ForkBase.s.sol";

/**
 * @title TestMainnetFork
 * @notice 测试 ETH 主网 Fork 是否正常工作
 * @dev 运行命令: forge script script/TestMainnetFork.s.sol --fork-url http://127.0.0.1:8545 -vvv
 */
contract TestMainnetFork is ForkBase {
    function run() external view {
        console.log("\n");
        console.log("===========================================");
        console.log("Testing ETH Mainnet Fork");
        console.log("===========================================");
        console.log("\n");
        
        // 打印 fork 基本信息
        printForkInfo();
        console.log("\n");
        
        // 测试主网代币地址
        console.log("===========================================");
        console.log("Testing Token Addresses");
        console.log("===========================================");
        
        // 检查 WETH
        console.log("WETH Address:", WETH);
        printTokenBalance(WETH, BINANCE_HOT_WALLET, "WETH");
        
        // 检查 USDC
        console.log("\nUSDC Address:", USDC);
        printTokenBalance(USDC, BINANCE_HOT_WALLET, "USDC");
        
        // 检查 USDT
        console.log("\nUSDT Address:", USDT);
        printTokenBalance(USDT, BINANCE_HOT_WALLET, "USDT");
        
        // 检查 DAI
        console.log("\nDAI Address:", DAI);
        printTokenBalance(DAI, BINANCE_HOT_WALLET, "DAI");
        
        // 检查 WBTC
        console.log("\nWBTC Address:", WBTC);
        printTokenBalance(WBTC, BINANCE_HOT_WALLET, "WBTC");
        
        console.log("\n");
        console.log("===========================================");
        console.log("Testing DeFi Protocol Addresses");
        console.log("===========================================");
        
        // 检查 Aave V3
        console.log("Aave V3 Pool:", AAVE_POOL);
        console.log("Aave V3 Oracle:", AAVE_ORACLE);
        
        // 检查 Uniswap V3
        console.log("\nUniswap V3 Router:", UNISWAP_V3_ROUTER);
        console.log("Uniswap V3 Factory:", UNISWAP_V3_FACTORY);
        
        // 检查 Chainlink
        console.log("\nChainlink ETH/USD Feed:", ETH_USD_FEED);
        console.log("Chainlink BTC/USD Feed:", BTC_USD_FEED);
        console.log("Chainlink USDC/USD Feed:", USDC_USD_FEED);
        
        console.log("\n");
        console.log("===========================================");
        console.log("Fork Test Completed Successfully!");
        console.log("===========================================");
        console.log("\n");
    }
}
