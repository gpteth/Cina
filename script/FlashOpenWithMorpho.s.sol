// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/IPoolManager.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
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
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

import {LiquidityAdder} from "./UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title MorphoFlashRouter
 * @notice 使用 Morpho Blue 闪电贷的开仓路由器
 * @dev 继承 PositionOperateFlashLoanFacetV2 和 MorphoFlashLoanCallbackFacet
 *      Morpho Blue 闪电贷费率为 0，适合杠杆开仓场景
 */
contract MorphoFlashRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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

    /// @notice 添加批准的交换目标
    /// @param target 交换目标合约地址
    /// @param spender 代币支出者地址
    function approveTarget(address target, address spender) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.approvedTargets.add(target);
        $.spenders[target] = spender;
    }

    /// @notice 设置收益池地址
    /// @param revenuePool 收益池地址
    function setRevenuePool(address revenuePool) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.revenuePool = revenuePool;
    }
}

/**
 * @title UniswapV4MultiHopSwapTarget
 * @notice Swap target compatible with PositionOperateFlashLoanFacetV2._swap()
 * @dev 执行两跳 V4 swap: fxUSD -> USDT -> wstETH
 *
 * _swap() 流程:
 *   1. approve swapTarget 使用 fxUSD
 *   2. swapTarget.call(swapData)
 *   3. 检测 wstETH 余额变化
 *
 * 本合约收到 call 后:
 *   1. transferFrom 拉取 fxUSD
 *   2. 调用 V4.unlock()
 *   3. unlockCallback 中执行两跳 swap
 *   4. 将 wstETH 转回 caller (MorphoFlashRouter)
 */
contract UniswapV4MultiHopSwapTarget is IUnlockCallback {
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;

    UniswapV4PoolManager public immutable v4PoolManager;
    address public immutable fxUSD;
    address public immutable usdt;
    address public immutable wstETH;

    PoolKey public pool1Key; // fxUSD/USDT
    PoolKey public pool2Key; // USDT/wstETH

    struct SwapCallbackData {
        address caller;
        uint256 fxUSDAmount;
        uint256 minWstETHOut;
    }

    constructor(
        address _v4PoolManager,
        address _fxUSD,
        address _usdt,
        address _wstETH,
        PoolKey memory _pool1Key,
        PoolKey memory _pool2Key
    ) {
        v4PoolManager = UniswapV4PoolManager(_v4PoolManager);
        fxUSD = _fxUSD;
        usdt = _usdt;
        wstETH = _wstETH;
        pool1Key = _pool1Key;
        pool2Key = _pool2Key;
    }

    /**
     * @notice 回退函数，被 _swap() 通过 swapTarget.call(swapData) 调用
     * @dev swapData = abi.encode(fxUSDAmount, minWstETHOut)
     *      调用前 _swap() 已经 approve 本合约使用 fxUSD
     */
    fallback() external payable {
        (uint256 fxUSDAmount, uint256 minWstETHOut) = abi.decode(msg.data, (uint256, uint256));

        // 从 caller (MorphoFlashRouter) 拉取 fxUSD
        IERC20(fxUSD).safeTransferFrom(msg.sender, address(this), fxUSDAmount);

        console.log("  [SwapTarget] Pulled fxUSD:", fxUSDAmount);

        // 调用 V4 unlock 执行两跳 swap
        SwapCallbackData memory cbData = SwapCallbackData({
            caller: msg.sender,
            fxUSDAmount: fxUSDAmount,
            minWstETHOut: minWstETHOut
        });

        v4PoolManager.unlock(abi.encode(cbData));
    }

    receive() external payable {}

    /**
     * @notice Uniswap V4 unlock 回调
     * @dev 在回调中执行两跳 swap: fxUSD -> USDT -> wstETH
     *      动态判断 zeroForOne 方向
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(v4PoolManager), "Not V4 PM");

        SwapCallbackData memory cbData = abi.decode(data, (SwapCallbackData));

        // === Swap 1: fxUSD -> USDT ===
        bool swap1ZeroForOne = (fxUSD < usdt);
        console.log("  [SwapTarget] Swap 1: fxUSD -> USDT, zeroForOne:", swap1ZeroForOne);

        IERC20(fxUSD).forceApprove(address(v4PoolManager), cbData.fxUSDAmount);

        SwapParams memory swap1Params = SwapParams({
            zeroForOne: swap1ZeroForOne,
            amountSpecified: -int256(cbData.fxUSDAmount), // exactIn
            sqrtPriceLimitX96: swap1ZeroForOne
                ? TickMath.MIN_SQRT_PRICE + 1
                : TickMath.MAX_SQRT_PRICE - 1
        });

        BalanceDelta delta1 = v4PoolManager.swap(pool1Key, swap1Params, "");

        // 根据方向确定输入和输出
        uint256 fxUSDPaid;
        uint256 usdtReceived;
        if (swap1ZeroForOne) {
            fxUSDPaid = uint256(uint128(int128(-delta1.amount0())));
            usdtReceived = uint256(uint128(delta1.amount1()));
        } else {
            fxUSDPaid = uint256(uint128(int128(-delta1.amount1())));
            usdtReceived = uint256(uint128(delta1.amount0()));
        }

        console.log("  [SwapTarget] fxUSD paid:", fxUSDPaid);
        console.log("  [SwapTarget] USDT received:", usdtReceived);

        // Settle fxUSD (pay to V4 PM)
        Currency.wrap(fxUSD).settle(
            IUniswapV4PoolManager(v4PoolManager),
            address(this),
            fxUSDPaid,
            false
        );

        // Take USDT (receive from V4 PM)
        Currency.wrap(usdt).take(
            IUniswapV4PoolManager(v4PoolManager),
            address(this),
            usdtReceived,
            false
        );

        // === Swap 2: USDT -> wstETH ===
        bool swap2ZeroForOne = (usdt < wstETH);
        console.log("  [SwapTarget] Swap 2: USDT -> wstETH, zeroForOne:", swap2ZeroForOne);

        IERC20(usdt).forceApprove(address(v4PoolManager), usdtReceived);

        SwapParams memory swap2Params = SwapParams({
            zeroForOne: swap2ZeroForOne,
            amountSpecified: -int256(usdtReceived), // exactIn, use all USDT
            sqrtPriceLimitX96: swap2ZeroForOne
                ? TickMath.MIN_SQRT_PRICE + 1
                : TickMath.MAX_SQRT_PRICE - 1
        });

        BalanceDelta delta2 = v4PoolManager.swap(pool2Key, swap2Params, "");

        // 根据方向确定输入和输出
        uint256 usdtPaid;
        uint256 wstETHReceived;
        if (swap2ZeroForOne) {
            usdtPaid = uint256(uint128(int128(-delta2.amount0())));
            wstETHReceived = uint256(uint128(delta2.amount1()));
        } else {
            usdtPaid = uint256(uint128(int128(-delta2.amount1())));
            wstETHReceived = uint256(uint128(delta2.amount0()));
        }

        console.log("  [SwapTarget] USDT paid:", usdtPaid);
        console.log("  [SwapTarget] wstETH received:", wstETHReceived);

        // Settle USDT (pay to V4 PM)
        Currency.wrap(usdt).settle(
            IUniswapV4PoolManager(v4PoolManager),
            address(this),
            usdtPaid,
            false
        );

        // Take wstETH (receive from V4 PM)
        Currency.wrap(wstETH).take(
            IUniswapV4PoolManager(v4PoolManager),
            address(this),
            wstETHReceived,
            false
        );

        console.log("  [SwapTarget] wstETH balance:", IERC20(wstETH).balanceOf(address(this)));

        // Transfer wstETH back to caller (MorphoFlashRouter)
        IERC20(wstETH).safeTransfer(cbData.caller, wstETHReceived);

        console.log("  [SwapTarget] Transferred wstETH to router:", wstETHReceived);

        // Return any remaining USDT dust to caller
        uint256 remainingUSDT = IERC20(usdt).balanceOf(address(this));
        if (remainingUSDT > 0) {
            IERC20(usdt).safeTransfer(cbData.caller, remainingUSDT);
            console.log("  [SwapTarget] USDT dust returned:", remainingUSDT);
        }

        return "";
    }
}

/**
 * @title FlashOpenWithMorpho
 * @notice 使用 Morpho Blue 闪电贷 + Uniswap V4 两跳 Swap 执行杠杆开仓
 * @dev 流程:
 *   1. 部署 MorphoFlashRouter
 *   2. 初始化两个 V4 池: fxUSD/USDT 和 USDT/wstETH
 *   3. 添加流动性到两个池
 *   4. 部署 UniswapV4MultiHopSwapTarget
 *   5. 执行 Morpho 闪电贷开仓:
 *      - 用户提供 1 wstETH 初始抵押品
 *      - Morpho 闪电贷借入 2 wstETH
 *      - 总共 3 wstETH 存入 FxProtocol, 铸造 7000 fxUSD
 *      - fxUSD 通过两跳 swap: fxUSD -> USDT -> wstETH
 *      - 用 swap 得到的 wstETH 偿还 Morpho 闪电贷
 *
 * 使用方法:
 *   forge script script/FlashOpenWithMorpho.s.sol:FlashOpenWithMorpho \
 *     --rpc-url $SEPOLIA_RPC_URL --broadcast -vvv
 */
contract FlashOpenWithMorpho is Script {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IUniswapV4PoolManager;

    // ==========================================
    // 常量
    // ==========================================
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant UNISWAP_V4_PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    // fxUSD/USDT 池参数
    // fxUSD (0x2f7A) < USDT (0x45Dd)
    // 1 fxUSD ≈ 1 USDT, 但 fxUSD 是 18 decimals, USDT 是 6 decimals
    // price = USDT/fxUSD = 1e6/1e18 = 1e-12
    // sqrtPriceX96 = sqrt(1e-12) * 2^96 = 1e-6 * 2^96 = 79228162514264337593544
    uint160 constant FXUSD_USDT_SQRT_PRICE_X96 = 79228162514264337593544;
    uint24 constant FXUSD_USDT_FEE = 3000;
    int24 constant FXUSD_USDT_TICK_SPACING = 60;

    // USDT/wstETH 池参数 (与 FlashOpenWithUSDT 一致)
    // USDT (0x45Dd) < wstETH (0x4709)
    // 3000 USDT = 1 wstETH
    uint160 constant USDT_WSTETH_SQRT_PRICE_X96 = 1446501726624926402955187851362304;
    uint24 constant USDT_WSTETH_FEE = 500;
    int24 constant USDT_WSTETH_TICK_SPACING = 10;

    // FxProtocol 地址 (从部署文件加载)
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address deployer;

    // 部署的合约
    MorphoFlashRouter router;
    UniswapV4MultiHopSwapTarget swapTarget;
    PoolKey pool1Key; // fxUSD/USDT
    PoolKey pool2Key; // USDT/wstETH

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=============================================");
        console.log("  Morpho Flash Loan + Uniswap V4 Multi-Hop");
        console.log("=============================================");
        console.log("User:", deployer);

        _loadAddresses();

        console.log("\nAddresses:");
        console.log("  Morpho Blue:", MORPHO);
        console.log("  Uniswap V4 PM:", UNISWAP_V4_PM);
        console.log("  FxProtocol PM:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  USDT:", USDT);
        console.log("  MockWstETH:", MOCK_WSTETH);

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: 部署 MorphoFlashRouter
        _deployRouter();

        // Step 2: 构建 PoolKeys
        _buildPoolKeys();

        // Step 3: 初始化 V4 池
        _initializePools();

        // Step 4: 添加流动性
        _addLiquidity();

        // Step 5: 部署 SwapTarget
        _deploySwapTarget();

        // Step 6: 配置 Router
        _configureRouter();

        // Step 7: 准备环境 (Morpho + 用户)
        _prepareEnvironment();

        // Step 8: 执行闪电贷开仓
        _executeFlashOpen();

        vm.stopBroadcast();
    }

    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
    }

    function _deployRouter() internal {
        console.log("\n--- Step 1: Deploy MorphoFlashRouter ---");
        router = new MorphoFlashRouter(
            MORPHO,
            poolManager,
            address(0), // 无智能钱包白名单
            fxUSD
        );
        console.log("  Router:", address(router));
    }

    function _buildPoolKeys() internal {
        console.log("\n--- Step 2: Build PoolKeys ---");

        // Pool 1: fxUSD/USDT
        // fxUSD (0x2f7A) < USDT (0x45Dd)
        pool1Key = PoolKey({
            currency0: Currency.wrap(fxUSD),
            currency1: Currency.wrap(USDT),
            fee: FXUSD_USDT_FEE,
            tickSpacing: FXUSD_USDT_TICK_SPACING,
            hooks: IHooks(address(0))
        });
        console.log("  Pool 1 (fxUSD/USDT): fee=3000, tickSpacing=60");

        // Pool 2: USDT/wstETH
        // USDT (0x45Dd) < wstETH (0x4709)
        pool2Key = PoolKey({
            currency0: Currency.wrap(USDT),
            currency1: Currency.wrap(MOCK_WSTETH),
            fee: USDT_WSTETH_FEE,
            tickSpacing: USDT_WSTETH_TICK_SPACING,
            hooks: IHooks(address(0))
        });
        console.log("  Pool 2 (USDT/wstETH): fee=500, tickSpacing=10");
    }

    function _initializePools() internal {
        console.log("\n--- Step 3: Initialize V4 Pools ---");

        UniswapV4PoolManager v4PM = UniswapV4PoolManager(UNISWAP_V4_PM);

        // Pool 1: fxUSD/USDT
        try v4PM.initialize(pool1Key, FXUSD_USDT_SQRT_PRICE_X96) returns (int24 tick) {
            console.log("  Pool 1 (fxUSD/USDT) initialized at tick:", int256(tick));
        } catch {
            console.log("  Pool 1 (fxUSD/USDT) already initialized");
        }

        // Pool 2: USDT/wstETH
        try v4PM.initialize(pool2Key, USDT_WSTETH_SQRT_PRICE_X96) returns (int24 tick) {
            console.log("  Pool 2 (USDT/wstETH) initialized at tick:", int256(tick));
        } catch {
            console.log("  Pool 2 (USDT/wstETH) already initialized");
        }
    }

    function _addLiquidity() internal {
        console.log("\n--- Step 4: Add Liquidity ---");

        MockERC20 wstETH = MockERC20(MOCK_WSTETH);

        // 4a. 获取 fxUSD: 通过开仓铸造 (fxUSD 只能由 PoolManager 铸造)
        console.log("  4a: Open position to obtain fxUSD...");
        uint256 collForLiquidity = 100 ether;
        uint256 fxUSDForLiquidity = 166_000 ether; // ~55% debt ratio

        wstETH.mint(deployer, collForLiquidity);
        wstETH.approve(poolManager, collForLiquidity);

        uint256 lpPositionId = IPoolManager(poolManager).operate(
            wstETHPool,
            0,
            int256(collForLiquidity),
            int256(fxUSDForLiquidity)
        );
        console.log("  Liquidity position opened, ID:", lpPositionId);
        console.log("  fxUSD balance:", IERC20(fxUSD).balanceOf(deployer));

        // 4b. Mint USDT 和 wstETH 用于流动性
        console.log("  4b: Mint tokens for liquidity...");
        uint256 usdtForPool1 = 200_000 * 1e6; // 200k USDT for fxUSD/USDT pool
        uint256 wstETHForPool2 = 100 ether;    // 100 wstETH for USDT/wstETH pool
        uint256 usdtForPool2 = 300_000 * 1e6;  // 300k USDT for USDT/wstETH pool

        MockERC20(USDT).mint(deployer, usdtForPool1 + usdtForPool2);
        wstETH.mint(deployer, wstETHForPool2);

        // 4c. 部署 LiquidityAdder
        LiquidityAdder liquidityAdder = new LiquidityAdder(UNISWAP_V4_PM);
        console.log("  LiquidityAdder:", address(liquidityAdder));

        // Approve tokens
        IERC20(fxUSD).approve(address(liquidityAdder), type(uint256).max);
        IERC20(USDT).approve(address(liquidityAdder), type(uint256).max);
        wstETH.approve(address(liquidityAdder), type(uint256).max);

        // 4d. 添加流动性到 Pool 1 (fxUSD/USDT)
        console.log("  4d: Add liquidity to Pool 1 (fxUSD/USDT)...");
        {
            // Wide range for fxUSD/USDT (tickSpacing=60)
            int24 tickLower = -887220;
            int24 tickUpper = 887220;

            try liquidityAdder.addLiquidity(
                pool1Key,
                tickLower,
                tickUpper,
                1000000000000, // liquidityDelta = 1e12
                fxUSD,    // token0 = fxUSD
                USDT,     // token1 = USDT
                fxUSDForLiquidity,
                usdtForPool1
            ) returns (BalanceDelta delta) {
                console.log("  Pool 1 liquidity added");
                console.log("    delta0:", int256(delta.amount0()));
                console.log("    delta1:", int256(delta.amount1()));
            } catch Error(string memory reason) {
                console.log("  Pool 1 liquidity failed:", reason);
            } catch (bytes memory lowLevelData) {
                console.log("  Pool 1 liquidity failed (low-level):");
                console.logBytes(lowLevelData);
            }
        }

        // 4e. 添加流动性到 Pool 2 (USDT/wstETH)
        console.log("  4e: Add liquidity to Pool 2 (USDT/wstETH)...");
        {
            // Wide range for USDT/wstETH (tickSpacing=10)
            int24 tickLower = -887270;
            int24 tickUpper = 887270;

            try liquidityAdder.addLiquidity(
                pool2Key,
                tickLower,
                tickUpper,
                100000000000, // liquidityDelta = 1e11
                USDT,         // token0 = USDT
                MOCK_WSTETH,  // token1 = wstETH
                usdtForPool2,
                wstETHForPool2
            ) returns (BalanceDelta delta) {
                console.log("  Pool 2 liquidity added");
                console.log("    delta0:", int256(delta.amount0()));
                console.log("    delta1:", int256(delta.amount1()));
            } catch Error(string memory reason) {
                console.log("  Pool 2 liquidity failed:", reason);
            } catch (bytes memory lowLevelData) {
                console.log("  Pool 2 liquidity failed (low-level):");
                console.logBytes(lowLevelData);
            }
        }
    }

    function _deploySwapTarget() internal {
        console.log("\n--- Step 5: Deploy UniswapV4MultiHopSwapTarget ---");
        swapTarget = new UniswapV4MultiHopSwapTarget(
            UNISWAP_V4_PM,
            fxUSD,
            USDT,
            MOCK_WSTETH,
            pool1Key,
            pool2Key
        );
        console.log("  SwapTarget:", address(swapTarget));
    }

    function _configureRouter() internal {
        console.log("\n--- Step 6: Configure Router ---");
        router.approveTarget(address(swapTarget), address(swapTarget));
        router.setRevenuePool(deployer);
        console.log("  SwapTarget approved, RevenuePool set to deployer");
    }

    function _prepareEnvironment() internal {
        console.log("\n--- Step 7: Prepare Environment ---");
        MockERC20 wstETH = MockERC20(MOCK_WSTETH);

        // Morpho 需要有 wstETH 用于闪电贷
        uint256 morphoBalance = wstETH.balanceOf(MORPHO);
        if (morphoBalance < 100 ether) {
            wstETH.mint(MORPHO, 1000 ether);
            console.log("  Minted 1000 wstETH to Morpho");
        } else {
            console.log("  Morpho wstETH balance:", morphoBalance / 1e18, "ether");
        }

        // 用户需要初始抵押品
        wstETH.mint(deployer, 10 ether);
        wstETH.approve(address(router), type(uint256).max);
        console.log("  Minted 10 wstETH to user, approved Router");
    }

    function _executeFlashOpen() internal {
        console.log("\n--- Step 8: Execute Flash Open Position ---");

        // ========================================
        // 开仓参数
        // ========================================
        uint256 initialCollateral = 1 ether;    // 用户提供 1 wstETH
        uint256 flashLoanAmount = 2 ether;      // Morpho 闪电贷 2 wstETH
        uint256 fxUSDToMint = 7000 ether;       // 铸造 7000 fxUSD (~78% debt ratio)

        console.log("  Initial Collateral: 1 wstETH");
        console.log("  Flash Loan: 2 wstETH");
        console.log("  Total Collateral: 3 wstETH");
        console.log("  fxUSD to Mint: 7000");
        console.log("  Leverage: 3x");
        console.log("  Swap Path: fxUSD -> USDT -> wstETH");

        // ConvertInParams: wstETH 作为输入代币 (用户提供的初始抵押品)
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: MOCK_WSTETH,
            amount: initialCollateral,
            target: address(swapTarget), // 不做转换
            data: "",
            minOut: 0,
            signature: ""
        });

        // 构建 swapData: 编码 fxUSD 数量和最小 wstETH 输出
        // _swap() 调用: swapTarget.call(swapData)
        // fallback 解码: (uint256 fxUSDAmount, uint256 minWstETHOut)
        bytes memory swapData = abi.encode(fxUSDToMint, flashLoanAmount);

        // miscData: 债务比率范围 (宽松)
        uint256 maxRatio = 1e18; // 100%
        bytes32 miscData = bytes32(maxRatio << 60);

        // hookData: 传递给 onOpenOrAddPositionFlashLoanV2
        bytes memory hookData = abi.encode(
            miscData,
            fxUSDToMint,
            address(swapTarget),
            swapData
        );

        console.log("\n  Executing Morpho flash loan...");
        console.log("    -> onMorphoFlashLoan()");
        console.log("      -> onOpenOrAddPositionFlashLoanV2()");
        console.log("        -> PoolManager.operate(+3 wstETH, +7000 fxUSD)");
        console.log("        -> _swap(fxUSD -> wstETH via V4 multi-hop)");
        console.log("          -> fxUSD -> USDT (pool1)");
        console.log("          -> USDT -> wstETH (pool2)");

        try router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0,               // positionId = 0: 新仓位
            flashLoanAmount,
            hookData
        ) {
            console.log("\n  Flash open position executed successfully!");
            _verifyPosition();
        } catch Error(string memory reason) {
            console.log("\n  Error:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("\n  Error (low-level):");
            console.logBytes(lowLevelData);
        }
    }

    function _verifyPosition() internal view {
        console.log("\n--- Verification ---");

        uint256 nftBalance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("  User Position NFT Balance:", nftBalance);

        if (nftBalance > 0) {
            // 遍历查找用户最新的仓位
            for (uint256 i = 20; i >= 1; i--) {
                try AaveFundingPool(wstETHPool).ownerOf(i) returns (address owner) {
                    if (owner == deployer) {
                        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(i);
                        console.log("\n  Position Details:");
                        console.log("    Position ID:", i);
                        console.log("    Collateral:", coll / 1e18, "wstETH");
                        console.log("    Debt:", debt / 1e18, "fxUSD");

                        if (coll > 0) {
                            uint256 collValueUSD = coll * 3000;
                            uint256 debtRatio = debt * 1e18 / collValueUSD;
                            console.log("    Debt Ratio:", debtRatio * 100 / 1e18, "%");
                        }
                        break;
                    }
                } catch {
                    continue;
                }
            }
        }

        console.log("\n  User Balances:");
        console.log("    wstETH:", IERC20(MOCK_WSTETH).balanceOf(deployer) / 1e18, "ether");
        console.log("    fxUSD:", IERC20(fxUSD).balanceOf(deployer) / 1e18, "ether");
        console.log("    USDT:", IERC20(USDT).balanceOf(deployer) / 1e6, "USDT");

        console.log("\n=============================================");
        console.log("  Flash Open Complete!");
        console.log("=============================================");
    }
}
