// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/periphery/facets/WRMBPositionOperateFacet.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title MockUniswapV3Router
 * @notice 模拟 Uniswap V3 路由合约，支持 WRMB 路由的交换
 * @dev 支持 wstETH <-> WRMB <-> fxUSD 的交换路径
 *      注意：fxUSD 是真实合约，需要特殊处理
 */
contract MockUniswapV3Router {
    address public wstETH;
    address public wrmb;
    address public fxUSD;
    address public poolManager;
    address public wstETHPool;
    
    // 交换比率
    // 1 wstETH = 1000 WRMB
    // 1 WRMB = 3 fxUSD (所以 1 wstETH = 3000 fxUSD)
    uint256 public constant WSTETH_TO_WRMB_RATE = 1000e18;
    uint256 public constant WRMB_TO_FXUSD_RATE = 3e18;
    
    // 用于借出 fxUSD 的临时仓位
    uint256 public tempPositionId;
    
    constructor(address _wstETH, address _wrmb, address _fxUSD) {
        wstETH = _wstETH;
        wrmb = _wrmb;
        fxUSD = _fxUSD;
    }
    
    function setPoolManager(address _poolManager, address _wstETHPool) external {
        poolManager = _poolManager;
        wstETHPool = _wstETHPool;
    }
    
    receive() external payable {}

    /**
     * @notice 单跳兑换
     * @dev 对于 WRMB -> fxUSD，需要通过 PoolManager 借出 fxUSD
     */
    function swapExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 /* fee */,
        uint256 amountIn,
        uint256 amountOutMinimum,
        address recipient
    ) external returns (uint256 amountOut) {
        // WRMB -> fxUSD
        if (tokenIn == wrmb && tokenOut == fxUSD) {
            amountOut = (amountIn * WRMB_TO_FXUSD_RATE) / 1e18;
            
            // 从调用者接收 WRMB
            IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
            
            // 检查是否有足够的 fxUSD
            uint256 fxUSDBalance = IERC20(fxUSD).balanceOf(address(this));
            if (fxUSDBalance < amountOut) {
                // 需要借出更多 fxUSD
                _borrowFxUSD(amountOut - fxUSDBalance + 1000 ether);
            }
            
            // 转出 fxUSD
            IERC20(fxUSD).transfer(recipient, amountOut);
        }
        // fxUSD -> WRMB
        else if (tokenIn == fxUSD && tokenOut == wrmb) {
            amountOut = (amountIn * 1e18) / WRMB_TO_FXUSD_RATE;
            IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
            IERC20(tokenOut).transfer(recipient, amountOut);
        }
        // wstETH -> WRMB
        else if (tokenIn == wstETH && tokenOut == wrmb) {
            amountOut = (amountIn * WSTETH_TO_WRMB_RATE) / 1e18;
            IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
            IERC20(tokenOut).transfer(recipient, amountOut);
        }
        // WRMB -> wstETH
        else if (tokenIn == wrmb && tokenOut == wstETH) {
            amountOut = (amountIn * 1e18) / WSTETH_TO_WRMB_RATE;
            IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
            IERC20(tokenOut).transfer(recipient, amountOut);
        }
        else {
            revert("Unsupported pair");
        }
        
        require(amountOut >= amountOutMinimum, "Insufficient output");
        return amountOut;
    }
    
    /**
     * @notice 借出 fxUSD
     * @dev 通过 PoolManager 开仓借出 fxUSD
     */
    function _borrowFxUSD(uint256 amount) internal {
        if (poolManager == address(0)) {
            revert("PoolManager not set");
        }
        
        // 计算需要的抵押品 (70% 债务比率)
        // 1 wstETH = 3000 fxUSD, 债务比率 70%
        // 抵押品 = 债务 / (价格 * 债务比率) = amount / (3000 * 0.7)
        uint256 collateralNeeded = (amount * 1e18) / (2100e18) + 1 ether;
        
        // 铸造 wstETH
        MockERC20(wstETH).mint(address(this), collateralNeeded);
        
        // 授权 PoolManager
        IERC20(wstETH).approve(poolManager, collateralNeeded);
        
        // 开仓借出 fxUSD
        tempPositionId = IPoolManager(poolManager).operate(
            wstETHPool,
            tempPositionId,
            int256(collateralNeeded),
            int256(amount)
        );
    }
    
    /**
     * @notice WRMB 兑换为抵押品
     */
    function swapWRMBToCollateral(
        address collateralToken,
        uint256 wrmbAmount,
        uint256 minCollateralOut,
        address recipient
    ) external returns (uint256 collateralAmount) {
        require(collateralToken == wstETH, "Only wstETH supported");
        
        collateralAmount = (wrmbAmount * 1e18) / WSTETH_TO_WRMB_RATE;
        require(collateralAmount >= minCollateralOut, "Insufficient output");
        
        IERC20(wrmb).transferFrom(msg.sender, address(this), wrmbAmount);
        IERC20(wstETH).transfer(recipient, collateralAmount);
    }
    
    /**
     * @notice 抵押品兑换为 WRMB
     */
    function swapCollateralToWRMB(
        address collateralToken,
        uint256 collateralAmount,
        uint256 minWRMBOut,
        address recipient
    ) external returns (uint256 wrmbAmount) {
        require(collateralToken == wstETH, "Only wstETH supported");
        
        wrmbAmount = (collateralAmount * WSTETH_TO_WRMB_RATE) / 1e18;
        require(wrmbAmount >= minWRMBOut, "Insufficient output");
        
        IERC20(wstETH).transferFrom(msg.sender, address(this), collateralAmount);
        IERC20(wrmb).transfer(recipient, wrmbAmount);
    }
}


/**
 * @title WRMBClosePositionRouter
 * @notice WRMB 平仓路由器，继承 WRMBPositionOperateFacet
 */
contract WRMBClosePositionRouter is WRMBPositionOperateFacet, MorphoFlashLoanCallbackFacet {
    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD,
        address _wrmb,
        address _uniswapRouter
    )
        WRMBPositionOperateFacet(_morpho, _poolManager, _whitelist, _fxUSD, _wrmb, _uniswapRouter)
        MorphoFlashLoanCallbackFacet(_morpho)
    {}

    receive() external payable {}

    function setRevenuePool(address _revenuePool) external {
        LibRouter.updateRevenuePool(_revenuePool);
    }
}

/**
 * @title TestWRMBClosePosition
 * @notice 测试 WRMB 平仓功能的脚本
 * @dev 使用 Uniswap 路由将抵押品兑换为 WRMB
 * 
 * 平仓流程（WRMB 路由）：
 * 1. 闪电贷借入 wstETH
 * 2. wstETH -> WRMB (Uniswap)
 * 3. WRMB -> fxUSD (Uniswap) 用于还债
 * 4. 还债并取出抵押品
 * 5. 偿还闪电贷
 * 6. 剩余 wstETH -> WRMB 返还给用户
 */
contract TestWRMBClosePosition is Script {
    // Morpho Blue 地址（Sepolia 测试网）
    address constant MORPHO_SEPOLIA = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    
    // 从部署文件加载的地址
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;
    address revenuePool;
    address wrmb;
    
    // 新部署的合约
    WRMBClosePositionRouter router;
    MockUniswapV3Router uniswapRouter;
    
    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        revenuePool = vm.parseJsonAddress(json, ".RevenuePool");
        wrmb = vm.parseJsonAddress(json, ".WRMB");
        
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Test WRMB Close Position ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);
        console.log("WRMB:", wrmb);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // 部署合约
        deployContracts();
        
        // 检查用户仓位
        uint256 positionId = checkUserPositions();
        
        if (positionId > 0) {
            executeClosePosition(positionId);
        } else {
            console.log("No position found to close");
        }
        
        vm.stopBroadcast();
    }

    
    function deployContracts() internal {
        console.log("\n--- Deploying Contracts ---");
        
        // 0. 先增加池子的债务容量
        increasePoolCapacity();
        
        // 1. 部署 MockUniswapV3Router
        uniswapRouter = new MockUniswapV3Router(mockWstETH, wrmb, fxUSD);
        console.log("MockUniswapV3Router deployed at:", address(uniswapRouter));
        
        // 设置 PoolManager 以便借出 fxUSD
        uniswapRouter.setPoolManager(poolManager, wstETHPool);
        console.log("Set PoolManager for UniswapRouter");
        
        // 2. 获取或部署 Morpho
        address morphoAddress = getOrDeployMorpho();
        
        // 3. 部署 WRMBClosePositionRouter
        router = new WRMBClosePositionRouter(
            morphoAddress,
            poolManager,
            address(0), // 无白名单限制
            fxUSD,
            wrmb,
            address(uniswapRouter)
        );
        console.log("WRMBClosePositionRouter deployed at:", address(router));
        
        // 4. 设置收益池
        router.setRevenuePool(revenuePool);
        console.log("Revenue pool set to:", revenuePool);
        
        // 5. 为 Uniswap Router 准备代币
        MockERC20 wstETHToken = MockERC20(mockWstETH);
        MockERC20 wrmbToken = MockERC20(wrmb);
        
        // 铸造代币给 Uniswap Router
        wstETHToken.mint(address(uniswapRouter), 100000 ether);
        wrmbToken.mint(address(uniswapRouter), 100000000 ether);
        console.log("Minted tokens to UniswapRouter");
        
        // 6. 为 Morpho 准备 wstETH（用于闪电贷）
        uint256 morphoBalance = wstETHToken.balanceOf(morphoAddress);
        if (morphoBalance < 1000 ether) {
            wstETHToken.mint(morphoAddress, 10000 ether);
            console.log("Minted wstETH to Morpho");
        }
    }
    
    function increasePoolCapacity() internal {
        console.log("\n--- Increasing Pool Capacity ---");
        
        // 增加容量
        uint96 newCollateralCapacity = 1000000 ether; // 1M wstETH
        uint96 newDebtCapacity = 1000000000 ether;    // 1B fxUSD
        
        // 调用 updatePoolCapacity (需要 admin 权限)
        (bool success, ) = poolManager.call(
            abi.encodeWithSignature(
                "updatePoolCapacity(address,uint96,uint96)",
                wstETHPool,
                newCollateralCapacity,
                newDebtCapacity
            )
        );
        
        if (success) {
            console.log("Pool capacity updated successfully");
            console.log("New Collateral Capacity:", uint256(newCollateralCapacity));
            console.log("New Debt Capacity:", uint256(newDebtCapacity));
        } else {
            console.log("Failed to update pool capacity");
        }
    }
    
    function checkUserPositions() internal view returns (uint256) {
        console.log("\n--- Checking User Positions ---");
        
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);
        
        if (balance == 0) {
            return 0;
        }
        
        // 遍历所有仓位
        for (uint256 i = 1; i <= 10; i++) {
            try IPool(wstETHPool).getPosition(i) returns (uint256 coll, uint256 debt) {
                if (coll > 0 || debt > 0) {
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
        console.log("\n--- Executing WRMB Close Position ---");
        console.log("Position ID:", positionId);
        
        // 获取仓位信息
        (uint256 collateral, uint256 debt) = IPool(wstETHPool).getPosition(positionId);
        console.log("Collateral:", collateral);
        console.log("Debt:", debt);
        
        if (collateral == 0 && debt == 0) {
            console.log("Position is empty, nothing to close");
            return;
        }
        
        // 计算闪电贷数量
        // 需要借入足够的 wstETH 来兑换 WRMB，再兑换 fxUSD 还债
        // 1 wstETH = 1000 WRMB, 1 WRMB = 3 fxUSD
        // 所以 1 wstETH = 3000 fxUSD
        // 需要 debt / 3000 的 wstETH
        uint256 flashLoanAmount = (debt * 1e18) / 3000e18 + 0.5 ether; // 加缓冲
        console.log("Flash Loan Amount:", flashLoanAmount);
        
        // 计算预期 WRMB 输出
        // 剩余 wstETH ≈ collateral - flashLoanAmount
        // 1 wstETH = 1000 WRMB
        uint256 expectedWRMBOut = (collateral - flashLoanAmount) * 1000;
        uint256 minWRMBOut = expectedWRMBOut * 80 / 100; // 20% 滑点保护
        console.log("Expected WRMB Out:", expectedWRMBOut);
        console.log("Min WRMB Out:", minWRMBOut);
        
        // 授权仓位 NFT 给路由器
        IERC721(wstETHPool).approve(address(router), positionId);
        console.log("Approved position NFT to router");
        
        // 记录平仓前的 WRMB 余额
        uint256 wrmbBalanceBefore = IERC20(wrmb).balanceOf(deployer);
        console.log("WRMB Balance Before:", wrmbBalanceBefore);
        
        // 构建平仓参数
        WRMBPositionOperateFacet.WRMBCloseParams memory params = WRMBPositionOperateFacet.WRMBCloseParams({
            pool: wstETHPool,
            positionId: positionId,
            collateralToWithdraw: collateral,
            debtToRepay: debt,
            flashLoanAmount: flashLoanAmount,
            minWRMBOut: minWRMBOut,
            swapFee: 3000 // 0.3%
        });
        
        // 执行平仓
        router.closePositionToWRMB(params);
        
        console.log("\n--- Close Position Result ---");
        
        // 检查平仓后的 WRMB 余额
        uint256 wrmbBalanceAfter = IERC20(wrmb).balanceOf(deployer);
        console.log("WRMB Balance After:", wrmbBalanceAfter);
        console.log("WRMB Received:", wrmbBalanceAfter - wrmbBalanceBefore);
        
        // 检查仓位状态
        try IPool(wstETHPool).getPosition(positionId) returns (uint256 newColl, uint256 newDebt) {
            console.log("Position After - Collateral:", newColl);
            console.log("Position After - Debt:", newDebt);
        } catch {
            console.log("Position closed completely");
        }
        
        // 保存部署地址
        saveDeploymentAddresses();
    }
    
    function getOrDeployMorpho() internal returns (address morphoAddress) {
        if (MORPHO_SEPOLIA.code.length > 0) {
            console.log("Using real Morpho at:", MORPHO_SEPOLIA);
            return MORPHO_SEPOLIA;
        }
        
        console.log("Morpho not found, deploying MockMorpho...");
        MockMorpho mockMorpho = new MockMorpho();
        morphoAddress = address(mockMorpho);
        console.log("MockMorpho deployed at:", morphoAddress);
        
        return morphoAddress;
    }
    
    function saveDeploymentAddresses() internal {
        string memory existingJson = vm.readFile("./deployments/sepolia-latest.json");
        
        string memory json = "deployment";
        
        // 保留现有地址
        vm.serializeAddress(json, "ProxyAdmin", vm.parseJsonAddress(existingJson, ".ProxyAdmin"));
        vm.serializeAddress(json, "EmptyContract", vm.parseJsonAddress(existingJson, ".EmptyContract"));
        vm.serializeAddress(json, "MockUSDC", vm.parseJsonAddress(existingJson, ".MockUSDC"));
        vm.serializeAddress(json, "MockWstETH", vm.parseJsonAddress(existingJson, ".MockWstETH"));
        vm.serializeAddress(json, "MockUSDCOracle", vm.parseJsonAddress(existingJson, ".MockUSDCOracle"));
        vm.serializeAddress(json, "MockETHOracle", vm.parseJsonAddress(existingJson, ".MockETHOracle"));
        vm.serializeAddress(json, "PoolManager", vm.parseJsonAddress(existingJson, ".PoolManager"));
        vm.serializeAddress(json, "FxUSD", vm.parseJsonAddress(existingJson, ".FxUSD"));
        vm.serializeAddress(json, "FxUSDBasePool", vm.parseJsonAddress(existingJson, ".FxUSDBasePool"));
        vm.serializeAddress(json, "PegKeeper", vm.parseJsonAddress(existingJson, ".PegKeeper"));
        vm.serializeAddress(json, "ReservePool", vm.parseJsonAddress(existingJson, ".ReservePool"));
        vm.serializeAddress(json, "RevenuePool", vm.parseJsonAddress(existingJson, ".RevenuePool"));
        vm.serializeAddress(json, "WstETHPool", vm.parseJsonAddress(existingJson, ".WstETHPool"));
        vm.serializeAddress(json, "WstETHPriceOracle", vm.parseJsonAddress(existingJson, ".WstETHPriceOracle"));
        vm.serializeAddress(json, "WRMB", vm.parseJsonAddress(existingJson, ".WRMB"));
        
        // 添加新地址
        vm.serializeAddress(json, "WRMBClosePositionRouter", address(router));
        string memory finalJson = vm.serializeAddress(json, "MockUniswapV3Router", address(uniswapRouter));
        
        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment addresses saved to: ./deployments/sepolia-latest.json");
    }
}
