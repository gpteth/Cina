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
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {UniswapV4MultiHopSwapTarget} from "../script/FlashOpenWithMorpho.s.sol";
import {LiquidityAdder} from "../script/UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title TestMorphoRouter
 * @notice Morpho 闪电开仓测试路由器
 * @dev 继承 PositionOperateFlashLoanFacetV2 和 MorphoFlashLoanCallbackFacet
 *      使用真实 Morpho Blue 地址 (0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb)
 */
contract TestMorphoRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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

    function setRevenuePool(address revenuePool) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.revenuePool = revenuePool;
    }
}

/**
 * @title TestPoolManagerImpl
 * @notice 测试用池管理器实现
 */
contract TestPoolManagerImpl is PoolManager {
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
 * @title TestAaveFundingPoolImpl
 * @notice 测试用 AaveFundingPool 实现
 */
contract TestAaveFundingPoolImpl is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title FlashOpenWithMorphoTest
 * @notice Morpho Blue 闪电贷 + Uniswap V4 Multi-Hop Swap 开仓单元测试
 * @dev 使用真实 Morpho Blue 地址 (vm.etch 部署 MockMorpho 代码到真实地址)
 *      PoolManager 保持干净状态，不预开仓位
 *      fxUSD/USDT + USDT/wstETH 两跳 V4 Swap
 *
 * 测试用例:
 *   1. 基本 2x 杠杆开仓
 *   2. 3x 杠杆开仓
 *   3. 5x 杠杆开仓（最大杠杆）
 *   4. 小额开仓（0.1 wstETH）
 *   5. 向已有仓位追加抵押品
 *   6. 余额不足失败
 *   7. 未授权失败
 */
contract FlashOpenWithMorphoTest is Test {
    // 常量
    uint256 constant WSTETH_PRICE_USD = 3000; // $3,000 per wstETH
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;

    // 合约实例
    MockERC20 public wstETH;
    MockERC20 public usdt;
    MockERC20 public fxUSD;
    MockERC20 public fxBASE;
    MockPriceOracle public oracle;
    MockPoolConfiguration public config;

    // Uniswap V4
    UniswapV4PoolManager public v4PoolManager;
    UniswapV4MultiHopSwapTarget public swapTarget;
    PoolKey public pool1Key; // fxUSD/USDT
    PoolKey public pool2Key; // USDT/wstETH

    ProxyAdmin public proxyAdmin;
    address public poolManager;
    address public wstETHPool;
    TestMorphoRouter public router;

    // 测试账户
    address public admin;
    address public user;

    function setUp() public {
        admin = address(this);
        user = makeAddr("user");

        // 部署基础代币
        wstETH = new MockERC20("Wrapped stETH", "wstETH", 18);
        usdt = new MockERC20("Tether USD", "USDT", 6);
        fxUSD = new MockERC20("fxUSD", "fxUSD", 18);
        fxBASE = new MockERC20("fxBASE", "fxBASE", 18);

        // 部署价格预言机（$3,000 per wstETH）
        uint256 priceWei = WSTETH_PRICE_USD * 1e18;
        oracle = new MockPriceOracle(priceWei, priceWei, priceWei);

        // 部署配置
        config = new MockPoolConfiguration();
        proxyAdmin = new ProxyAdmin(admin);

        // 部署核心合约
        _deployPoolManager();
        _deployWstETHPool();
        _deployMorphoAtRealAddress();
        _deployUniswapV4();
        _setupTestEnvironment();
    }

    function _deployPoolManager() internal {
        TestPoolManagerImpl impl = new TestPoolManagerImpl(
            address(fxUSD),
            address(fxBASE),
            admin,
            address(config),
            address(0)
        );

        bytes memory initData = abi.encodeWithSignature(
            "initialize(address,uint256,uint256,uint256,address,address,address)",
            admin, 0, 0, 0, admin, admin, admin
        );

        poolManager = address(new TransparentUpgradeableProxyV4(
            address(impl),
            address(proxyAdmin),
            initData
        ));
    }

    function _deployWstETHPool() internal {
        TestAaveFundingPoolImpl impl = new TestAaveFundingPoolImpl(
            poolManager,
            address(config)
        );

        bytes memory initData = abi.encodeWithSignature(
            "initialize(address,string,string,address,address)",
            admin,
            "f(x) wstETH Position",
            "xWstETH",
            address(wstETH),
            address(oracle)
        );

        wstETHPool = address(new TransparentUpgradeableProxyV4(
            address(impl),
            address(proxyAdmin),
            initData
        ));

        AaveFundingPool pool = AaveFundingPool(wstETHPool);
        pool.grantRole(keccak256("EMERGENCY_ROLE"), admin);
        pool.updateDebtRatioRange(1e16, 9e17);       // 1% - 90%
        pool.updateRebalanceRatios(8e17, 2e7);        // 80%, 2%
        pool.updateLiquidateRatios(95e16, 4e7);       // 95%, 4%
        pool.updateBorrowAndRedeemStatus(false, false);

        // 注册池到 PoolManager
        (bool success, ) = poolManager.call(
            abi.encodeWithSignature(
                "registerPool(address,uint96,uint96)",
                wstETHPool,
                uint96(10000 ether),        // 10,000 wstETH 容量
                uint96(10_000_000 * 1e18)   // 10M fxUSD 容量
            )
        );
        require(success, "Failed to register pool");
    }

    /**
     * @notice 使用真实 Morpho Blue 地址部署
     * @dev 将 MockMorpho 的运行时代码放置到真实 Morpho 地址
     *      这样 Router 使用真实地址 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb
     */
    function _deployMorphoAtRealAddress() internal {
        // 部署临时 MockMorpho 获取运行时代码
        MockMorpho tempMorpho = new MockMorpho();

        // 将 MockMorpho 代码放置到真实 Morpho 地址
        vm.etch(MORPHO, address(tempMorpho).code);

        // 使用真实 Morpho 地址构建 Router
        router = new TestMorphoRouter(
            MORPHO,
            poolManager,
            address(0),
            address(fxUSD)
        );
    }

    function _deployUniswapV4() internal {
        // 部署本地 Uniswap V4 PoolManager
        v4PoolManager = new UniswapV4PoolManager(admin);

        // 构建 PoolKeys（根据实际部署的地址排序）
        address fxUSDAddr = address(fxUSD);
        address usdtAddr = address(usdt);
        address wstETHAddr = address(wstETH);

        // Pool 1: fxUSD/USDT
        if (fxUSDAddr < usdtAddr) {
            pool1Key = PoolKey({
                currency0: Currency.wrap(fxUSDAddr),
                currency1: Currency.wrap(usdtAddr),
                fee: 3000,
                tickSpacing: int24(60),
                hooks: IHooks(address(0))
            });
        } else {
            pool1Key = PoolKey({
                currency0: Currency.wrap(usdtAddr),
                currency1: Currency.wrap(fxUSDAddr),
                fee: 3000,
                tickSpacing: int24(60),
                hooks: IHooks(address(0))
            });
        }

        // Pool 2: USDT/wstETH
        if (usdtAddr < wstETHAddr) {
            pool2Key = PoolKey({
                currency0: Currency.wrap(usdtAddr),
                currency1: Currency.wrap(wstETHAddr),
                fee: 500,
                tickSpacing: int24(10),
                hooks: IHooks(address(0))
            });
        } else {
            pool2Key = PoolKey({
                currency0: Currency.wrap(wstETHAddr),
                currency1: Currency.wrap(usdtAddr),
                fee: 500,
                tickSpacing: int24(10),
                hooks: IHooks(address(0))
            });
        }

        // 计算并初始化池价格
        // Pool 1: fxUSD/USDT - 1 fxUSD ≈ 1 USDT
        uint160 pool1SqrtPrice;
        if (fxUSDAddr < usdtAddr) {
            // currency0 = fxUSD(18), currency1 = USDT(6)
            // price = 1e6 / 1e18 = 1e-12
            pool1SqrtPrice = 79228162514264337593544;
        } else {
            // currency0 = USDT(6), currency1 = fxUSD(18)
            // price = 1e18 / 1e6 = 1e12
            pool1SqrtPrice = 79228162514264337593543950336000000;
        }

        // Pool 2: USDT/wstETH - 3000 USDT = 1 wstETH
        uint160 pool2SqrtPrice;
        if (usdtAddr < wstETHAddr) {
            // currency0 = USDT(6), currency1 = wstETH(18)
            pool2SqrtPrice = 1446501726624926402955187851362304;
        } else {
            // currency0 = wstETH(18), currency1 = USDT(6)
            pool2SqrtPrice = 4339505179874779208865563;
        }

        v4PoolManager.initialize(pool1Key, pool1SqrtPrice);
        v4PoolManager.initialize(pool2Key, pool2SqrtPrice);

        // 添加流动性
        _addV4Liquidity();

        // 部署 SwapTarget
        swapTarget = new UniswapV4MultiHopSwapTarget(
            address(v4PoolManager),
            fxUSDAddr,
            usdtAddr,
            wstETHAddr,
            pool1Key,
            pool2Key
        );

        // 配置路由器
        router.approveTarget(address(swapTarget), address(swapTarget));
        router.setRevenuePool(admin);
    }

    /**
     * @notice 添加 V4 流动性
     * @dev 直接 mint fxUSD/USDT/wstETH，不通过 PoolManager 开仓
     *      保持 PoolManager 干净，无预存在仓位
     */
    function _addV4Liquidity() internal {
        LiquidityAdder liquidityAdder = new LiquidityAdder(address(v4PoolManager));

        address fxUSDAddr = address(fxUSD);
        address usdtAddr = address(usdt);
        address wstETHAddr = address(wstETH);

        // 直接 mint fxUSD 用于 V4 流动性（不通过 PoolManager 开仓）
        uint256 fxUSDForLP = 8_000_000 ether;
        fxUSD.mint(admin, fxUSDForLP);

        // Mint USDT and wstETH for liquidity
        uint256 usdtForPool1 = 20_000_000 * 1e6;
        uint256 usdtForPool2 = 60_000_000 * 1e6;
        uint256 wstETHForPool2 = 20000 ether;

        usdt.mint(admin, usdtForPool1 + usdtForPool2);
        wstETH.mint(admin, wstETHForPool2);

        // Approve
        IERC20(fxUSDAddr).approve(address(liquidityAdder), type(uint256).max);
        IERC20(usdtAddr).approve(address(liquidityAdder), type(uint256).max);
        IERC20(wstETHAddr).approve(address(liquidityAdder), type(uint256).max);

        // Pool 1: fxUSD/USDT liquidity
        {
            int24 tickLower = -887220;
            int24 tickUpper = 887220;

            address token0 = Currency.unwrap(pool1Key.currency0);
            address token1 = Currency.unwrap(pool1Key.currency1);
            uint256 amount0 = (token0 == fxUSDAddr) ? fxUSDForLP : usdtForPool1;
            uint256 amount1 = (token1 == usdtAddr) ? usdtForPool1 : fxUSDForLP;

            liquidityAdder.addLiquidity(
                pool1Key,
                tickLower,
                tickUpper,
                5000000000000000000, // 5e18
                token0,
                token1,
                amount0,
                amount1
            );
        }

        // Pool 2: USDT/wstETH liquidity
        {
            int24 tickLower = -887270;
            int24 tickUpper = 887270;

            address token0 = Currency.unwrap(pool2Key.currency0);
            address token1 = Currency.unwrap(pool2Key.currency1);
            uint256 amount0 = (token0 == usdtAddr) ? usdtForPool2 : wstETHForPool2;
            uint256 amount1 = (token1 == wstETHAddr) ? wstETHForPool2 : usdtForPool2;

            liquidityAdder.addLiquidity(
                pool2Key,
                tickLower,
                tickUpper,
                1000000000000000000, // 1e18
                token0,
                token1,
                amount0,
                amount1
            );
        }
    }

    function _setupTestEnvironment() internal {
        // 为真实 Morpho 地址铸造 wstETH（闪电贷流动性）
        wstETH.mint(MORPHO, 10000 ether);

        // 为用户铸造 wstETH
        wstETH.mint(user, 100 ether);

        // 用户授权 Router
        vm.prank(user);
        wstETH.approve(address(router), type(uint256).max);
    }

    // ========================================
    // 辅助函数
    // ========================================

    function _buildOpenParams(
        uint256 initialCollateral,
        uint256 borrowAmount,
        uint256 fxUSDToMint
    ) internal view returns (
        LibRouter.ConvertInParams memory params,
        bytes memory hookData
    ) {
        params = LibRouter.ConvertInParams({
            tokenIn: address(wstETH),
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });

        // swapData = abi.encode(fxUSDToMint, minWstETHOut)
        bytes memory swapData = abi.encode(fxUSDToMint, borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60); // maxDebtRatio = 100%
        hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
    }

    // ========================================
    // 测试用例
    // ========================================

    /**
     * @notice 测试 2x 杠杆闪电开仓
     * @dev 用户提供 1 wstETH，借 1 wstETH，总 2 wstETH
     *      抵押品价值 = 2 * $3,000 = $6,000
     *      铸造 $4,200 fxUSD (70% 债务比率)
     *      Morpho 地址: 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb
     */
    function test_MorphoFlashOpen_2xLeverage() public {
        console.log("\n=== Test: 2x Leverage Flash Open (Morpho + V4 Swap) ===");

        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 1 ether;
        uint256 fxUSDToMint = 4200 ether; // 70% of $6,000

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        // 验证 (PoolManager 干净，用户仓位从 ID 1 开始)
        uint256 positionCount = AaveFundingPool(wstETHPool).balanceOf(user);
        assertEq(positionCount, 1, "Should have 1 position");

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 2 ether, "Collateral should be 2 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 4200 fxUSD");

        console.log("Position Collateral:", coll / 1e18, "wstETH");
        console.log("Position Debt:", debt / 1e18, "fxUSD");
        console.log("Debt Ratio:", debt * 100 / (coll * WSTETH_PRICE_USD), "%");
    }

    /**
     * @notice 测试 3x 杠杆闪电开仓
     */
    function test_MorphoFlashOpen_3xLeverage() public {
        console.log("\n=== Test: 3x Leverage Flash Open (Morpho + V4 Swap) ===");

        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 2 ether;
        uint256 fxUSDToMint = 6300 ether; // 70% of $9,000

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 3 ether, "Collateral should be 3 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 6300 fxUSD");
    }

    /**
     * @notice 测试 5x 杠杆闪电开仓（最大杠杆）
     * @dev 5x 杠杆: 1 wstETH 初始 + 4 wstETH 闪电贷 = 5 wstETH
     *      需铸造足够 fxUSD 以覆盖 4 wstETH 的 swap 输出 + 滑点
     *      抵押品价值 = 5 * $3,000 = $15,000
     *      铸造 $13,000 fxUSD (86.7% 债务比率) 确保 swap 输出覆盖闪电贷
     */
    function test_MorphoFlashOpen_5xLeverage() public {
        console.log("\n=== Test: 5x Leverage Flash Open (Morpho + V4 Swap) ===");

        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 4 ether;
        uint256 fxUSDToMint = 13000 ether; // 86.7% of $15,000 (enough to cover 4 wstETH swap + slippage)

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 5 ether, "Collateral should be 5 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 13000 fxUSD");
    }

    /**
     * @notice 测试小额开仓（0.1 wstETH）
     */
    function test_MorphoFlashOpen_SmallAmount() public {
        console.log("\n=== Test: Small Amount Flash Open (Morpho + V4 Swap) ===");

        uint256 initialCollateral = 0.1 ether;
        uint256 borrowAmount = 0.1 ether;
        uint256 fxUSDToMint = 420 ether; // 70% of $600

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 0.2 ether, "Collateral should be 0.2 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 420 fxUSD");
    }

    /**
     * @notice 测试向已有仓位追加抵押品
     */
    function test_MorphoFlashOpen_AddToExistingPosition() public {
        console.log("\n=== Test: Add to Existing Position (Morpho + V4 Swap) ===");

        // 第一次开仓
        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 1 ether;
        uint256 fxUSDToMint = 4200 ether;

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        // 用户的第一个仓位 ID = 1 (PoolManager 干净，无预存在仓位)
        uint256 positionId = 1;
        (uint256 coll1, uint256 debt1) = AaveFundingPool(wstETHPool).getPosition(positionId);
        console.log("After 1st open - Coll:", coll1 / 1e18, "Debt:", debt1 / 1e18);

        // 第二次追加：追加 1 wstETH + 借 1 wstETH
        uint256 addCollateral = 1 ether;
        uint256 addBorrow = 1 ether;
        uint256 addFxUSD = 4200 ether;

        (LibRouter.ConvertInParams memory params2, bytes memory hookData2) =
            _buildOpenParams(addCollateral, addBorrow, addFxUSD);

        // 用户需要先授权 Router 转移仓位 NFT
        vm.prank(user);
        AaveFundingPool(wstETHPool).approve(address(router), positionId);

        vm.prank(user);
        router.openOrAddPositionFlashLoanV2(
            params2, wstETHPool, positionId, addBorrow, hookData2
        );

        // 验证更新后的仓位
        (uint256 coll2, uint256 debt2) = AaveFundingPool(wstETHPool).getPosition(positionId);
        assertEq(coll2, 4 ether, "Collateral should be 4 wstETH after adding");
        assertEq(debt2, 8400 ether, "Debt should be 8400 fxUSD after adding");
        console.log("After 2nd add - Coll:", coll2 / 1e18, "Debt:", debt2 / 1e18);
    }

    /**
     * @notice 测试余额不足时应该失败
     */
    function test_MorphoFlashOpen_InsufficientBalance() public {
        address poorUser = makeAddr("poorUser");
        wstETH.mint(poorUser, 0.1 ether); // 只有 0.1 wstETH

        vm.prank(poorUser);
        wstETH.approve(address(router), type(uint256).max);

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(1 ether, 1 ether, 4200 ether);

        vm.prank(poorUser);
        vm.expectRevert();
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, 1 ether, hookData
        );
    }

    /**
     * @notice 测试未授权时应该失败
     */
    function test_MorphoFlashOpen_NoApproval() public {
        address newUser = makeAddr("newUser");
        wstETH.mint(newUser, 10 ether);
        // 不授权

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(1 ether, 1 ether, 4200 ether);

        vm.prank(newUser);
        vm.expectRevert();
        router.openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, 1 ether, hookData
        );
    }
}
