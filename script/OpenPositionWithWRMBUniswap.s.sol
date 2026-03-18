// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockMultiPathConverter.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title OpenPositionRouter
 * @notice 用于 Sepolia 的开仓路由器合约
 * @dev 继承闪贷开仓功能和 Morpho 闪贷回调功能
 */
contract OpenPositionRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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
 * @title MockUniswapRouter
 * @notice 模拟 Uniswap 路由合约，用于 WRMB -> wstETH 的交换
 * @dev 在测试环境中模拟 Uniswap 的交换功能
 */
contract MockUniswapRouter {
    address public wstETH;
    address public wrmb;
    
    // 交换比率：1 WRMB = 0.001 wstETH (简化，实际应该从价格预言机获取)
    uint256 public constant EXCHANGE_RATE = 1e15; // 0.001 * 1e18
    
    constructor(address _wstETH, address _wrmb) {
        wstETH = _wstETH;
        wrmb = _wrmb;
    }
    
    receive() external payable {}
    
    /**
     * @notice 执行交换：WRMB -> wstETH
     * @dev 从调用者接收 WRMB，返回 wstETH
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
        require(path[0] == wrmb, "UniswapV2Router: INVALID_INPUT_TOKEN");
        require(path[path.length - 1] == wstETH, "UniswapV2Router: INVALID_OUTPUT_TOKEN");
        
        // 计算输出数量
        uint256 amountOut = (amountIn * EXCHANGE_RATE) / 1e18;
        require(amountOut >= amountOutMin, "UniswapV2Router: INSUFFICIENT_OUTPUT_AMOUNT");
        
        // 从调用者接收 WRMB
        IERC20(wrmb).transferFrom(msg.sender, address(this), amountIn);
        
        // 将 wstETH 转给接收者
        IERC20(wstETH).transfer(to, amountOut);
        
        amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        amounts[path.length - 1] = amountOut;
        
        return amounts;
    }
    
    /**
     * @notice 回退函数，用于处理其他 Uniswap 函数调用
     */
    fallback() external payable {
        // 简化处理：假设是 swap 调用
        // 实际应该根据函数选择器进行更精确的处理
    }
}

/**
 * @title SwapTargetForOpen
 * @notice 用于开仓的交换目标合约（fxUSD -> wstETH）
 * @dev 处理 fxUSD 到 wstETH 的交换，用于偿还闪电贷
 */
contract SwapTargetForOpen {
    address public fxUSD;
    address public wstETH;
    
    constructor(address _fxUSD, address _wstETH) {
        fxUSD = _fxUSD;
        wstETH = _wstETH;
    }
    
    receive() external payable {}
    
    /**
     * @notice 执行交换：fxUSD -> wstETH
     * @dev 从调用数据中解码期望返回的 wstETH 数量
     *      从调用者接收 fxUSD，返回 wstETH
     */
    fallback() external payable {
        // 从调用数据中解码期望返回的 wstETH 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 从调用者（路由器）接收 fxUSD
        uint256 fxUSDAmount = IERC20(fxUSD).allowance(msg.sender, address(this));
        if (fxUSDAmount > 0) {
            IERC20(fxUSD).transferFrom(msg.sender, address(this), fxUSDAmount);
        }
        
        // 将 wstETH 转给调用者（路由器）
        IERC20(wstETH).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title OpenPositionWithWRMBUniswap
 * @notice 使用 WRMB 通过 Uniswap 路由开仓的脚本
 * @dev 支持通过 Uniswap 将 WRMB 兑换为 wstETH，然后使用闪电贷开仓
 * 
 * 开仓流程：
 * 1. 用户提供 WRMB 代币
 * 2. 通过 Uniswap 将 WRMB 兑换为 wstETH
 * 3. 通过闪电贷借入额外的 wstETH
 * 4. 使用 wstETH 作为抵押品开仓
 * 5. 借出 fxUSD
 * 6. 将 fxUSD 兑换为 wstETH 偿还闪电贷
 */
contract OpenPositionWithWRMBUniswap is Script {
    // Morpho Blue 地址（Sepolia 测试网）
    // 主网和 Sepolia 使用相同的地址
    address constant MORPHO_SEPOLIA = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;
    address revenuePool;
    address wrmb; // WRMB 代币地址（将部署）
    address uniswapRouter; // Uniswap 路由地址（将部署）
    address multiPathConverter; // MultiPathConverter 地址（将部署）
    OpenPositionRouter router; // 路由器实例
    address swapTargetForOpen; // 开仓交换目标地址（fxUSD -> wstETH）
    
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
        
        // 获取部署者私钥和地址
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Open Position with WRMB via Uniswap ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // 部署必要的合约
        deployContracts();
        
        // 执行开仓操作
        executeOpenPosition();
        
        vm.stopBroadcast();
    }
    
    /**
     * @notice 部署必要的合约
     */
    function deployContracts() internal {
        // 1. 部署 WRMB MockToken
        MockERC20 wrmbToken = new MockERC20("Wrapped RMB", "WRMB", 18);
        wrmb = address(wrmbToken);
        console.log("\nWRMB Token deployed at:", wrmb);
        
        // 2. 部署 MockUniswapRouter
        MockUniswapRouter uniswap = new MockUniswapRouter(mockWstETH, wrmb);
        uniswapRouter = address(uniswap);
        console.log("MockUniswapRouter deployed at:", uniswapRouter);
        
        // 3. 部署 MockMultiPathConverter（用于路由转换）
        MockMultiPathConverter converter = new MockMultiPathConverter();
        multiPathConverter = address(converter);
        console.log("MockMultiPathConverter deployed at:", multiPathConverter);
        
        // 3.5. 部署 SwapTargetForOpen（用于 fxUSD -> wstETH 交换）
        SwapTargetForOpen swapTarget = new SwapTargetForOpen(fxUSD, mockWstETH);
        swapTargetForOpen = address(swapTarget);
        console.log("SwapTargetForOpen deployed at:", swapTargetForOpen);
        
        // 4. 部署 OpenPositionRouter
        address morphoAddress = getOrDeployMorpho();
        router = new OpenPositionRouter(
            morphoAddress,
            poolManager,
            address(0), // 无白名单限制
            fxUSD
        );
        console.log("OpenPositionRouter deployed at:", address(router));
        
        // 5. 设置收益池
        router.setRevenuePool(revenuePool);
        console.log("Revenue pool set to:", revenuePool);
        
        // 6. 批准目标合约
        router.approveTarget(uniswapRouter, uniswapRouter);
        router.approveTarget(multiPathConverter, multiPathConverter);
        router.approveTarget(swapTargetForOpen, swapTargetForOpen);
        console.log("Approved targets");
        
        // 7. 为 UniswapRouter 准备 wstETH（用于 WRMB -> wstETH 交换）
        MockERC20 wstETHToken = MockERC20(mockWstETH);
        wstETHToken.mint(uniswapRouter, 10000 ether);
        console.log("Minted wstETH to UniswapRouter");
        
        // 8. 为 SwapTargetForOpen 准备 wstETH（用于 fxUSD -> wstETH 交换）
        wstETHToken.mint(swapTargetForOpen, 50000 ether);
        console.log("Minted wstETH to SwapTargetForOpen");
        
        // 9. 为部署者铸造 WRMB
        wrmbToken.mint(deployer, 100000 ether);
        console.log("Minted 100000 WRMB to deployer");
        
        // 10. 为 Morpho 准备 wstETH（用于闪电贷）
        uint256 morphoBalance = wstETHToken.balanceOf(morphoAddress);
        if (morphoBalance < 100 ether) {
            wstETHToken.mint(morphoAddress, 1000 ether);
            console.log("Minted wstETH to Morpho");
        }
    }
    
    /**
     * @notice 执行开仓操作
     */
    function executeOpenPosition() internal {
        // 准备开仓参数
        // 注意：需要确保债务不超过池的容量（500,000 fxUSD）
        // 考虑到已有仓位，我们使用较小的金额
        uint256 wrmbAmount = 2000 ether; // 使用 2000 WRMB
        uint256 leverage = 2; // 2倍杠杆
        uint256 targetDebtRatio = 500000000000000000; // 50% 债务比率
        
        console.log("\n--- Opening Position ---");
        console.log("WRMB Amount:", wrmbAmount);
        console.log("Leverage:", leverage);
        console.log("Target Debt Ratio:", targetDebtRatio);
        
        // 计算需要的 wstETH 数量
        // 1 WRMB = 0.001 wstETH (根据 MockUniswapRouter 的 EXCHANGE_RATE)
        uint256 wstETHFromWRMB = (wrmbAmount * 1e15) / 1e18; // 5 wstETH
        
        // 计算总抵押品和债务
        // 总抵押品 = wstETHFromWRMB * leverage
        // 债务 = 总抵押品 * 价格 * 债务比率
        // 假设 wstETH 价格 = 3000 USD
        uint256 totalCollateral = wstETHFromWRMB * leverage; // 10 wstETH
        uint256 flashLoanAmount = totalCollateral - wstETHFromWRMB; // 5 wstETH
        // 简化计算：总抵押品价值 = totalCollateral * 3000，债务 = 总价值 * 债务比率
        uint256 debtAmount = (totalCollateral * 3000 * targetDebtRatio) / 1e18; // fxUSD
        
        // 确保债务不超过池容量（500,000 fxUSD）
        uint256 maxDebt = 400000 ether; // 留一些余量
        if (debtAmount > maxDebt) {
            debtAmount = maxDebt;
            // 反向计算需要的总抵押品
            totalCollateral = (debtAmount * 1e18) / (3000 * targetDebtRatio);
            flashLoanAmount = totalCollateral > wstETHFromWRMB ? totalCollateral - wstETHFromWRMB : 0;
            console.log("Adjusted parameters to fit capacity");
        }
        
        console.log("wstETH from WRMB:", wstETHFromWRMB);
        console.log("Flash Loan Amount:", flashLoanAmount);
        console.log("Total Collateral:", totalCollateral);
        console.log("Debt Amount:", debtAmount);
        
        // 准备 ConvertInParams（通过 Uniswap 将 WRMB 转换为 wstETH）
        address[] memory path = getPath(wrmb, mockWstETH);
        uint256 minWstETHOut = wstETHFromWRMB * 95 / 100; // 5% 滑点保护
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: wrmb,
            amount: wrmbAmount,
            target: uniswapRouter, // Uniswap 路由
            data: abi.encodeWithSignature(
                "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)",
                wrmbAmount,
                minWstETHOut,
                path,
                address(router), // to (Router)
                block.timestamp + 3600 // deadline
            ),
            minOut: minWstETHOut,
            signature: ""
        });
        
        // 准备回调数据（用于在闪电贷回调中处理 fxUSD -> wstETH 的交换）
        bytes memory callbackData = prepareCallbackData(debtAmount, flashLoanAmount);
        
        // 执行开仓
        MockERC20(wrmb).approve(address(router), wrmbAmount);
        
        router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0, // 新仓位
            flashLoanAmount,
            callbackData
        );
        
        console.log("Position opened successfully!");
        
        // 检查仓位
        checkPosition();
        
        // 保存部署地址
        saveDeploymentAddresses();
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
        
        // 添加 WRMB 相关地址
        vm.serializeAddress(json, "WRMB", wrmb);
        vm.serializeAddress(json, "MockUniswapRouter", uniswapRouter);
        vm.serializeAddress(json, "OpenPositionRouter", address(router));
        vm.serializeAddress(json, "SwapTargetForOpen", swapTargetForOpen);
        string memory finalJson = vm.serializeAddress(json, "MockMultiPathConverter", multiPathConverter);
        
        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment addresses saved to: ./deployments/sepolia-latest.json");
    }
    
    /**
     * @notice 准备回调数据
     */
    function prepareCallbackData(
        uint256 fxUSDAmount,
        uint256 repayAmount
    ) internal view returns (bytes memory) {
        // 准备交换数据（fxUSD -> wstETH，用于偿还闪电贷）
        bytes memory swapData = abi.encode(repayAmount);
        
        // miscData: minDebtRatio (60 bits) | maxDebtRatio (60 bits)
        uint256 maxRatio = 850000000000000000; // 85%
        bytes32 miscData = bytes32(maxRatio << 60);
        
        return abi.encode(
            miscData,
            fxUSDAmount,
            swapTargetForOpen, // 使用 SwapTargetForOpen
            swapData
        );
    }
    
    /**
     * @notice 获取交换路径
     */
    function getPath(address tokenIn, address tokenOut) internal pure returns (address[] memory) {
        address[] memory path = new address[](2);
        path[0] = tokenIn;
        path[1] = tokenOut;
        return path;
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
     * @notice 检查仓位状态
     */
    function checkPosition() internal view {
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("\n--- Position Status ---");
        console.log("User Position NFT Balance:", balance);
        
        if (balance > 0) {
            // 获取最新的仓位 ID
            uint256 positionId = balance; // 简化处理
            try AaveFundingPool(wstETHPool).getPosition(positionId) returns (uint256 coll, uint256 debt) {
                console.log("Position", positionId, "Collateral:", coll);
                console.log("Position", positionId, "Debt:", debt);
            } catch {
                console.log("Could not fetch position details");
            }
        }
    }
}

