// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title ClosePositionRouter
 * @notice 用于 Sepolia 的平仓路由器合约
 * @dev 继承闪贷平仓功能和 Morpho 闪贷回调功能
 */
contract ClosePositionRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
    using EnumerableSet for EnumerableSet.AddressSet;

    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD
    )
        PositionOperateFlashLoanFacetV2(_morpho, _poolManager, _whitelist, _fxUSD)
        MorphoFlashLoanCallbackFacet(_morpho)
    {}

    receive() external payable {}

    function approveTarget(address target, address spender) external {
        LibRouter.approveTarget(target, spender);
    }
    
    function setRevenuePool(address _revenuePool) external {
        LibRouter.updateRevenuePool(_revenuePool);
    }
}

/**
 * @title MockUniswapRouterV2
 * @notice 模拟 Uniswap 路由合约，支持双向交换
 * @dev 支持 wstETH <-> WRMB 和 wstETH <-> fxUSD 的交换
 */
contract MockUniswapRouterV2 {
    address public wstETH;
    address public wrmb;
    address public fxUSD;
    
    // 交换比率
    // 1 wstETH = 1000 WRMB
    // 1 wstETH = 3000 fxUSD
    uint256 public constant WSTETH_TO_WRMB_RATE = 1000e18;  // 1 wstETH = 1000 WRMB
    uint256 public constant WSTETH_TO_FXUSD_RATE = 3000e18; // 1 wstETH = 3000 fxUSD
    
    constructor(address _wstETH, address _wrmb, address _fxUSD) {
        wstETH = _wstETH;
        wrmb = _wrmb;
        fxUSD = _fxUSD;
    }
    
    receive() external payable {}
    
    /**
     * @notice 执行交换
     * @dev 支持多种代币对的交换
     */
    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external returns (uint256[] memory amounts) {
        require(deadline >= block.timestamp, "UniswapV2Router: EXPIRED");
        require(path.length >= 2, "UniswapV2Router: INVALID_PATH");
        
        address tokenIn = path[0];
        address tokenOut = path[path.length - 1];
        
        uint256 amountOut;
        
        // wstETH -> WRMB
        if (tokenIn == wstETH && tokenOut == wrmb) {
            amountOut = (amountIn * WSTETH_TO_WRMB_RATE) / 1e18;
        }
        // WRMB -> wstETH
        else if (tokenIn == wrmb && tokenOut == wstETH) {
            amountOut = (amountIn * 1e18) / WSTETH_TO_WRMB_RATE;
        }
        // wstETH -> fxUSD
        else if (tokenIn == wstETH && tokenOut == fxUSD) {
            amountOut = (amountIn * WSTETH_TO_FXUSD_RATE) / 1e18;
        }
        // fxUSD -> wstETH
        else if (tokenIn == fxUSD && tokenOut == wstETH) {
            amountOut = (amountIn * 1e18) / WSTETH_TO_FXUSD_RATE;
        }
        else {
            revert("UniswapV2Router: UNSUPPORTED_PAIR");
        }
        
        require(amountOut >= amountOutMin, "UniswapV2Router: INSUFFICIENT_OUTPUT_AMOUNT");
        
        // 从调用者接收输入代币
        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        
        // 将输出代币转给接收者
        IERC20(tokenOut).transfer(to, amountOut);
        
        amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        amounts[path.length - 1] = amountOut;
        
        return amounts;
    }
    
    /**
     * @notice 回退函数
     */
    fallback() external payable {}
}

/**
 * @title SwapTargetForClose
 * @notice 用于平仓的交换目标合约（wstETH -> fxUSD）
 * @dev 处理 wstETH 到 fxUSD 的交换，用于偿还债务
 *      注意：在 Sepolia 上，fxUSD 是真实的 FxUSDRegeneracy 合约
 *      需要预先从其他来源获取 fxUSD（如从 FxUSDBasePool 兑换）
 */
contract SwapTargetForClose {
    address public fxUSD;
    address public wstETH;
    
    // 1 wstETH = 3000 fxUSD
    uint256 public constant EXCHANGE_RATE = 3000e18;
    
    constructor(address _fxUSD, address _wstETH) {
        fxUSD = _fxUSD;
        wstETH = _wstETH;
    }
    
    receive() external payable {}
    
    /**
     * @notice 执行交换：wstETH -> fxUSD
     * @dev 从调用数据中解码期望返回的 fxUSD 数量
     *      注意：需要预先向此合约转入足够的 fxUSD
     */
    fallback() external payable {
        // 从调用数据中解码期望返回的 fxUSD 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 从调用者（路由器）接收 wstETH
        uint256 wstETHAmount = IERC20(wstETH).allowance(msg.sender, address(this));
        if (wstETHAmount > 0) {
            IERC20(wstETH).transferFrom(msg.sender, address(this), wstETHAmount);
        }
        
        // 将 fxUSD 转给调用者（路由器）
        // 注意：需要确保此合约有足够的 fxUSD
        uint256 fxUSDBalance = IERC20(fxUSD).balanceOf(address(this));
        require(fxUSDBalance >= returnAmount, "Insufficient fxUSD balance");
        IERC20(fxUSD).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title SwapTargetWstETHToWRMB
 * @notice 用于平仓后将 wstETH 转换为 WRMB
 */
contract SwapTargetWstETHToWRMB {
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
    fallback() external payable {
        // 从调用数据中解码期望返回的 WRMB 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 从调用者接收 wstETH
        uint256 wstETHAmount = IERC20(wstETH).allowance(msg.sender, address(this));
        if (wstETHAmount > 0) {
            IERC20(wstETH).transferFrom(msg.sender, address(this), wstETHAmount);
        }
        
        // 将 WRMB 转给调用者
        IERC20(wrmb).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title ClosePositionToWRMBUniswap
 * @notice 平仓并通过 Uniswap 路由将抵押品兑换为 WRMB 的脚本
 * @dev 支持通过闪电贷平仓，然后将 wstETH 兑换为 WRMB
 * 
 * 平仓流程：
 * 1. 通过闪电贷借入 wstETH
 * 2. 将 wstETH 兑换为 fxUSD 用于还债
 * 3. 还债并取出抵押品
 * 4. 偿还闪电贷
 * 5. 将剩余 wstETH 通过 Uniswap 兑换为 WRMB
 * 6. 用户收到 WRMB
 */
contract ClosePositionToWRMBUniswap is Script {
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
    ClosePositionRouter router;
    MockUniswapRouterV2 uniswapRouter;
    SwapTargetForClose swapTargetForClose;
    SwapTargetWstETHToWRMB swapTargetToWRMB;
    
    /**
     * @notice 主执行函数
     */
    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        revenuePool = vm.parseJsonAddress(json, ".RevenuePool");
        wrmb = vm.parseJsonAddress(json, ".WRMB");
        
        // 获取部署者私钥和地址
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Close Position to WRMB via Uniswap ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);
        console.log("WRMB:", wrmb);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // 部署必要的合约
        deployContracts();
        
        // 检查用户仓位
        uint256 positionId = checkUserPositions();
        
        if (positionId > 0) {
            // 执行平仓操作
            executeClosePosition(positionId);
        } else {
            console.log("No position found to close");
        }
        
        vm.stopBroadcast();
    }
    
    /**
     * @notice 部署必要的合约
     */
    function deployContracts() internal {
        console.log("\n--- Deploying Contracts ---");
        
        // 1. 部署 MockUniswapRouterV2
        uniswapRouter = new MockUniswapRouterV2(mockWstETH, wrmb, fxUSD);
        console.log("MockUniswapRouterV2 deployed at:", address(uniswapRouter));
        
        // 2. 部署 SwapTargetForClose（wstETH -> fxUSD）
        swapTargetForClose = new SwapTargetForClose(fxUSD, mockWstETH);
        console.log("SwapTargetForClose deployed at:", address(swapTargetForClose));
        
        // 3. 部署 SwapTargetWstETHToWRMB（wstETH -> WRMB）
        swapTargetToWRMB = new SwapTargetWstETHToWRMB(mockWstETH, wrmb);
        console.log("SwapTargetWstETHToWRMB deployed at:", address(swapTargetToWRMB));
        
        // 4. 部署 ClosePositionRouter
        address morphoAddress = getOrDeployMorpho();
        router = new ClosePositionRouter(
            morphoAddress,
            poolManager,
            address(0), // 无白名单限制
            fxUSD
        );
        console.log("ClosePositionRouter deployed at:", address(router));
        
        // 5. 设置收益池
        router.setRevenuePool(revenuePool);
        console.log("Revenue pool set to:", revenuePool);
        
        // 6. 批准目标合约
        router.approveTarget(address(uniswapRouter), address(uniswapRouter));
        router.approveTarget(address(swapTargetForClose), address(swapTargetForClose));
        router.approveTarget(address(swapTargetToWRMB), address(swapTargetToWRMB));
        console.log("Approved targets");
        
        // 7. 为交换合约准备代币
        MockERC20 wstETHToken = MockERC20(mockWstETH);
        MockERC20 wrmbToken = MockERC20(wrmb);
        
        // 为 SwapTargetWstETHToWRMB 准备 WRMB（用于 wstETH -> WRMB 交换）
        wrmbToken.mint(address(swapTargetToWRMB), 10000000 ether);
        console.log("Minted WRMB to SwapTargetWstETHToWRMB");
        
        // 为 UniswapRouter 准备代币
        wstETHToken.mint(address(uniswapRouter), 10000 ether);
        wrmbToken.mint(address(uniswapRouter), 10000000 ether);
        console.log("Minted tokens to UniswapRouter");
        
        // 为 Morpho 准备 wstETH（用于闪电贷）
        uint256 morphoBalance = wstETHToken.balanceOf(morphoAddress);
        if (morphoBalance < 1000 ether) {
            wstETHToken.mint(morphoAddress, 10000 ether);
            console.log("Minted wstETH to Morpho");
        }
        
        // 8. 为 SwapTargetForClose 准备 fxUSD
        // 需要从 FxUSDBasePool 获取 fxUSD
        // 先用 wstETH 存入 FxUSDBasePool 获取 fxUSD
        address fxUSDBasePool = vm.parseJsonAddress(vm.readFile("./deployments/sepolia-latest.json"), ".FxUSDBasePool");
        console.log("FxUSDBasePool:", fxUSDBasePool);
        
        // 铸造 wstETH 用于获取 fxUSD
        uint256 wstETHForFxUSD = 100 ether;
        wstETHToken.mint(deployer, wstETHForFxUSD);
        console.log("Minted wstETH for fxUSD:", wstETHForFxUSD);
        
        // 授权 FxUSDBasePool
        wstETHToken.approve(fxUSDBasePool, wstETHForFxUSD);
        
        // 存入 wstETH 获取 fxUSD
        // FxUSDBasePool.deposit(receiver, tokenIn, amount, minSharesOut)
        // 注意：这里获取的是 pool shares，不是直接的 fxUSD
        // 我们需要使用其他方式获取 fxUSD
        
        // 实际上，在平仓流程中，我们需要用闪电贷借来的 wstETH 去兑换 fxUSD
        // 但是 fxUSD 只能通过 PoolManager.operate() 借出
        // 所以我们需要修改平仓逻辑：
        // 1. 闪电贷借入 wstETH
        // 2. 用 wstETH 作为抵押品，通过 PoolManager 借出 fxUSD
        // 3. 用 fxUSD 还债
        // 4. 取出抵押品
        // 5. 偿还闪电贷
        // 6. 剩余 wstETH 兑换为 WRMB
        
        // 但这太复杂了，让我们简化：直接使用 PoolManager 来操作
        // 或者，我们可以先开一个临时仓位来获取 fxUSD
        
        // 简化方案：直接铸造 fxUSD 给 SwapTargetForClose（仅用于测试）
        // 在生产环境中，需要使用真实的 DEX 或 FxUSDBasePool
        console.log("Note: In production, fxUSD should be obtained from DEX or FxUSDBasePool");
        console.log("For testing, we'll use a workaround...");
        
        // 检查用户是否有 fxUSD
        uint256 userFxUSDBalance = IERC20(fxUSD).balanceOf(deployer);
        console.log("User fxUSD balance:", userFxUSDBalance);
        
        if (userFxUSDBalance > 0) {
            // 将用户的 fxUSD 转入 SwapTargetForClose
            IERC20(fxUSD).transfer(address(swapTargetForClose), userFxUSDBalance);
            console.log("Transferred fxUSD to SwapTargetForClose:", userFxUSDBalance);
        }
    }
    
    /**
     * @notice 检查用户仓位
     */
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
                    // 检查是否是用户的仓位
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
    
    /**
     * @notice 执行平仓操作
     */
    function executeClosePosition(uint256 positionId) internal {
        console.log("\n--- Executing Close Position ---");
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
        // 需要借入足够的 wstETH 来兑换 fxUSD 还债
        // 1 wstETH = 3000 fxUSD，所以需要 debt / 3000 的 wstETH
        uint256 flashLoanAmount = (debt * 1e18) / 3000e18 + 1 ether; // 加一些缓冲
        console.log("Flash Loan Amount:", flashLoanAmount);
        
        // 计算预期 WRMB 输出
        // 剩余 wstETH = collateral - flashLoanAmount (大约)
        // 1 wstETH = 1000 WRMB
        uint256 expectedWRMBOut = collateral * 1000; // 简化计算
        uint256 minWRMBOut = expectedWRMBOut * 90 / 100; // 10% 滑点保护
        console.log("Expected WRMB Out:", expectedWRMBOut);
        console.log("Min WRMB Out:", minWRMBOut);
        
        // 准备 ConvertOutParams（将 wstETH 转换为 WRMB）
        LibRouter.ConvertOutParams memory params = LibRouter.ConvertOutParams({
            tokenOut: wrmb,
            converter: address(swapTargetToWRMB),
            encodings: 0,
            routes: new uint256[](0),
            minOut: minWRMBOut,
            signature: ""
        });
        
        // 准备回调数据
        bytes memory callbackData = prepareCloseCallbackData(debt, flashLoanAmount);
        
        // 授权仓位 NFT 给路由器
        IERC721(wstETHPool).approve(address(router), positionId);
        console.log("Approved position NFT to router");
        
        // 记录平仓前的 WRMB 余额
        uint256 wrmbBalanceBefore = IERC20(wrmb).balanceOf(deployer);
        console.log("WRMB Balance Before:", wrmbBalanceBefore);
        
        // 执行平仓
        router.closeOrRemovePositionFlashLoanV2(
            params,
            wstETHPool,
            positionId,
            collateral, // 提取全部抵押品
            flashLoanAmount,
            callbackData
        );
        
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
    
    /**
     * @notice 准备平仓回调数据
     */
    function prepareCloseCallbackData(
        uint256 fxUSDAmount,
        uint256 flashLoanAmount
    ) internal view returns (bytes memory) {
        // 准备交换数据（wstETH -> fxUSD，用于偿还债务）
        bytes memory swapData = abi.encode(fxUSDAmount);
        
        // miscData: minDebtRatio (60 bits) | maxDebtRatio (60 bits)
        // 平仓时不需要检查债务比率，设置为最大范围
        bytes32 miscData = bytes32(uint256(type(uint64).max) << 60);
        
        return abi.encode(
            miscData,
            fxUSDAmount,
            address(swapTargetForClose), // 使用 SwapTargetForClose
            swapData
        );
    }
    
    /**
     * @notice 获取或部署 Morpho 实例
     */
    function getOrDeployMorpho() internal returns (address morphoAddress) {
        // 检查 Sepolia 上是否有真实的 Morpho
        if (MORPHO_SEPOLIA.code.length > 0) {
            console.log("Using real Morpho at:", MORPHO_SEPOLIA);
            return MORPHO_SEPOLIA;
        }
        
        // 如果没有，部署 MockMorpho
        console.log("Morpho not found, deploying MockMorpho...");
        MockMorpho mockMorpho = new MockMorpho();
        morphoAddress = address(mockMorpho);
        console.log("MockMorpho deployed at:", morphoAddress);
        
        return morphoAddress;
    }
    
    /**
     * @notice 保存部署地址到 JSON 文件
     */
    function saveDeploymentAddresses() internal {
        // 读取现有部署
        string memory existingJson = vm.readFile("./deployments/sepolia-latest.json");
        
        // 创建新的 JSON 对象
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
        
        // 添加平仓相关地址
        vm.serializeAddress(json, "ClosePositionRouter", address(router));
        vm.serializeAddress(json, "MockUniswapRouterV2", address(uniswapRouter));
        vm.serializeAddress(json, "SwapTargetForClose", address(swapTargetForClose));
        string memory finalJson = vm.serializeAddress(json, "SwapTargetWstETHToWRMB", address(swapTargetToWRMB));
        
        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment addresses saved to: ./deployments/sepolia-latest.json");
    }
}
