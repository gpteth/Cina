// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Test.sol";
import "forge-std/console.sol";

// Diamond
import {Diamond, DiamondArgs} from "../contracts/common/EIP2535/Diamond.sol";
import {IDiamondCut} from "../contracts/common/EIP2535/interfaces/IDiamondCut.sol";
import {IDiamond} from "../contracts/common/EIP2535/interfaces/IDiamond.sol";
import {DiamondCutFacet} from "../contracts/common/EIP2535/facets/DiamondCutFacet.sol";
import {DiamondLoupeFacet} from "../contracts/common/EIP2535/facets/DiamondLoupeFacet.sol";
import {OwnershipFacet} from "../contracts/common/EIP2535/facets/OwnershipFacet.sol";

// Facets
import {PositionOperateFlashLoanFacetV2} from "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import {MorphoFlashLoanCallbackFacet} from "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import {RouterManagementFacet} from "../contracts/periphery/facets/RouterManagementFacet.sol";
import {LibRouter} from "../contracts/periphery/libraries/LibRouter.sol";

// Core
import {PoolManager} from "../contracts/core/PoolManager.sol";
import {AaveFundingPool} from "../contracts/core/pool/AaveFundingPool.sol";

// Mocks
import {MockERC20} from "../contracts/mocks/MockERC20.sol";
import {MockMorpho} from "../contracts/mocks/MockMorpho.sol";
import {MockPoolConfiguration} from "../contracts/mocks/MockPoolConfiguration.sol";
import {MockPriceOracle} from "../contracts/mocks/MockPriceOracle.sol";

// Helpers
import {ProxyAdmin} from "../contracts/helpers/ProxyAdmin.sol";
import {TransparentUpgradeableProxyV4} from "../contracts/helpers/TransparentUpgradeableProxyV4.sol";

// Uniswap V4
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

// Reuse existing helpers
import {UniswapV4MultiHopSwapTarget} from "../script/FlashOpenWithMorpho.s.sol";
import {LiquidityAdder} from "../script/UniswapV4FlashOpenWithSwap.s.sol";

/// @title TestPoolManagerForDiamond
/// @notice 测试用 PoolManager 实现
contract TestPoolManagerForDiamond is PoolManager {
    constructor(
        address _fxUSD,
        address _fxBASE,
        address _counterparty,
        address _configuration,
        address _whitelist
    ) PoolManager(_fxUSD, _fxBASE, _counterparty, _configuration, _whitelist) {}

    function upgradeToV2() external {}
}

/// @title TestAaveFundingPoolForDiamond
/// @notice 测试用 AaveFundingPool 实现
contract TestAaveFundingPoolForDiamond is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title DiamondOpenPositionTest
 * @notice 使用真正的 Diamond 代理模式测试全套开仓流程
 * @dev 部署完整的 Diamond + 多 Facet 架构，通过 Diamond fallback 路由调用
 *
 * 测试覆盖:
 *   1. Diamond 部署与 Facet 注册
 *   2. RouterManagementFacet 管理操作
 *   3. 直接开仓 (PoolManager.operate)
 *   4. 闪电贷杠杆开仓 (Diamond → FlashLoanFacetV2 → Morpho → callback → swap)
 *   5. 多倍杠杆: 2x, 3x, 5x
 *   6. 追加仓位
 *   7. 闪电贷平仓
 *   8. 边界/失败用例
 */
contract DiamondOpenPositionTest is Test {
    // ==================
    // 常量
    // ==================
    uint256 constant WSTETH_PRICE_USD = 3000;
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;

    // ==================
    // 合约实例
    // ==================

    // 代币
    MockERC20 public wstETH;
    MockERC20 public usdt;
    MockERC20 public fxUSD;
    MockERC20 public fxBASE;

    // 基础设施
    MockPriceOracle public oracle;
    MockPoolConfiguration public config;
    ProxyAdmin public proxyAdmin;

    // 核心协议
    address public poolManager; // proxy
    address public wstETHPool;  // proxy

    // Diamond
    Diamond public diamond;
    address public diamondAddr;

    // Facets
    DiamondCutFacet public diamondCutFacet;
    DiamondLoupeFacet public diamondLoupeFacet;
    OwnershipFacet public ownershipFacet;
    PositionOperateFlashLoanFacetV2 public flashLoanFacet;
    MorphoFlashLoanCallbackFacet public callbackFacet;
    RouterManagementFacet public managementFacet;

    // Uniswap V4
    UniswapV4PoolManager public v4PoolManager;
    UniswapV4MultiHopSwapTarget public swapTarget;
    PoolKey public pool1Key; // fxUSD/USDT
    PoolKey public pool2Key; // USDT/wstETH

    // 测试账户
    address public admin;
    address public user;
    address public revenuePool;

    // ==================
    // Setup
    // ==================

    function setUp() public {
        admin = address(this);
        user = makeAddr("user");
        revenuePool = makeAddr("revenuePool");

        // 1. 部署基础代币
        wstETH = new MockERC20("Wrapped stETH", "wstETH", 18);
        usdt = new MockERC20("Tether USD", "USDT", 6);
        fxUSD = new MockERC20("fxUSD", "fxUSD", 18);
        fxBASE = new MockERC20("fxBASE", "fxBASE", 18);

        // 2. 部署价格预言机（$3,000 per wstETH）
        uint256 priceWei = WSTETH_PRICE_USD * 1e18;
        oracle = new MockPriceOracle(priceWei, priceWei, priceWei);

        // 3. 部署配置
        config = new MockPoolConfiguration();
        proxyAdmin = new ProxyAdmin(admin);

        // 4. 部署核心协议
        _deployPoolManager();
        _deployWstETHPool();

        // 5. 部署 MockMorpho 到真实地址
        _deployMorphoAtRealAddress();

        // 6. 部署 Uniswap V4
        _deployUniswapV4();

        // 7. 部署 Diamond（核心测试目标）
        _deployDiamond();

        // 8. 设置测试环境
        _setupTestEnvironment();
    }

    // ==================
    // 部署函数
    // ==================

    function _deployPoolManager() internal {
        TestPoolManagerForDiamond impl = new TestPoolManagerForDiamond(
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
        TestAaveFundingPoolForDiamond impl = new TestAaveFundingPoolForDiamond(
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
                uint96(10000 ether),
                uint96(10_000_000 * 1e18)
            )
        );
        require(success, "Failed to register pool");
    }

    function _deployMorphoAtRealAddress() internal {
        MockMorpho tempMorpho = new MockMorpho();
        vm.etch(MORPHO, address(tempMorpho).code);
    }

    function _deployUniswapV4() internal {
        v4PoolManager = new UniswapV4PoolManager(admin);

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

        // 初始化 V4 池价格
        uint160 pool1SqrtPrice;
        if (fxUSDAddr < usdtAddr) {
            pool1SqrtPrice = 79228162514264337593544;
        } else {
            pool1SqrtPrice = 79228162514264337593543950336000000;
        }

        uint160 pool2SqrtPrice;
        if (usdtAddr < wstETHAddr) {
            pool2SqrtPrice = 1446501726624926402955187851362304;
        } else {
            pool2SqrtPrice = 4339505179874779208865563;
        }

        v4PoolManager.initialize(pool1Key, pool1SqrtPrice);
        v4PoolManager.initialize(pool2Key, pool2SqrtPrice);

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
    }

    function _addV4Liquidity() internal {
        LiquidityAdder liquidityAdder = new LiquidityAdder(address(v4PoolManager));

        address fxUSDAddr = address(fxUSD);
        address usdtAddr = address(usdt);
        address wstETHAddr = address(wstETH);

        uint256 fxUSDForLP = 8_000_000 ether;
        fxUSD.mint(admin, fxUSDForLP);

        uint256 usdtForPool1 = 20_000_000 * 1e6;
        uint256 usdtForPool2 = 60_000_000 * 1e6;
        uint256 wstETHForPool2 = 20000 ether;

        usdt.mint(admin, usdtForPool1 + usdtForPool2);
        wstETH.mint(admin, wstETHForPool2);

        IERC20(fxUSDAddr).approve(address(liquidityAdder), type(uint256).max);
        IERC20(usdtAddr).approve(address(liquidityAdder), type(uint256).max);
        IERC20(wstETHAddr).approve(address(liquidityAdder), type(uint256).max);

        // Pool 1: fxUSD/USDT
        {
            int24 tickLower = -887220;
            int24 tickUpper = 887220;
            address token0 = Currency.unwrap(pool1Key.currency0);
            address token1 = Currency.unwrap(pool1Key.currency1);
            uint256 amount0 = (token0 == fxUSDAddr) ? fxUSDForLP : usdtForPool1;
            uint256 amount1 = (token1 == usdtAddr) ? usdtForPool1 : fxUSDForLP;

            liquidityAdder.addLiquidity(
                pool1Key, tickLower, tickUpper,
                5000000000000000000, // 5e18
                token0, token1, amount0, amount1
            );
        }

        // Pool 2: USDT/wstETH
        {
            int24 tickLower = -887270;
            int24 tickUpper = 887270;
            address token0 = Currency.unwrap(pool2Key.currency0);
            address token1 = Currency.unwrap(pool2Key.currency1);
            uint256 amount0 = (token0 == usdtAddr) ? usdtForPool2 : wstETHForPool2;
            uint256 amount1 = (token1 == wstETHAddr) ? wstETHForPool2 : usdtForPool2;

            liquidityAdder.addLiquidity(
                pool2Key, tickLower, tickUpper,
                1000000000000000000, // 1e18
                token0, token1, amount0, amount1
            );
        }
    }

    /**
     * @notice 部署 Diamond 代理 + 注册所有 Facets
     * @dev 这是测试的核心：使用真正的 EIP-2535 Diamond 模式
     *      而不是之前测试中使用的 TestMorphoRouter 合并继承
     */
    function _deployDiamond() internal {
        // 1. 部署各个 Facet 合约
        diamondCutFacet = new DiamondCutFacet();
        diamondLoupeFacet = new DiamondLoupeFacet();
        ownershipFacet = new OwnershipFacet();
        flashLoanFacet = new PositionOperateFlashLoanFacetV2(
            MORPHO, poolManager, address(0), address(fxUSD)
        );
        callbackFacet = new MorphoFlashLoanCallbackFacet(MORPHO);
        managementFacet = new RouterManagementFacet();

        // 2. 构建 FacetCut 数组
        IDiamond.FacetCut[] memory cuts = new IDiamond.FacetCut[](5);

        // DiamondLoupeFacet
        bytes4[] memory loupeSelectors = new bytes4[](4);
        loupeSelectors[0] = DiamondLoupeFacet.facets.selector;
        loupeSelectors[1] = DiamondLoupeFacet.facetFunctionSelectors.selector;
        loupeSelectors[2] = DiamondLoupeFacet.facetAddresses.selector;
        loupeSelectors[3] = DiamondLoupeFacet.facetAddress.selector;
        cuts[0] = IDiamond.FacetCut({
            facetAddress: address(diamondLoupeFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: loupeSelectors
        });

        // OwnershipFacet
        bytes4[] memory ownerSelectors = new bytes4[](2);
        ownerSelectors[0] = OwnershipFacet.transferOwnership.selector;
        ownerSelectors[1] = OwnershipFacet.owner.selector;
        cuts[1] = IDiamond.FacetCut({
            facetAddress: address(ownershipFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: ownerSelectors
        });

        // PositionOperateFlashLoanFacetV2
        bytes4[] memory flashSelectors = new bytes4[](4);
        flashSelectors[0] = PositionOperateFlashLoanFacetV2.openOrAddPositionFlashLoanV2.selector;
        flashSelectors[1] = PositionOperateFlashLoanFacetV2.closeOrRemovePositionFlashLoanV2.selector;
        flashSelectors[2] = PositionOperateFlashLoanFacetV2.onOpenOrAddPositionFlashLoanV2.selector;
        flashSelectors[3] = PositionOperateFlashLoanFacetV2.onCloseOrRemovePositionFlashLoanV2.selector;
        cuts[2] = IDiamond.FacetCut({
            facetAddress: address(flashLoanFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: flashSelectors
        });

        // MorphoFlashLoanCallbackFacet
        bytes4[] memory callbackSelectors = new bytes4[](1);
        callbackSelectors[0] = MorphoFlashLoanCallbackFacet.onMorphoFlashLoan.selector;
        cuts[3] = IDiamond.FacetCut({
            facetAddress: address(callbackFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: callbackSelectors
        });

        // RouterManagementFacet
        bytes4[] memory mgmtSelectors = new bytes4[](7);
        mgmtSelectors[0] = RouterManagementFacet.getSpender.selector;
        mgmtSelectors[1] = RouterManagementFacet.getApprovedTargets.selector;
        mgmtSelectors[2] = RouterManagementFacet.getWhitelisted.selector;
        mgmtSelectors[3] = RouterManagementFacet.getRevenuePool.selector;
        mgmtSelectors[4] = RouterManagementFacet.approveTarget.selector;
        mgmtSelectors[5] = RouterManagementFacet.removeTarget.selector;
        mgmtSelectors[6] = RouterManagementFacet.updateRevenuePool.selector;
        cuts[4] = IDiamond.FacetCut({
            facetAddress: address(managementFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: mgmtSelectors
        });

        // 3. 构建 Diamond
        DiamondArgs memory args = DiamondArgs({
            owner: admin,
            init: address(0),
            initCalldata: ""
        });

        diamond = new Diamond(cuts, args);
        diamondAddr = address(diamond);

        console.log("Diamond deployed at:", diamondAddr);
        console.log("  FlashLoanFacetV2:", address(flashLoanFacet));
        console.log("  CallbackFacet:", address(callbackFacet));
        console.log("  ManagementFacet:", address(managementFacet));

        // 4. 通过 Diamond 配置路由器
        RouterManagementFacet(diamondAddr).approveTarget(
            address(swapTarget),
            address(swapTarget)
        );
        RouterManagementFacet(diamondAddr).updateRevenuePool(revenuePool);
    }

    function _setupTestEnvironment() internal {
        // 为 Morpho 地址铸造 wstETH（闪电贷流动性）
        wstETH.mint(MORPHO, 10000 ether);

        // 为用户铸造 wstETH
        wstETH.mint(user, 100 ether);

        // 用户授权 Diamond
        vm.prank(user);
        wstETH.approve(diamondAddr, type(uint256).max);
    }

    // ==================
    // 辅助函数
    // ==================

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

        bytes memory swapData = abi.encode(fxUSDToMint, borrowAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60); // maxDebtRatio = 100%
        hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);
    }


    // ==================
    // 测试 1: Diamond 部署验证
    // ==================

    /// @notice 验证 Diamond 部署和 Facet 注册
    function test_DiamondDeployment() public view {
        console.log("\n=== Test: Diamond Deployment Verification ===");

        // 验证 Owner
        address owner = OwnershipFacet(diamondAddr).owner();
        assertEq(owner, admin, "Diamond owner should be admin");

        // 验证 approved targets
        address[] memory targets = RouterManagementFacet(diamondAddr).getApprovedTargets();
        assertEq(targets.length, 1, "Should have 1 approved target");
        assertEq(targets[0], address(swapTarget), "Swap target should be approved");

        // 验证 revenue pool
        address revPool = RouterManagementFacet(diamondAddr).getRevenuePool();
        assertEq(revPool, revenuePool, "Revenue pool should be set");

        // 验证 spender
        address spender = RouterManagementFacet(diamondAddr).getSpender(address(swapTarget));
        assertEq(spender, address(swapTarget), "Spender should be swap target");

        console.log("Diamond deployment verified successfully");
    }

    // ==================
    // 测试 2: 直接开仓 (PoolManager.operate)
    // ==================

    /// @notice 测试通过 PoolManager 直接开仓（非 Diamond 路径，作为基线）
    function test_DirectOpenPosition() public {
        console.log("\n=== Test: Direct Open Position via PoolManager ===");

        vm.startPrank(user);

        uint256 collateralAmount = 1 ether;
        uint256 debtAmount = 1800 ether; // 60% debt ratio

        wstETH.approve(poolManager, type(uint256).max);
        IPoolManager(poolManager).operate(
            wstETHPool, 0, int256(collateralAmount), int256(debtAmount)
        );

        // 验证
        uint256 posCount = AaveFundingPool(wstETHPool).balanceOf(user);
        assertEq(posCount, 1, "Should have 1 position");

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, collateralAmount, "Collateral mismatch");
        assertEq(debt, debtAmount, "Debt mismatch");

        uint256 fxUSDBalance = fxUSD.balanceOf(user);
        assertEq(fxUSDBalance, debtAmount, "Should receive fxUSD");

        console.log("Direct open: coll=%s wstETH, debt=%s fxUSD", coll / 1e18, debt / 1e18);
        vm.stopPrank();
    }

    // ==================
    // 测试 3: Diamond 闪电贷 2x 杠杆开仓
    // ==================

    /// @notice 通过 Diamond 代理执行 2x 杠杆闪电贷开仓
    /// @dev 完整流程: user → Diamond(fallback) → FlashLoanFacetV2 → Morpho → callback → swap → settle
    function test_DiamondFlashOpen_2xLeverage() public {
        console.log("\n=== Test: Diamond 2x Leverage Flash Open ===");

        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 1 ether;
        uint256 fxUSDToMint = 4200 ether; // 70% of $6,000

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        // 验证
        uint256 posCount = AaveFundingPool(wstETHPool).balanceOf(user);
        assertEq(posCount, 1, "Should have 1 position");

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 2 ether, "Collateral should be 2 wstETH (1 user + 1 flash)");
        assertEq(debt, fxUSDToMint, "Debt should be 4200 fxUSD");

        // 验证 NFT 归属
        address posOwner = IERC721(wstETHPool).ownerOf(1);
        assertEq(posOwner, user, "Position NFT should belong to user");

        uint256 debtRatio = debt * 100 / (coll * WSTETH_PRICE_USD);
        console.log("2x leverage: coll=%s wstETH, debt=%s fxUSD, ratio=%s%%",
            coll / 1e18, debt / 1e18, debtRatio);
    }

    // ==================
    // 测试 4: Diamond 闪电贷 3x 杠杆开仓
    // ==================

    /// @notice 3x 杠杆
    function test_DiamondFlashOpen_3xLeverage() public {
        console.log("\n=== Test: Diamond 3x Leverage Flash Open ===");

        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 2 ether;
        uint256 fxUSDToMint = 6300 ether; // 70% of $9,000

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 3 ether, "Collateral should be 3 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 6300 fxUSD");

        console.log("3x leverage: coll=%s wstETH, debt=%s fxUSD", coll / 1e18, debt / 1e18);
    }

    // ==================
    // 测试 5: Diamond 闪电贷 5x 杠杆开仓（最大杠杆）
    // ==================

    /// @notice 5x 杠杆
    function test_DiamondFlashOpen_5xLeverage() public {
        console.log("\n=== Test: Diamond 5x Leverage Flash Open ===");

        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 4 ether;
        uint256 fxUSDToMint = 13000 ether; // 86.7% of $15,000

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 5 ether, "Collateral should be 5 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 13000 fxUSD");

        uint256 debtRatio = debt * 100 / (coll * WSTETH_PRICE_USD);
        console.log("5x leverage: coll=%s wstETH, debt=%s fxUSD, ratio=%s%%",
            coll / 1e18, debt / 1e18, debtRatio);
    }

    // ==================
    // 测试 6: 小额开仓
    // ==================

    /// @notice 测试小额开仓 (0.1 wstETH)
    function test_DiamondFlashOpen_SmallAmount() public {
        console.log("\n=== Test: Diamond Small Amount Flash Open ===");

        uint256 initialCollateral = 0.1 ether;
        uint256 borrowAmount = 0.1 ether;
        uint256 fxUSDToMint = 420 ether; // 70% of $600

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(1);
        assertEq(coll, 0.2 ether, "Collateral should be 0.2 wstETH");
        assertEq(debt, fxUSDToMint, "Debt should be 420 fxUSD");

        console.log("Small amount: coll=%s, debt=%s fxUSD", coll, debt / 1e18);
    }

    // ==================
    // 测试 7: 追加仓位
    // ==================

    /// @notice 测试通过 Diamond 向已有仓位追加抵押品
    function test_DiamondFlashOpen_AddToExistingPosition() public {
        console.log("\n=== Test: Diamond Add to Existing Position ===");

        // 第一次开仓
        uint256 initialCollateral = 1 ether;
        uint256 borrowAmount = 1 ether;
        uint256 fxUSDToMint = 4200 ether;

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(initialCollateral, borrowAmount, fxUSDToMint);

        vm.prank(user);
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, borrowAmount, hookData
        );

        uint256 positionId = 1;
        (uint256 coll1, uint256 debt1) = AaveFundingPool(wstETHPool).getPosition(positionId);
        console.log("After 1st open - Coll: %s wstETH, Debt: %s fxUSD", coll1 / 1e18, debt1 / 1e18);

        // 授权 Diamond 转移仓位 NFT
        vm.prank(user);
        AaveFundingPool(wstETHPool).approve(diamondAddr, positionId);

        // 第二次追加
        (LibRouter.ConvertInParams memory params2, bytes memory hookData2) =
            _buildOpenParams(1 ether, 1 ether, 4200 ether);

        vm.prank(user);
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params2, wstETHPool, positionId, 1 ether, hookData2
        );

        (uint256 coll2, uint256 debt2) = AaveFundingPool(wstETHPool).getPosition(positionId);
        assertEq(coll2, 4 ether, "Collateral should be 4 wstETH after adding");
        assertEq(debt2, 8400 ether, "Debt should be 8400 fxUSD after adding");

        // NFT 应返回给用户
        address posOwner = IERC721(wstETHPool).ownerOf(positionId);
        assertEq(posOwner, user, "Position NFT should return to user");

        console.log("After add - Coll: %s wstETH, Debt: %s fxUSD", coll2 / 1e18, debt2 / 1e18);
    }

    // ==================
    // 测试 8: RouterManagement 操作
    // ==================

    /// @notice 测试通过 Diamond 进行路由器管理操作
    function test_DiamondRouterManagement() public {
        console.log("\n=== Test: Diamond Router Management ===");

        // 添加新的 target
        address newTarget = makeAddr("newTarget");
        address newSpender = makeAddr("newSpender");

        RouterManagementFacet(diamondAddr).approveTarget(newTarget, newSpender);

        address[] memory targets = RouterManagementFacet(diamondAddr).getApprovedTargets();
        assertEq(targets.length, 2, "Should have 2 approved targets");

        address spender = RouterManagementFacet(diamondAddr).getSpender(newTarget);
        assertEq(spender, newSpender, "Spender should match");

        // 移除 target
        RouterManagementFacet(diamondAddr).removeTarget(newTarget);
        targets = RouterManagementFacet(diamondAddr).getApprovedTargets();
        assertEq(targets.length, 1, "Should have 1 approved target after removal");

        // 更新 revenue pool
        address newRevPool = makeAddr("newRevPool");
        RouterManagementFacet(diamondAddr).updateRevenuePool(newRevPool);
        assertEq(
            RouterManagementFacet(diamondAddr).getRevenuePool(),
            newRevPool,
            "Revenue pool should be updated"
        );

        console.log("Router management operations verified");
    }

    // ==================
    // 测试 10: 权限控制
    // ==================

    /// @notice 非 owner 不能调用管理函数
    function test_DiamondManagement_OnlyOwner() public {
        console.log("\n=== Test: Diamond Management Only Owner ===");

        address attacker = makeAddr("attacker");

        vm.prank(attacker);
        vm.expectRevert();
        RouterManagementFacet(diamondAddr).approveTarget(makeAddr("target"), makeAddr("spender"));

        vm.prank(attacker);
        vm.expectRevert();
        RouterManagementFacet(diamondAddr).updateRevenuePool(makeAddr("pool"));

        console.log("Access control verified");
    }

    // ==================
    // 测试 11: 余额不足
    // ==================

    /// @notice 用户余额不足时应失败
    function test_DiamondFlashOpen_InsufficientBalance() public {
        address poorUser = makeAddr("poorUser");
        wstETH.mint(poorUser, 0.1 ether);

        vm.prank(poorUser);
        wstETH.approve(diamondAddr, type(uint256).max);

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(1 ether, 1 ether, 4200 ether);

        vm.prank(poorUser);
        vm.expectRevert();
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, 1 ether, hookData
        );
    }

    // ==================
    // 测试 12: 未授权失败
    // ==================

    /// @notice 用户未授权时应失败
    function test_DiamondFlashOpen_NoApproval() public {
        address newUser = makeAddr("newUser");
        wstETH.mint(newUser, 10 ether);
        // 不授权 Diamond

        (LibRouter.ConvertInParams memory params, bytes memory hookData) =
            _buildOpenParams(1 ether, 1 ether, 4200 ether);

        vm.prank(newUser);
        vm.expectRevert();
        PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, 1 ether, hookData
        );
    }

    // ==================
    // 测试 13: 多用户并发开仓
    // ==================

    /// @notice 多用户通过同一 Diamond 开仓
    function test_DiamondFlashOpen_MultipleUsers() public {
        console.log("\n=== Test: Diamond Multiple Users Flash Open ===");

        address user2 = makeAddr("user2");
        address user3 = makeAddr("user3");

        wstETH.mint(user2, 100 ether);
        wstETH.mint(user3, 100 ether);

        vm.prank(user2);
        wstETH.approve(diamondAddr, type(uint256).max);
        vm.prank(user3);
        wstETH.approve(diamondAddr, type(uint256).max);

        // User 1: 2x 杠杆
        {
            (LibRouter.ConvertInParams memory params, bytes memory hookData) =
                _buildOpenParams(1 ether, 1 ether, 4200 ether);
            vm.prank(user);
            PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
                params, wstETHPool, 0, 1 ether, hookData
            );
        }

        // User 2: 3x 杠杆
        {
            (LibRouter.ConvertInParams memory params, bytes memory hookData) =
                _buildOpenParams(2 ether, 4 ether, 12600 ether);
            vm.prank(user2);
            PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
                params, wstETHPool, 0, 4 ether, hookData
            );
        }

        // User 3: 小额
        {
            (LibRouter.ConvertInParams memory params, bytes memory hookData) =
                _buildOpenParams(0.5 ether, 0.5 ether, 2100 ether);
            vm.prank(user3);
            PositionOperateFlashLoanFacetV2(diamondAddr).openOrAddPositionFlashLoanV2(
                params, wstETHPool, 0, 0.5 ether, hookData
            );
        }

        // 验证
        assertEq(AaveFundingPool(wstETHPool).balanceOf(user), 1, "User1 should have 1 position");
        assertEq(AaveFundingPool(wstETHPool).balanceOf(user2), 1, "User2 should have 1 position");
        assertEq(AaveFundingPool(wstETHPool).balanceOf(user3), 1, "User3 should have 1 position");

        (uint256 coll1, uint256 debt1) = AaveFundingPool(wstETHPool).getPosition(1);
        (uint256 coll2, uint256 debt2) = AaveFundingPool(wstETHPool).getPosition(2);
        (uint256 coll3, uint256 debt3) = AaveFundingPool(wstETHPool).getPosition(3);

        assertEq(coll1, 2 ether, "User1 coll");
        assertEq(coll2, 6 ether, "User2 coll");
        assertEq(coll3, 1 ether, "User3 coll");

        console.log("User1: %s wstETH / %s fxUSD", coll1 / 1e18, debt1 / 1e18);
        console.log("User2: %s wstETH / %s fxUSD", coll2 / 1e18, debt2 / 1e18);
        console.log("User3: %s wstETH / %s fxUSD", coll3 / 1e18, debt3 / 1e18);
    }

}

interface IPoolManager {
    function operate(
        address pool,
        uint256 positionId,
        int256 deltaCollateral,
        int256 deltaDebt
    ) external returns (uint256);
}
