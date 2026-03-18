// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Test.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";
import "../contracts/mocks/MockPriceOracle.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import "../contracts/helpers/ProxyAdmin.sol";
import "../contracts/helpers/TransparentUpgradeableProxyV4.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title TestWBTCRouter
 * @notice WBTC 闪电开仓测试路由器
 */
contract TestWBTCRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.approvedTargets.add(target);
        $.spenders[target] = spender;
    }
}

/**
 * @title TestWBTCPoolManager
 * @notice 测试用池管理器
 */
contract TestWBTCPoolManager is PoolManager {
    constructor(
        address _fxUSD,
        address _fxBASE,
        address _counterparty,
        address _configuration,
        address _whitelist
    ) PoolManager(_fxUSD, _fxBASE, _counterparty, _configuration, _whitelist) {}

    function upgradeToV2() external {}
}

/**
 * @title TestWBTCAaveFundingPool
 * @notice 测试用 WBTC 资金池
 */
contract TestWBTCAaveFundingPool is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title MockSwapTarget
 * @notice 模拟交换目标
 */
contract MockSwapTarget {
    address public tokenOut;
    uint256 public amountOut;
    
    constructor() {}
    
    receive() external payable {}
    
    function setTokenOut(address _tokenOut, uint256 _amountOut) external {
        tokenOut = _tokenOut;
        amountOut = _amountOut;
    }

    fallback() external payable {
        uint256 returnAmount;
        if (msg.data.length >= 32) {
            returnAmount = abi.decode(msg.data, (uint256));
        } else {
            returnAmount = amountOut;
        }
        
        if (returnAmount > 0 && tokenOut != address(0)) {
            IERC20(tokenOut).transfer(msg.sender, returnAmount);
        }
    }
}

/**
 * @title FlashOpenWBTCTest
 * @notice WBTC 闪电开仓单元测试
 * @dev 测试用例：
 *      1. 基本闪电开仓
 *      2. 不同杠杆倍数
 *      3. 边界条件
 *      4. 错误处理
 */
contract FlashOpenWBTCTest is Test {
    // 常量
    uint256 constant WBTC_DECIMALS = 8;
    uint256 constant WBTC_UNIT = 10 ** WBTC_DECIMALS;
    uint256 constant BTC_PRICE_USD = 100000; // $100,000
    
    // 合约实例
    MockERC20 public wbtc;
    MockERC20 public fxUSD;
    MockERC20 public fxBASE;
    MockPriceOracle public wbtcOracle;
    MockPoolConfiguration public config;
    MockMorpho public morpho;
    MockSwapTarget public swapTarget;
    
    ProxyAdmin public proxyAdmin;
    address public poolManager;
    address public wbtcPool;
    TestWBTCRouter public router;
    
    // 测试账户
    address public admin;
    address public user;
    
    function setUp() public {
        admin = address(this);
        user = makeAddr("user");
        
        // 部署基础代币
        wbtc = new MockERC20("Wrapped BTC", "WBTC", 8);
        fxUSD = new MockERC20("fxUSD", "fxUSD", 18);
        fxBASE = new MockERC20("fxBASE", "fxBASE", 18);
        
        // 部署价格预言机（返回 $100,000）
        // MockPriceOracle(anchorPrice, minPrice, maxPrice)
        uint256 btcPriceWei = BTC_PRICE_USD * 1e18;
        wbtcOracle = new MockPriceOracle(btcPriceWei, btcPriceWei, btcPriceWei);
        
        // 部署配置合约
        config = new MockPoolConfiguration();
        
        // 部署代理管理员
        proxyAdmin = new ProxyAdmin(admin);
        
        // 部署 PoolManager
        deployPoolManager();
        
        // 部署 WBTC Pool
        deployWBTCPool();
        
        // 部署 Morpho 和 Router
        deployMorphoAndRouter();
        
        // 部署 SwapTarget
        deploySwapTarget();
        
        // 设置测试环境
        setupTestEnvironment();
    }
    
    function deployPoolManager() internal {
        // 部署实现合约
        TestWBTCPoolManager impl = new TestWBTCPoolManager(
            address(fxUSD),
            address(fxBASE),
            admin, // pegKeeper
            address(config),
            address(0) // 无白名单
        );
        
        // 部署代理
        // initialize(admin, expenseRatio, harvesterRatio, flashLoanFeeRatio, treasury, revenuePool, reservePool)
        bytes memory initData = abi.encodeWithSignature(
            "initialize(address,uint256,uint256,uint256,address,address,address)",
            admin,      // admin
            0,          // expenseRatio
            0,          // harvesterRatio
            0,          // flashLoanFeeRatio
            admin,      // treasury
            admin,      // revenuePool
            admin       // reservePool
        );
        
        poolManager = address(new TransparentUpgradeableProxyV4(
            address(impl),
            address(proxyAdmin),
            initData
        ));
        
        console.log("PoolManager deployed at:", poolManager);
    }
    
    function deployWBTCPool() internal {
        // 部署实现合约
        TestWBTCAaveFundingPool impl = new TestWBTCAaveFundingPool(
            poolManager,
            address(config)
        );
        
        // 部署代理
        bytes memory initData = abi.encodeWithSignature(
            "initialize(address,string,string,address,address)",
            admin,
            "f(x) WBTC Position",
            "xWBTC",
            address(wbtc),
            address(wbtcOracle)
        );
        
        wbtcPool = address(new TransparentUpgradeableProxyV4(
            address(impl),
            address(proxyAdmin),
            initData
        ));
        
        console.log("WBTC Pool deployed at:", wbtcPool);
        
        // 配置池参数
        AaveFundingPool pool = AaveFundingPool(wbtcPool);
        
        // 授予 EMERGENCY_ROLE
        bytes32 EMERGENCY_ROLE = keccak256("EMERGENCY_ROLE");
        pool.grantRole(EMERGENCY_ROLE, admin);
        
        // 设置债务比率范围：1% - 90%
        pool.updateDebtRatioRange(1e16, 9e17);
        
        // 设置再平衡参数
        pool.updateRebalanceRatios(8e17, 2e7); // 80%, 2%
        
        // 设置清算参数
        pool.updateLiquidateRatios(95e16, 4e7); // 95%, 4%
        
        // 启用借贷
        pool.updateBorrowAndRedeemStatus(false, false);
        
        // 注册池到 PoolManager
        (bool success, ) = poolManager.call(
            abi.encodeWithSignature(
                "registerPool(address,uint96,uint96)",
                wbtcPool,
                uint96(100 * WBTC_UNIT), // 100 WBTC 容量
                uint96(5_000_000 * 1e18)  // 5M fxUSD 容量
            )
        );
        require(success, "Failed to register pool");
    }
    
    function deployMorphoAndRouter() internal {
        // 部署 MockMorpho
        morpho = new MockMorpho();
        console.log("MockMorpho deployed at:", address(morpho));
        
        // 部署 Router
        router = new TestWBTCRouter(
            address(morpho),
            poolManager,
            address(0),
            address(fxUSD)
        );
        console.log("Router deployed at:", address(router));
    }
    
    function deploySwapTarget() internal {
        swapTarget = new MockSwapTarget();
        console.log("SwapTarget deployed at:", address(swapTarget));
        
        // 批准 SwapTarget
        router.approveTarget(address(swapTarget), address(swapTarget));
    }
    
    function setupTestEnvironment() internal {
        // 为 Morpho 铸造 WBTC（用于闪电贷）
        wbtc.mint(address(morpho), 1000 * WBTC_UNIT);
        
        // 为 SwapTarget 铸造 WBTC（用于交换）
        wbtc.mint(address(swapTarget), 1000 * WBTC_UNIT);
        
        // 为用户铸造 WBTC
        wbtc.mint(user, 10 * WBTC_UNIT);
        
        // 用户授权 Router
        vm.prank(user);
        wbtc.approve(address(router), type(uint256).max);
    }
    
    // ========================================
    // 测试用例
    // ========================================
    
    /**
     * @notice 测试基本闪电开仓（2x 杠杆）
     */
    function test_FlashOpenWBTC_BasicLeverage() public {
        console.log("\n=== Test: Basic Flash Open (2x Leverage) ===");
        
        uint256 initialCollateral = 1 * WBTC_UNIT; // 1 WBTC
        uint256 borrowAmount = 1 * WBTC_UNIT;      // 借 1 WBTC，总共 2 WBTC
        uint256 fxUSDToMint = 140000 ether;        // 铸造 $140,000 fxUSD (70% 债务比率)
        
        // 配置 SwapTarget
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        // 构建参数
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60); // maxDebtRatio = 100%
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        // 执行闪电开仓
        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0, // 新仓位
            borrowAmount,
            hookData
        );
        
        // 验证仓位
        uint256 positionBalance = AaveFundingPool(wbtcPool).balanceOf(user);
        assertEq(positionBalance, 1, "User should have 1 position");
        
        (uint256 coll, uint256 debt) = AaveFundingPool(wbtcPool).getPosition(1);
        console.log("Position Collateral (scaled):", coll);
        console.log("Position Debt:", debt / 1e18, "fxUSD");
        
        // 注意：合约内部将 8 位小数的 WBTC 转换为 18 位小数存储
        // 2 WBTC (8 decimals) = 2e8 -> 2e18 (18 decimals)
        uint256 expectedCollScaled = 2 * WBTC_UNIT * 1e10; // 2 WBTC scaled to 18 decimals
        assertEq(coll, expectedCollScaled, "Collateral should be 2 WBTC (scaled to 18 decimals)");
        
        // 验证债务
        assertEq(debt, fxUSDToMint, "Debt should match minted fxUSD");
    }
    
    /**
     * @notice 测试 1.5x 杠杆
     */
    function test_FlashOpenWBTC_1_5xLeverage() public {
        console.log("\n=== Test: Flash Open (1.5x Leverage) ===");
        
        uint256 initialCollateral = 1 * WBTC_UNIT;     // 1 WBTC
        uint256 borrowAmount = WBTC_UNIT / 2;          // 借 0.5 WBTC，总共 1.5 WBTC
        uint256 fxUSDToMint = 105000 ether;            // 铸造 $105,000 fxUSD (70% 债务比率)
        
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60);
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,
            borrowAmount,
            hookData
        );
        
        uint256 positionBalance = AaveFundingPool(wbtcPool).balanceOf(user);
        assertEq(positionBalance, 1, "User should have 1 position");
        
        (uint256 coll, ) = AaveFundingPool(wbtcPool).getPosition(1);
        // 合约内部将 8 位小数转换为 18 位小数
        uint256 expectedCollScaled = (initialCollateral + borrowAmount) * 1e10;
        assertEq(coll, expectedCollScaled, "Collateral should be 1.5 WBTC (scaled)");
    }
    
    /**
     * @notice 测试 5x 杠杆（最大杠杆）
     */
    function test_FlashOpenWBTC_5xLeverage() public {
        console.log("\n=== Test: Flash Open (5x Leverage) ===");
        
        uint256 initialCollateral = 1 * WBTC_UNIT;     // 1 WBTC
        uint256 borrowAmount = 4 * WBTC_UNIT;          // 借 4 WBTC，总共 5 WBTC
        uint256 fxUSDToMint = 350000 ether;            // 铸造 $350,000 fxUSD (70% 债务比率)
        
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60);
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,
            borrowAmount,
            hookData
        );
        
        (uint256 coll, ) = AaveFundingPool(wbtcPool).getPosition(1);
        uint256 expectedCollScaled = 5 * WBTC_UNIT * 1e10;
        assertEq(coll, expectedCollScaled, "Collateral should be 5 WBTC (scaled)");
    }
    
    /**
     * @notice 测试小额开仓（0.01 WBTC）
     */
    function test_FlashOpenWBTC_SmallAmount() public {
        console.log("\n=== Test: Flash Open (Small Amount) ===");
        
        uint256 initialCollateral = WBTC_UNIT / 100;   // 0.01 WBTC
        uint256 borrowAmount = WBTC_UNIT / 100;        // 借 0.01 WBTC
        uint256 fxUSDToMint = 1400 ether;              // 铸造 $1,400 fxUSD
        
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60);
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,
            borrowAmount,
            hookData
        );
        
        (uint256 coll, ) = AaveFundingPool(wbtcPool).getPosition(1);
        uint256 expectedCollScaled = 2 * WBTC_UNIT / 100 * 1e10;
        assertEq(coll, expectedCollScaled, "Collateral should be 0.02 WBTC (scaled)");
    }
    
    /**
     * @notice 测试余额不足时应该失败
     */
    function test_FlashOpenWBTC_InsufficientBalance() public {
        console.log("\n=== Test: Insufficient Balance ===");
        
        address poorUser = makeAddr("poorUser");
        
        // 只给 0.1 WBTC
        wbtc.mint(poorUser, WBTC_UNIT / 10);
        vm.prank(poorUser);
        wbtc.approve(address(router), type(uint256).max);
        
        uint256 initialCollateral = 1 * WBTC_UNIT; // 尝试使用 1 WBTC
        uint256 borrowAmount = 1 * WBTC_UNIT;
        uint256 fxUSDToMint = 140000 ether;
        
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60);
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        vm.prank(poorUser);
        vm.expectRevert(); // 应该因余额不足而失败
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,
            borrowAmount,
            hookData
        );
    }
    
    /**
     * @notice 测试未授权时应该失败
     */
    function test_FlashOpenWBTC_NoApproval() public {
        console.log("\n=== Test: No Approval ===");
        
        address newUser = makeAddr("newUser");
        wbtc.mint(newUser, 10 * WBTC_UNIT);
        // 注意：没有授权
        
        uint256 initialCollateral = 1 * WBTC_UNIT;
        uint256 borrowAmount = 1 * WBTC_UNIT;
        uint256 fxUSDToMint = 140000 ether;
        
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60);
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        vm.prank(newUser);
        vm.expectRevert(); // 应该因未授权而失败
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,
            borrowAmount,
            hookData
        );
    }
    
    // ========================================
    // Fuzz 测试
    // ========================================
    
    /**
     * @notice Fuzz 测试：不同杠杆倍数
     * @param leverageBps 杠杆倍数（基点，15000-50000）
     */
    function testFuzz_FlashOpenWBTC_Leverage(uint256 leverageBps) public {
        // 限制杠杆范围：1.5x - 5x
        leverageBps = bound(leverageBps, 15000, 50000);
        console.log("Bound result", leverageBps);
        
        uint256 initialCollateral = 1 * WBTC_UNIT;
        // borrowAmount = initialCollateral * (leverage - 1)
        uint256 borrowAmount = initialCollateral * (leverageBps - 10000) / 10000;
        uint256 totalCollateral = initialCollateral + borrowAmount;
        
        // 计算 fxUSD（70% 债务比率）
        // totalCollateral * BTC_PRICE * 0.7
        uint256 fxUSDToMint = totalCollateral * BTC_PRICE_USD * 70 / 100 * 1e10; // 转换为 18 decimals
        
        swapTarget.setTokenOut(address(wbtc), borrowAmount);
        
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wbtc),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });
        
        bytes memory swapData = abi.encode(borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60);
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
        
        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,
            borrowAmount,
            hookData
        );
        
        (uint256 coll, ) = AaveFundingPool(wbtcPool).getPosition(1);
        // 合约内部将 8 位小数转换为 18 位小数
        uint256 expectedCollScaled = totalCollateral * 1e10;
        assertEq(coll, expectedCollScaled, "Collateral should match expected (scaled)");
    }
}
