// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

/**
 * @title ForkBase
 * @notice ETH 主网 Fork 测试基础合约
 * @dev 提供常用的主网地址和工具函数
 */
abstract contract ForkBase is Script {
    // ============================================
    // 主网常用代币地址
    // ============================================
    address constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;
    address constant DAI = 0x6B175474E89094C44Da98b954EedeAC495271d0F;
    address constant WBTC = 0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599;
    
    // Aave V3 主网地址
    address constant AAVE_POOL = 0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2;
    address constant AAVE_ORACLE = 0x54586bE62E3c3580375aE3723C145253060Ca0C2;
    
    // Uniswap V3 主网地址
    address constant UNISWAP_V3_ROUTER = 0xE592427A0AEce92De3Edee1F18E0157C05861564;
    address constant UNISWAP_V3_FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
    
    // Chainlink 价格预言机
    address constant ETH_USD_FEED = 0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419;
    address constant BTC_USD_FEED = 0xF4030086522a5bEEa4988F8cA5B36dbC97BeE88c;
    address constant USDC_USD_FEED = 0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6;
    
    // ============================================
    // 主网常用账户（用于测试）
    // ============================================
    // Binance 热钱包（有大量代币）
    address constant BINANCE_HOT_WALLET = 0x28C6c06298d514Db089934071355E5743bf21d60;
    
    // Uniswap V3 USDC/WETH Pool（有大量流动性）
    address constant USDC_WETH_POOL = 0x88e6A0c2dDD26FEEb64F039a2c41296FcB3f5640;
    
    /**
     * @notice 打印 fork 信息
     */
    function printForkInfo() internal view {
        console.log("===========================================");
        console.log("ETH Mainnet Fork Information");
        console.log("===========================================");
        console.log("Block Number:", block.number);
        console.log("Block Timestamp:", block.timestamp);
        console.log("Chain ID:", block.chainid);
        console.log("===========================================");
    }
    
    /**
     * @notice 打印代币余额
     */
    function printTokenBalance(address token, address account, string memory symbol) internal view {
        uint256 balance = IERC20(token).balanceOf(account);
        uint8 decimals = IERC20(token).decimals();
        console.log("%s Balance:", symbol, balance / (10 ** decimals));
    }
    
    /**
     * @notice 打印 ETH 余额
     */
    function printEthBalance(address account) internal view {
        console.log("ETH Balance:", account.balance / 1e18, "ETH");
    }
}

interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function decimals() external view returns (uint8);
    function transfer(address to, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
}
