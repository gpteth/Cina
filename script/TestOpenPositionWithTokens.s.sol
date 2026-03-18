// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/ILongPool.sol";
import "../contracts/interfaces/ILongPoolManager.sol";
import "../contracts/interfaces/IPoolConfiguration.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Enumerable} from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Enumerable.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/**
 * @title TestOpenPositionWithTokens
 * @notice 使用指定代币测试开仓交易
 * @dev 运行命令: forge script script/TestOpenPositionWithTokens.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast -vvv
 */
contract TestOpenPositionWithTokens is Script {
    // 代币地址
    address constant WRMB = 0x795751385C9aB8F832fdA7f69A83e3804eE1d7F3;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;
    address constant CINA = 0xAD87E2353a23fefC6156aA9FC1d1C4258e00E193;
    address constant WBTC = 0x29f2D40B0605204364af54EC677bD022dA425d03;
    address constant WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    address poolManager;
    address fxUSD;

    function run() external {
        // 加载部署地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");

        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        address wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");

        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("\n===========================================");
        console.log("        Test Open Position with Tokens");
        console.log("===========================================");
        console.log("User:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("FxUSD:", fxUSD);
        console.log("WstETH Pool:", wstETHPool);
        console.log("\n");

        // 打印代币余额
        console.log("===========================================");
        console.log("           Token Balances");
        console.log("===========================================");
        printTokenBalance(WRMB, deployer, "WRMB");
        printTokenBalance(USDT, deployer, "USDT");
        printTokenBalance(CINA, deployer, "CINA");
        printTokenBalance(WBTC, deployer, "WBTC");
        printTokenBalance(WSTETH, deployer, "WSTETH");
        printTokenBalance(fxUSD, deployer, "FxUSD");
        console.log("\n");

        vm.startBroadcast(deployerPrivateKey);

        // 测试1: 使用 WSTETH 开仓
        console.log("===========================================");
        console.log("      Test 1: Open Position with WSTETH");
        console.log("===========================================");

        uint256 wstETHCollateral = 1e18; // 1 WSTETH
        uint256 wstETHDebt = 1800e18; // 1800 FxUSD

        _openPosition(
            wstETHPool,
            WSTETH,
            wstETHCollateral,
            wstETHDebt,
            deployer
        );

        // 测试2: 使用 WBTC 开仓 (需要先部署 WBTC 池)
        console.log("\n===========================================");
        console.log("      Test 2: Open Position with WBTC");
        console.log("===========================================");

        // 注意: WBTC 池可能未部署，需要先部署
        console.log("Note: WBTC pool may need to be deployed first");
        console.log("Skipping WBTC test for now...\n");

        // 测试3: 使用 CINA 开仓 (需要先部署 CINA 池)
        console.log("===========================================");
        console.log("      Test 3: Open Position with CINA");
        console.log("===========================================");
        console.log("Note: CINA pool may need to be deployed first");
        console.log("Skipping CINA test for now...\n");

        vm.stopBroadcast();

        // 打印最终余额
        console.log("===========================================");
        console.log("           Final Balances");
        console.log("===========================================");
        printTokenBalance(WRMB, deployer, "WRMB");
        printTokenBalance(USDT, deployer, "USDT");
        printTokenBalance(CINA, deployer, "CINA");
        printTokenBalance(WBTC, deployer, "WBTC");
        printTokenBalance(WSTETH, deployer, "WSTETH");
        printTokenBalance(fxUSD, deployer, "FxUSD");
        console.log("\n");

        // 打印仓位信息
        console.log("===========================================");
        console.log("           Position Info");
        console.log("===========================================");
        _printPositionInfo(wstETHPool, deployer);
        console.log("\n");

        console.log("===========================================");
        console.log("        Test Completed Successfully!");
        console.log("===========================================");
    }

    /**
     * @notice 开仓函数
     * @param pool 池地址
     * @param collateralToken 抵押品代币地址
     * @param collateralAmount 抵押品数量
     * @param debtAmount 借款数量
     * @param user 用户地址
     */
    function _openPosition(
        address pool,
        address collateralToken,
        uint256 collateralAmount,
        uint256 debtAmount,
        address user
    ) internal {
        console.log("Opening position...");
        console.log("Pool:", pool);
        console.log("Collateral Token:", collateralToken);
        console.log("Collateral Amount:", collateralAmount);
        console.log("Debt Amount:", debtAmount);

        // 检查余额
        uint256 balance = IERC20(collateralToken).balanceOf(user);
        console.log("Current collateral balance:", balance);

        if (balance < collateralAmount) {
            console.log("Warning: Insufficient collateral balance!");
            console.log("Required:", collateralAmount);
            console.log("Available:", balance);
            return;
        }

        // 授权
        IERC20(collateralToken).approve(poolManager, type(uint256).max);
        console.log("Approved collateral to PoolManager");

        // 获取配置合约
        address configuration = ILongPool(pool).configuration();
        console.log("Configuration:", configuration);

        // 检查借款是否允许
        bool borrowAllowed = IPoolConfiguration(configuration).isBorrowAllowed();
        console.log("Borrow allowed:", borrowAllowed);

        if (!borrowAllowed) {
            console.log("Error: Borrowing is not allowed!");
            return;
        }

        // 开仓
        try ILongPoolManager(poolManager).operate(
            pool,
            0, // 新仓位
            int256(collateralAmount),
            int256(debtAmount),
            false
        ) {
            console.log("Position opened successfully!");
        } catch Error(string memory reason) {
            console.log("Error opening position:", reason);
        } catch {
            console.log("Error opening position: unknown error");
        }

        // 查询仓位
        uint256 positionCount = IERC721(pool).balanceOf(user);
        console.log("User position count:", positionCount);

        if (positionCount > 0) {
            uint256 positionId = IERC721Enumerable(pool).tokenOfOwnerByIndex(user, positionCount - 1);
            console.log("Position ID:", positionId);

            (uint256 colls, uint256 debts) = ILongPool(pool).getPosition(positionId);
            console.log("Position collateral:", colls);
            console.log("Position debt:", debts);
        }
    }

    /**
     * @notice 打印仓位信息
     */
    function _printPositionInfo(address pool, address user) internal view {
        uint256 positionCount = IERC721(pool).balanceOf(user);
        console.log("User position count:", positionCount);

        for (uint256 i = 0; i < positionCount; i++) {
            uint256 positionId = IERC721Enumerable(pool).tokenOfOwnerByIndex(user, i);
            console.log("\nPosition ID:", positionId);

            (uint256 colls, uint256 debts) = ILongPool(pool).getPosition(positionId);
            console.log("  Collateral:", colls);
            console.log("  Debt:", debts);

            uint256 debtRatio = ILongPool(pool).getPositionDebtRatio(positionId);
            uint256 debtRatioPercentage = debtRatio * 100 / 1e18;
            console.log("  Debt Ratio:", debtRatio);
            console.log("  Debt Ratio %:", debtRatioPercentage);
        }
    }

    /**
     * @notice 打印代币余额
     */
    function printTokenBalance(address token, address account, string memory symbol) internal view {
        uint256 balance = IERC20(token).balanceOf(account);
        uint8 decimals = IERC20Metadata(token).decimals();

        // 格式化输出
        uint256 whole = balance / (10 ** decimals);
        uint256 fraction = balance % (10 ** decimals);

        console.log(symbol, "Balance:");
        console.log("  Raw:", balance);
        console.log("  Formatted:", whole, ".", fraction);
    }
}
