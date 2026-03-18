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

/**
 * @title TestRouter
 * @notice 测试用的路由器合约，继承闪贷开仓功能和 Morpho 闪贷回调功能
 * @dev 用于测试闪贷开仓场景，提供目标地址审批功能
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
 * @title TestFlashOpenPosition
 * @notice 闪贷开仓测试脚本
 * @dev 用于测试通过闪贷方式开仓的完整流程
 * 
 * 测试流程：
 * 1. 修复 PoolManager 和 AaveFundingPool 配置
 * 2. 部署 MockMorpho（闪贷提供者）和 TestRouter
 * 3. 设置测试环境（铸造代币、授权等）
 * 4. 执行闪贷开仓操作
 * 5. 检查仓位状态
 */
contract TestFlashOpenPosition is Script {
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
        
        console.log("\n=== Testing Flash Open Position ===");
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
     * @notice 执行闪贷开仓测试
     * @dev 完整的测试流程：
     *      1. 修复 PoolManager 和 AaveFundingPool 配置
     *      2. 部署测试所需的合约（MockMorpho、TestRouter、MockSwapTarget）
     *      3. 设置测试环境（铸造代币、授权等）
     *      4. 执行闪贷开仓操作
     *      5. 检查仓位状态
     */
    function executeTest() internal {
        // 步骤 1: 修复 PoolManager 配置
        fixPoolManager();

        // 步骤 2: 修复 AaveFundingPool (wstETHPool) 配置
        // 2.1 部署新的实现合约（使用有效的配置）
        TestAaveFundingPool newPoolImpl = new TestAaveFundingPool(
            poolManager, // 使用代理地址
            address(config)
        );
        console.log("New AaveFundingPool Impl deployed at:", address(newPoolImpl));

        // 2.2 升级资金池代理合约
        bytes memory poolUpgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(wstETHPool),
            address(newPoolImpl),
            poolUpgradeData
        );
        console.log("wstETHPool upgraded with valid configuration");

        // 2.3 启用借贷功能（以防被暂停）
        // 注意: updateBorrowAndRedeemStatus(borrowPaused, redeemPaused)
        //       我们想要启用，所以传入 false
        AaveFundingPool(wstETHPool).updateBorrowAndRedeemStatus(false, false);
        console.log("Borrow enabled on wstETHPool");

        // 步骤 3: 部署测试合约
        // 3.1 部署 MockMorpho（模拟 Morpho 协议，提供闪贷功能）
        MockMorpho morpho = new MockMorpho();
        console.log("MockMorpho deployed at:", address(morpho));
        
        // 3.2 部署 TestRouter（测试路由器）
        TestRouter router = new TestRouter(address(morpho), poolManager, address(0), fxUSD);
        console.log("TestRouter deployed at:", address(router));
        
        // 步骤 4: 设置测试环境
        MockERC20 wstETH = MockERC20(mockWstETH);
        
        // 为 Morpho 铸造 wstETH（用于提供闪贷）
        wstETH.mint(address(morpho), 10000 ether);
        
        // 为用户铸造 wstETH（初始抵押品）
        wstETH.mint(deployer, 10 ether);
        
        // 授权路由器使用用户的 wstETH
        wstETH.approve(address(router), type(uint256).max);
        
        // 步骤 5: 部署并配置交换目标合约
        // MockSwapTarget 用于在闪贷回调中执行 fxUSD -> wstETH 的交换
        MockSwapTarget swapTarget = new MockSwapTarget(fxUSD, mockWstETH);
        console.log("MockSwapTarget deployed at:", address(swapTarget));
        
        // 批准交换目标，允许路由器调用
        router.approveTarget(address(swapTarget), address(swapTarget));
        
        // 确保 MockSwapTarget 有足够的 wstETH 可以转出
        wstETH.mint(address(swapTarget), 1000 ether);
        
        // 步骤 6: 准备并执行闪贷开仓
        uint256 initialCollateral = 5 ether;  // 用户提供的初始抵押品
        uint256 borrowCollateral = 5 ether;    // 闪贷借入的金额
        
        // 构建转换参数（将初始抵押品转换为 fxUSD）
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: mockWstETH,
            amount: initialCollateral,
            target: address(swapTarget), // 必须是已批准的目标
            data: "",
            minOut: 0,
            signature: ""
        });
        
        // 计算需要铸造的 fxUSD 数量
        // 我们需要偿还 borrowCollateral (5 ETH)
        // 假设价格 $3000，5 ETH = 15000 fxUSD
        // 我们铸造 20000 fxUSD 以确保在债务比率范围内（50% - 85%）
        // 20000 / 30000 = 66.6% 的债务比率
        uint256 fxUSDToMint = 20000 ether; 
        
        // 交换数据：包含需要返回的 wstETH 数量
        bytes memory swapData = abi.encode(borrowCollateral); 
        
        // miscData: minDebtRatio (60 bits) | maxDebtRatio (60 bits)
        // 设置最大比率为 1e18 (100%)，允许任何有效的比率
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);

        // 构建回调数据，包含：
        // - miscData: 债务比率限制
        // - fxUSDToMint: 要铸造的 fxUSD 数量
        // - swapTarget: 交换目标地址
        // - swapData: 交换数据
        bytes memory callbackData = abi.encode(
            miscData, 
            fxUSDToMint,
            address(swapTarget),
            swapData
        );
        
        console.log("\n--- Step: Executing Flash Open ---");
        console.log("Initial Collateral:", initialCollateral);
        console.log("Flash Loan Borrow:", borrowCollateral);
        console.log("Minting fxUSD:", fxUSDToMint);
        
        // 执行闪贷开仓操作
        router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0, // 新仓位（positionId = 0 表示创建新仓位）
            borrowCollateral,
            callbackData
        );
        
        console.log("Flash Open executed successfully!");
        
        // 检查仓位状态
        checkPosition();
    }
    
    /**
     * @notice 检查用户仓位状态
     * @dev 查询用户的仓位 NFT 余额，并尝试获取第一个仓位的详细信息
     */
    function checkPosition() internal view {
        // 查询用户的仓位 NFT 余额
        uint256 balance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);
        
        if (balance > 0) {
            console.log("User has %s position(s)", balance);
            // 尝试获取仓位 1 的详细信息（假设是第一个仓位）
            try AaveFundingPool(wstETHPool).getPosition(1) returns (uint256 coll, uint256 debt) {
                 console.log("Position 1 Collateral:", coll);
                 console.log("Position 1 Debt:", debt);
            } catch {
                 console.log("Position 1 not accessible or not existent");
            }
        } else {
            console.log("Error: No position found for user");
        }
    }
}

/**
 * @title MockSwapTarget
 * @notice 模拟交换目标合约，用于处理 fxUSD -> wstETH 的交换
 * @dev 在闪贷回调中，路由器会调用此合约来执行代币交换
 *      此合约接收 fxUSD，返回 wstETH
 */
contract MockSwapTarget {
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
     * @notice 回退函数，处理交换逻辑
     * @dev 当路由器调用此合约时：
     *      1. 从 msg.data 解码期望返回的 wstETH 数量
     *      2. 将相应数量的 wstETH 转给调用者（路由器）
     * 
     *      注意：此合约应该已经持有足够的 wstETH（在测试中预先铸造）
     */
    fallback() external payable {
        // 从调用数据中解码期望返回的 wstETH 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 将 wstETH 转给调用者（路由器）
        IERC20(wstETH).transfer(msg.sender, returnAmount);
    }
}
