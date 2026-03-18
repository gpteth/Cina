// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {ITransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import "../contracts/helpers/ProxyAdmin.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title TestRouter
 * @notice 测试用的路由器合约，继承闪贷开仓/平仓功能和 Morpho 闪贷回调功能
 * @dev 用于测试闪贷开仓/平仓场景，提供目标地址审批功能
 */
contract TestRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
    using EnumerableSet for EnumerableSet.AddressSet;

    /**
     * @notice 构造函数，初始化路由器
     * @param _morpho Morpho 协议地址（用于闪贷）
     * @param _poolManager 池管理器地址
     * @param _whitelist 白名单地址
     * @param _fxUSD fxUSD 代币地址
     */
    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD
    )
        PositionOperateFlashLoanFacetV2(_morpho, _poolManager, _whitelist, _fxUSD)
        MorphoFlashLoanCallbackFacet(_morpho)
    {}

    /**
     * @notice 接收 ETH 的回退函数
     */
    receive() external payable {}

    /**
     * @notice 批准目标地址，允许路由器调用该地址的合约
     * @param target 目标合约地址
     * @param spender 授权支出者地址
     */
    function approveTarget(address target, address spender) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.approvedTargets.add(target);
        $.spenders[target] = spender;
    }
}

/**
 * @title TestPoolManager
 * @notice 测试用的池管理器合约
 * @dev 继承 PoolManager，提供升级到 V2 的占位函数
 */
contract TestPoolManager is PoolManager {
    /**
     * @notice 构造函数，初始化池管理器
     * @param _fxUSD fxUSD 代币地址
     * @param _fxBASE fxBASE 代币地址
     * @param _counterparty 对手方地址
     * @param _configuration 配置合约地址
     * @param _whitelist 白名单地址
     */
    constructor(
        address _fxUSD,
        address _fxBASE,
        address _counterparty,
        address _configuration,
        address _whitelist
    ) PoolManager(_fxUSD, _fxBASE, _counterparty, _configuration, _whitelist) {}

    /**
     * @notice 升级到 V2 版本的占位函数
     * @dev 用于代理升级时的初始化调用
     */
    function upgradeToV2() external {}
}

/**
 * @title TestAaveFundingPool
 * @notice 测试用的 Aave 资金池合约
 * @dev 继承 AaveFundingPool，提供升级到 V2 的占位函数
 */
contract TestAaveFundingPool is AaveFundingPool {
    /**
     * @notice 构造函数，初始化 Aave 资金池
     * @param _poolManager 池管理器地址
     * @param _configuration 配置合约地址
     */
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    /**
     * @notice 升级到 V2 版本的占位函数
     * @dev 用于代理升级时的初始化调用
     */
    function upgradeToV2() external {}
}

/**
 * @title TestFlashClosePosition
 * @notice 闪贷平仓测试脚本
 * @dev 用于测试通过闪贷方式平仓的完整流程
 * 
 * 测试流程：
 * 1. 修复 PoolManager 和 AaveFundingPool 配置
 * 2. 部署 MockMorpho（闪贷提供者）和 TestRouter
 * 3. 设置测试环境（铸造代币、授权等）
 * 4. 先创建一个仓位（用于平仓测试）
 * 5. 执行闪贷平仓操作
 * 6. 检查仓位状态
 */
contract TestFlashClosePosition is Script {
    address poolManager;        // 池管理器地址
    address fxUSD;              // fxUSD 代币地址
    address wstETHPool;         // wstETH 资金池地址
    address mockWstETH;         // 模拟 wstETH 代币地址
    address deployer;           // 部署者地址
    address proxyAdmin;         // 代理管理员地址
    address pegKeeper;          // 锚定维护者地址
    address fxUSDBasePool;      // fxUSD 基础池地址
    MockPoolConfiguration config; // 池配置合约
    
    /**
     * @notice 主执行函数，Forge 脚本入口
     * @dev 从部署文件加载地址，然后执行测试
     */
    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        proxyAdmin = vm.parseJsonAddress(json, ".ProxyAdmin");
        pegKeeper = vm.parseJsonAddress(json, ".PegKeeper");
        fxUSDBasePool = vm.parseJsonAddress(json, ".FxUSDBasePool");
        
        // 获取部署者私钥和地址
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Testing Flash Close Position ===");
        console.log("User:", deployer);
        console.log("PoolManager:", poolManager);
        
        // 开始广播交易
        vm.startBroadcast(deployerPrivateKey);
        
        executeTest();
        
        vm.stopBroadcast();
    }

    /**
     * @notice 修复 PoolManager 配置
     * @dev 部署新的 MockPoolConfiguration 和 TestPoolManager 实现，然后升级代理
     *      这确保 PoolManager 有有效的配置，可以正常执行操作
     */
    function fixPoolManager() internal {
        // 部署模拟池配置合约
        config = new MockPoolConfiguration();
        console.log("MockPoolConfiguration deployed at:", address(config));

        // 部署新的 PoolManager 实现合约
        TestPoolManager newImpl = new TestPoolManager(
            fxUSD,
            fxUSDBasePool,
            pegKeeper,
            address(config),
            address(0) // 无白名单限制
        );
        console.log("New PoolManager Impl deployed at:", address(newImpl));

        // 升级代理合约到新实现
        bytes memory upgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(poolManager),
            address(newImpl),
            upgradeData
        );
        console.log("PoolManager upgraded with valid configuration");
    }

    /**
     * @notice 修复 AaveFundingPool 配置
     */
    function fixAaveFundingPool() internal {
        TestAaveFundingPool newPoolImpl = new TestAaveFundingPool(
            poolManager,
            address(config)
        );
        console.log("New AaveFundingPool Impl deployed at:", address(newPoolImpl));

        bytes memory poolUpgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(wstETHPool),
            address(newPoolImpl),
            poolUpgradeData
        );
        console.log("wstETHPool upgraded with valid configuration");

        AaveFundingPool(wstETHPool).updateBorrowAndRedeemStatus(false, false);
        console.log("Borrow enabled on wstETHPool");
    }

    /**
     * @notice 创建测试仓位
     * @return positionId 创建的仓位 ID
     */
    function createTestPosition(TestRouter router) internal returns (uint256 positionId) {
        MockSwapTargetForOpen swapTargetForOpen = new MockSwapTargetForOpen(fxUSD, mockWstETH);
        router.approveTarget(address(swapTargetForOpen), address(swapTargetForOpen));
        
        MockERC20 wstETH = MockERC20(mockWstETH);
        wstETH.mint(address(swapTargetForOpen), 1000 ether);
        
        uint256 initialCollateral = 5 ether;
        uint256 borrowCollateral = 5 ether;
        uint256 fxUSDToMint = 20000 ether;
        
        LibRouter.ConvertInParams memory openParams = LibRouter.ConvertInParams({
            tokenIn: mockWstETH,
            amount: initialCollateral,
            target: address(swapTargetForOpen),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory openSwapData = abi.encode(borrowCollateral);
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);
        
        bytes memory openCallbackData = abi.encode(
            miscData, 
            fxUSDToMint,
            address(swapTargetForOpen),
            openSwapData
        );
        
        console.log("\n--- Step: Creating Position for Close Test ---");
        console.log("Initial Collateral:", initialCollateral);
        console.log("Flash Loan Borrow:", borrowCollateral);
        console.log("Minting fxUSD:", fxUSDToMint);
        
        router.openOrAddPositionFlashLoanV2(
            openParams,
            wstETHPool,
            0,
            borrowCollateral,
            openCallbackData
        );
        
        positionId = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("Position created with ID:", positionId);
        
        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
        console.log("Position Collateral:", coll);
        console.log("Position Debt:", debt);
    }

    /**
     * @notice 执行闪贷平仓操作
     * @param router 路由器合约
     * @param swapTarget 交换目标合约
     * @param positionId 仓位 ID
     */
    function executeFlashClose(TestRouter router, MockSwapTargetForClose swapTarget, uint256 positionId) internal {
        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
        
        uint256 borrowAmount = 7 ether;
        uint256 fxUSDNeeded = debt;
        uint256 amountOut = coll;
        
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);
        
        LibRouter.ConvertOutParams memory closeParams = LibRouter.ConvertOutParams({
            tokenOut: mockWstETH,
            converter: address(0),
            encodings: 0,
            routes: new uint256[](0),
            minOut: 0,
            signature: ""
        });
        
        bytes memory closeSwapData = abi.encode(fxUSDNeeded);
        bytes memory closeCallbackData = abi.encode(
            miscData,
            fxUSDNeeded,
            address(swapTarget),
            closeSwapData
        );
        
        console.log("\n--- Step: Executing Flash Close ---");
        console.log("Position ID:", positionId);
        console.log("Flash Loan Borrow:", borrowAmount);
        console.log("Amount Out (collateral to withdraw):", amountOut);
        console.log("fxUSD Needed:", fxUSDNeeded);
        
        router.closeOrRemovePositionFlashLoanV2(
            closeParams,
            wstETHPool,
            positionId,
            amountOut,
            borrowAmount,
            closeCallbackData
        );
        
        console.log("Flash Close executed successfully!");
    }

    /**
     * @notice 执行闪贷平仓测试
     * @dev 完整的测试流程：
     *      1. 修复 PoolManager 和 AaveFundingPool 配置
     *      2. 部署测试所需的合约（MockMorpho、TestRouter、MockSwapTarget）
     *      3. 设置测试环境（铸造代币、授权等）
     *      4. 先创建一个仓位（用于平仓测试）
     *      5. 执行闪贷平仓操作
     *      6. 检查仓位状态
     */
    function executeTest() internal {
        fixPoolManager();
        fixAaveFundingPool();

        MockMorpho morpho = new MockMorpho();
        console.log("MockMorpho deployed at:", address(morpho));
        
        TestRouter router = new TestRouter(address(morpho), poolManager, address(0), fxUSD);
        console.log("TestRouter deployed at:", address(router));
        
        MockERC20 wstETH = MockERC20(mockWstETH);
        MockERC20 fxUSDToken = MockERC20(fxUSD);
        
        wstETH.mint(address(morpho), 10000 ether);
        wstETH.mint(deployer, 10 ether);
        wstETH.approve(address(router), type(uint256).max);
        
        MockSwapTargetForClose swapTarget = new MockSwapTargetForClose(fxUSD, mockWstETH);
        console.log("MockSwapTargetForClose deployed at:", address(swapTarget));
        
        router.approveTarget(address(swapTarget), address(swapTarget));
        fxUSDToken.mint(address(swapTarget), 50000 ether);
        
        uint256 positionId = createTestPosition(router);
        executeFlashClose(router, swapTarget, positionId);
        
        checkPosition(positionId);
    }
    
    /**
     * @notice 检查用户仓位状态
     * @param positionId 仓位 ID
     * @dev 查询仓位的详细信息，验证是否已成功平仓
     */
    function checkPosition(uint256 positionId) internal view {
        // 查询用户的仓位 NFT 余额
        uint256 balance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("\n--- Position Status After Close ---");
        console.log("User Position NFT Balance:", balance);
        
        // 尝试获取仓位详情（如果仓位还存在）
        try AaveFundingPool(wstETHPool).getPosition(positionId) returns (uint256 coll, uint256 debt) {
            console.log("Position", positionId, "Collateral:", coll);
            console.log("Position", positionId, "Debt:", debt);
            if (coll == 0 && debt == 0) {
                console.log("Position successfully closed!");
            } else {
                console.log("Warning: Position still has collateral or debt");
            }
        } catch {
            console.log("Position", positionId, "not found or already closed");
        }
    }
}

/**
 * @title MockSwapTargetForOpen
 * @notice 模拟交换目标合约（开仓方向），用于处理 fxUSD -> wstETH 的交换
 * @dev 在闪贷回调中，路由器会调用此合约来执行代币交换
 *      此合约接收 fxUSD，返回 wstETH
 */
contract MockSwapTargetForOpen {
    address public fxUSD;   // fxUSD 代币地址
    address public wstETH;  // wstETH 代币地址
    
    /**
     * @notice 构造函数
     * @param _fxUSD fxUSD 代币地址
     * @param _wstETH wstETH 代币地址
     */
    constructor(address _fxUSD, address _wstETH) {
        fxUSD = _fxUSD;
        wstETH = _wstETH;
    }
    
    /**
     * @notice 接收 ETH 的回退函数
     */
    receive() external payable {}

    /**
     * @notice 回退函数，处理交换逻辑（开仓方向：fxUSD -> wstETH）
     * @dev 当路由器调用此合约时：
     *      1. 从 msg.data 解码期望返回的 wstETH 数量
     *      2. 将相应数量的 wstETH 转给调用者（路由器）
     */
    fallback() external payable {
        // 从调用数据中解码期望返回的 wstETH 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 将 wstETH 转给调用者（路由器）
        IERC20(wstETH).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title MockSwapTargetForClose
 * @notice 模拟交换目标合约（平仓方向），用于处理 wstETH -> fxUSD 的交换
 * @dev 在闪贷回调中，路由器会调用此合约来执行代币交换
 *      此合约接收 wstETH，返回 fxUSD
 */
contract MockSwapTargetForClose {
    address public fxUSD;   // fxUSD 代币地址
    address public wstETH;  // wstETH 代币地址
    
    /**
     * @notice 构造函数
     * @param _fxUSD fxUSD 代币地址
     * @param _wstETH wstETH 代币地址
     */
    constructor(address _fxUSD, address _wstETH) {
        fxUSD = _fxUSD;
        wstETH = _wstETH;
    }
    
    /**
     * @notice 接收 ETH 的回退函数
     */
    receive() external payable {}

    /**
     * @notice 回退函数，处理交换逻辑（平仓方向：wstETH -> fxUSD）
     * @dev 当路由器调用此合约时：
     *      1. 从 msg.data 解码期望返回的 fxUSD 数量
     *      2. 从调用者（路由器）接收 wstETH（路由器已经 approve）
     *      3. 将相应数量的 fxUSD 转给调用者（路由器）
     */
    fallback() external payable {
        // 从调用数据中解码期望返回的 fxUSD 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 从调用者（路由器）接收 wstETH
        // 路由器已经 approve 了 wstETH，所以我们可以直接 transferFrom
        // 我们需要知道要接收多少 wstETH，这应该等于路由器的 allowance
        uint256 wstETHAmount = IERC20(wstETH).allowance(msg.sender, address(this));
        if (wstETHAmount > 0) {
            IERC20(wstETH).transferFrom(msg.sender, address(this), wstETHAmount);
        }
        
        // 将 fxUSD 转给调用者（路由器）
        IERC20(fxUSD).transfer(msg.sender, returnAmount);
    }
}

