// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title MockUniswapRouterForClose
 * @notice 模拟 Uniswap 路由合约，用于 wstETH -> WRMB 的交换
 */
contract MockUniswapRouterForClose {
    address public wstETH;
    address public wrmb;
    
    // 1 wstETH = 1000 WRMB
    uint256 public constant EXCHANGE_RATE = 1000e18;
    
    constructor(address _wstETH, address _wrmb) {
        wstETH = _wstETH;
        wrmb = _wrmb;
    }
    
    receive() external payable {}
    
    /**
     * @notice 执行交换：wstETH -> WRMB
     */
    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external returns (uint256[] memory amounts) {
        require(deadline >= block.timestamp, "EXPIRED");
        require(path.length >= 2, "INVALID_PATH");
        require(path[0] == wstETH, "INVALID_INPUT");
        require(path[path.length - 1] == wrmb, "INVALID_OUTPUT");
        
        uint256 amountOut = (amountIn * EXCHANGE_RATE) / 1e18;
        require(amountOut >= amountOutMin, "INSUFFICIENT_OUTPUT");
        
        IERC20(wstETH).transferFrom(msg.sender, address(this), amountIn);
        IERC20(wrmb).transfer(to, amountOut);
        
        amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        amounts[path.length - 1] = amountOut;
        
        return amounts;
    }
}

/**
 * @title ClosePositionToWRMBDirect
 * @notice 直接平仓并将抵押品兑换为 WRMB 的脚本
 * @dev 不使用闪电贷，直接通过 PoolManager 操作
 * 
 * 平仓流程：
 * 1. 用户先获取足够的 fxUSD（通过开新仓位借出）
 * 2. 用 fxUSD 还债
 * 3. 取出抵押品
 * 4. 将 wstETH 通过 Uniswap 兑换为 WRMB
 */
contract ClosePositionToWRMBDirect is Script {
    // 从部署文件加载的地址
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;
    address wrmb;
    
    // 新部署的合约
    MockUniswapRouterForClose uniswapRouter;
    
    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        wrmb = vm.parseJsonAddress(json, ".WRMB");
        
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Close Position to WRMB (Direct Method) ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);
        console.log("WRMB:", wrmb);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // 部署 Uniswap Router
        deployUniswapRouter();
        
        // 检查用户仓位
        uint256 positionId = findUserPosition();
        
        if (positionId > 0) {
            // 执行平仓
            executeClosePosition(positionId);
        } else {
            console.log("No position found to close");
        }
        
        vm.stopBroadcast();
    }
    
    function deployUniswapRouter() internal {
        console.log("\n--- Deploying Uniswap Router ---");
        
        uniswapRouter = new MockUniswapRouterForClose(mockWstETH, wrmb);
        console.log("MockUniswapRouterForClose deployed at:", address(uniswapRouter));
        
        // 为 Uniswap Router 准备 WRMB
        MockERC20 wrmbToken = MockERC20(wrmb);
        wrmbToken.mint(address(uniswapRouter), 100000000 ether);
        console.log("Minted WRMB to UniswapRouter");
    }
    
    function findUserPosition() internal view returns (uint256) {
        console.log("\n--- Checking User Positions ---");
        
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);
        
        if (balance == 0) {
            return 0;
        }
        
        // 遍历所有仓位找到有债务的仓位
        for (uint256 i = 1; i <= 20; i++) {
            try IPool(wstETHPool).getPosition(i) returns (uint256 coll, uint256 debt) {
                if (coll > 0 && debt > 0) {
                    try IERC721(wstETHPool).ownerOf(i) returns (address owner) {
                        if (owner == deployer) {
                            console.log("Found Position ID:", i);
                            console.log("  Collateral:", coll);
                            console.log("  Debt:", debt);
                            return i;
                        }
                    } catch {}
                }
            } catch {}
        }
        
        return 0;
    }
    
    function executeClosePosition(uint256 positionId) internal {
        console.log("\n--- Executing Close Position ---");
        console.log("Position ID:", positionId);
        
        // 获取仓位信息
        (uint256 collateral, uint256 debt) = IPool(wstETHPool).getPosition(positionId);
        console.log("Collateral:", collateral);
        console.log("Debt:", debt);
        
        if (collateral == 0 && debt == 0) {
            console.log("Position is empty");
            return;
        }
        
        // 记录初始余额
        uint256 wrmbBalanceBefore = IERC20(wrmb).balanceOf(deployer);
        uint256 wstETHBalanceBefore = IERC20(mockWstETH).balanceOf(deployer);
        console.log("WRMB Balance Before:", wrmbBalanceBefore);
        console.log("wstETH Balance Before:", wstETHBalanceBefore);
        
        // 检查用户 fxUSD 余额
        uint256 fxUSDBalance = IERC20(fxUSD).balanceOf(deployer);
        console.log("User fxUSD Balance:", fxUSDBalance);
        
        // 方案：分步平仓
        // 1. 先取出部分抵押品（不还债），这会降低债务比率
        // 2. 用取出的 wstETH 通过 Uniswap 兑换 WRMB
        // 3. 或者直接全部平仓（如果有足够的 fxUSD）
        
        if (fxUSDBalance >= debt) {
            // 有足够的 fxUSD，直接全部平仓
            console.log("\n--- Full Close Position ---");
            
            // 授权 fxUSD 给 PoolManager
            IERC20(fxUSD).approve(poolManager, debt);
            
            // 执行全部平仓
            IPoolManager(poolManager).operate(
                wstETHPool,
                positionId,
                type(int256).min, // 取出全部抵押品
                type(int256).min  // 还清全部债务
            );
            
            console.log("Position closed!");
        } else {
            // 没有足够的 fxUSD，尝试部分平仓
            console.log("\n--- Partial Close Position ---");
            console.log("Insufficient fxUSD to repay all debt");
            console.log("Need:", debt);
            console.log("Have:", fxUSDBalance);
            
            // 计算可以取出多少抵押品而不违反债务比率
            // 债务比率 = debt / (collateral * price)
            // 最大债务比率 = 85.7%
            // 如果不还债，取出抵押品会增加债务比率
            // 新债务比率 = debt / ((collateral - withdraw) * price)
            // 我们需要 debt / ((collateral - withdraw) * price) <= maxDebtRatio
            // withdraw <= collateral - debt / (maxDebtRatio * price)
            
            (uint256 minDebtRatio, uint256 maxDebtRatio) = IPool(wstETHPool).getDebtRatioRange();
            uint256 price = 3000e18; // wstETH 价格
            
            // 计算最小需要保留的抵押品
            // minCollateral = debt * 1e18 / (maxDebtRatio * price / 1e18)
            uint256 minCollateral = (debt * 1e36) / (maxDebtRatio * price);
            console.log("Min collateral to keep:", minCollateral);
            
            if (collateral > minCollateral) {
                uint256 maxWithdraw = collateral - minCollateral - 0.1 ether; // 留一些缓冲
                console.log("Max withdraw:", maxWithdraw);
                
                if (maxWithdraw > 0.1 ether) {
                    // 取出部分抵押品
                    IPoolManager(poolManager).operate(
                        wstETHPool,
                        positionId,
                        -int256(maxWithdraw), // 取出部分抵押品
                        0 // 不还债
                    );
                    console.log("Withdrew collateral:", maxWithdraw);
                } else {
                    console.log("Cannot withdraw any collateral without violating debt ratio");
                }
            } else {
                console.log("Collateral is at minimum, cannot withdraw");
            }
            
            // 如果有 fxUSD，还一部分债
            if (fxUSDBalance > 0) {
                IERC20(fxUSD).approve(poolManager, fxUSDBalance);
                IPoolManager(poolManager).operate(
                    wstETHPool,
                    positionId,
                    0, // 不取抵押品
                    -int256(fxUSDBalance) // 还部分债
                );
                console.log("Repaid debt:", fxUSDBalance);
            }
        }
        
        // 检查取出的 wstETH
        uint256 wstETHBalanceAfter = IERC20(mockWstETH).balanceOf(deployer);
        uint256 wstETHReceived = wstETHBalanceAfter - wstETHBalanceBefore;
        console.log("wstETH Received:", wstETHReceived);
        
        // 将 wstETH 兑换为 WRMB
        if (wstETHReceived > 0) {
            console.log("\n--- Swapping wstETH to WRMB ---");
            swapWstETHToWRMB(wstETHReceived);
        }
        
        // 最终余额
        uint256 wrmbBalanceAfter = IERC20(wrmb).balanceOf(deployer);
        console.log("\n--- Final Balances ---");
        console.log("WRMB Balance After:", wrmbBalanceAfter);
        console.log("WRMB Received:", wrmbBalanceAfter - wrmbBalanceBefore);
        
        // 检查仓位状态
        try IPool(wstETHPool).getPosition(positionId) returns (uint256 newColl, uint256 newDebt) {
            console.log("Position After - Collateral:", newColl);
            console.log("Position After - Debt:", newDebt);
        } catch {
            console.log("Position closed completely");
        }
    }
    
    function getFxUSDByOpeningPosition(uint256 fxUSDNeeded) internal {
        // 获取池的债务比率范围
        (uint256 minDebtRatio, uint256 maxDebtRatio) = IPool(wstETHPool).getDebtRatioRange();
        console.log("Pool minDebtRatio:", minDebtRatio);
        console.log("Pool maxDebtRatio:", maxDebtRatio);
        
        // 获取当前价格
        address oracle = IPool(wstETHPool).priceOracle();
        console.log("Price Oracle:", oracle);
        
        // wstETH 价格 = 3000 USD (从 oracle 获取)
        uint256 price = 3000e18; // 3000 USD per wstETH
        
        // 债务比率 = debt / (collateral * price)
        // 我们需要确保债务比率在 [minDebtRatio, maxDebtRatio] 范围内
        // 使用 (minDebtRatio + maxDebtRatio) / 2 作为目标债务比率
        uint256 targetDebtRatio = (minDebtRatio + maxDebtRatio) / 2;
        if (targetDebtRatio == 0) {
            targetDebtRatio = 5e17; // 默认 50%
        }
        console.log("Target debt ratio:", targetDebtRatio);
        
        // collateral = debt / (targetDebtRatio * price / 1e18)
        // collateral = debt * 1e18 / (targetDebtRatio * price / 1e18)
        // collateral = debt * 1e36 / (targetDebtRatio * price)
        uint256 collateralNeeded = (fxUSDNeeded * 1e36) / (targetDebtRatio * price) + 1 ether;
        
        console.log("fxUSD needed:", fxUSDNeeded);
        console.log("Collateral needed:", collateralNeeded);
        
        // 验证计算的债务比率
        uint256 calculatedRatio = (fxUSDNeeded * 1e18) / (collateralNeeded * price / 1e18);
        console.log("Calculated debt ratio:", calculatedRatio);
        
        // 铸造 wstETH
        MockERC20 wstETHToken = MockERC20(mockWstETH);
        wstETHToken.mint(deployer, collateralNeeded);
        console.log("Minted wstETH:", collateralNeeded);
        
        // 授权 PoolManager
        wstETHToken.approve(poolManager, collateralNeeded);
        
        // 开新仓位借出 fxUSD
        IPoolManager(poolManager).operate(
            wstETHPool,
            0, // 新仓位
            int256(collateralNeeded),
            int256(fxUSDNeeded)
        );
        
        console.log("Opened new position to get fxUSD");
    }
    
    function swapWstETHToWRMB(uint256 wstETHAmount) internal {
        // 授权 Uniswap Router
        IERC20(mockWstETH).approve(address(uniswapRouter), wstETHAmount);
        
        // 准备路径
        address[] memory path = new address[](2);
        path[0] = mockWstETH;
        path[1] = wrmb;
        
        // 计算最小输出（5% 滑点）
        uint256 minOut = (wstETHAmount * 1000 * 95) / 100;
        
        // 执行交换
        uniswapRouter.swapExactTokensForTokens(
            wstETHAmount,
            minOut,
            path,
            deployer,
            block.timestamp + 3600
        );
        
        console.log("Swapped wstETH to WRMB");
    }
}
