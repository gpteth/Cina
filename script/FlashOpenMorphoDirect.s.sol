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

import {MorphoFlashRouter} from "./FlashOpenWithMorpho.s.sol";
import {LiquidityAdder} from "./UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title UniswapV4SingleHopSwapTarget
 * @notice Swap target: 单跳 V4 swap fxUSD -> wstETH
 * @dev 被 PositionOperateFlashLoanFacetV2._swap() 调用:
 *   1. _swap() approve 本合约使用 fxUSD
 *   2. _swap() 调用 swapTarget.call(swapData)
 *   3. 本合约 transferFrom 拉取 fxUSD
 *   4. 调用 V4.unlock() 执行单跳 swap
 *   5. 将 wstETH 转回 caller
 */
contract UniswapV4SingleHopSwapTarget is IUnlockCallback {
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;

    UniswapV4PoolManager public immutable v4PoolManager;
    address public immutable fxUSD;
    address public immutable wstETH;

    PoolKey public poolKey; // fxUSD/wstETH

    struct SwapCallbackData {
        address caller;
        uint256 fxUSDAmount;
    }

    constructor(
        address _v4PoolManager,
        address _fxUSD,
        address _wstETH,
        PoolKey memory _poolKey
    ) {
        v4PoolManager = UniswapV4PoolManager(_v4PoolManager);
        fxUSD = _fxUSD;
        wstETH = _wstETH;
        poolKey = _poolKey;
    }

    /**
     * @notice 回退函数，被 _swap() 通过 swapTarget.call(swapData) 调用
     * @dev swapData = abi.encode(fxUSDAmount, minWstETHOut)
     */
    fallback() external payable {
        (uint256 fxUSDAmount, ) = abi.decode(msg.data, (uint256, uint256));

        // 从 caller (MorphoFlashRouter) 拉取 fxUSD
        IERC20(fxUSD).safeTransferFrom(msg.sender, address(this), fxUSDAmount);
        console.log("  [SwapTarget] Pulled fxUSD:", fxUSDAmount);

        // 调用 V4 unlock 执行单跳 swap
        SwapCallbackData memory cbData = SwapCallbackData({
            caller: msg.sender,
            fxUSDAmount: fxUSDAmount
        });

        v4PoolManager.unlock(abi.encode(cbData));
    }

    receive() external payable {}

    /**
     * @notice Uniswap V4 unlock 回调 - 单跳 swap: fxUSD -> wstETH
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(v4PoolManager), "Not V4 PM");

        SwapCallbackData memory cbData = abi.decode(data, (SwapCallbackData));

        // === 单跳 Swap: fxUSD -> wstETH ===
        bool zeroForOne = (fxUSD < wstETH);
        console.log("  [SwapTarget] Swap: fxUSD -> wstETH, zeroForOne:", zeroForOne);

        IERC20(fxUSD).forceApprove(address(v4PoolManager), cbData.fxUSDAmount);

        SwapParams memory swapParams = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: -int256(cbData.fxUSDAmount), // exactIn
            sqrtPriceLimitX96: zeroForOne
                ? TickMath.MIN_SQRT_PRICE + 1
                : TickMath.MAX_SQRT_PRICE - 1
        });

        BalanceDelta delta = v4PoolManager.swap(poolKey, swapParams, "");

        // 根据方向确定输入和输出
        uint256 fxUSDPaid;
        uint256 wstETHReceived;
        if (zeroForOne) {
            fxUSDPaid = uint256(uint128(int128(-delta.amount0())));
            wstETHReceived = uint256(uint128(delta.amount1()));
        } else {
            fxUSDPaid = uint256(uint128(int128(-delta.amount1())));
            wstETHReceived = uint256(uint128(delta.amount0()));
        }

        console.log("  [SwapTarget] fxUSD paid:", fxUSDPaid);
        console.log("  [SwapTarget] wstETH received:", wstETHReceived);

        // Settle fxUSD (pay to V4 PM)
        Currency.wrap(fxUSD).settle(
            IUniswapV4PoolManager(v4PoolManager),
            address(this),
            fxUSDPaid,
            false
        );

        // Take wstETH (receive from V4 PM)
        Currency.wrap(wstETH).take(
            IUniswapV4PoolManager(v4PoolManager),
            address(this),
            wstETHReceived,
            false
        );

        // Transfer wstETH back to caller (MorphoFlashRouter)
        IERC20(wstETH).safeTransfer(cbData.caller, wstETHReceived);
        console.log("  [SwapTarget] Transferred wstETH to router:", wstETHReceived);

        return "";
    }
}

/**
 * @title PoolSwapper
 * @notice 辅助合约，用于在 Uniswap V4 中执行 swap (用于池子价格再平衡)
 */
contract PoolSwapper is IUnlockCallback {
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;

    UniswapV4PoolManager public immutable poolManager;

    struct SwapData {
        address sender;
        PoolKey poolKey;
        bool zeroForOne;
        int256 amountSpecified;
        uint160 sqrtPriceLimitX96;
        address tokenIn;
        address tokenOut;
    }

    constructor(address _pm) {
        poolManager = UniswapV4PoolManager(_pm);
    }

    function swap(
        PoolKey calldata key,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        address tokenIn,
        address tokenOut,
        uint256 maxIn
    ) external returns (BalanceDelta) {
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), maxIn);

        SwapData memory data = SwapData({
            sender: msg.sender,
            poolKey: key,
            zeroForOne: zeroForOne,
            amountSpecified: amountSpecified,
            sqrtPriceLimitX96: sqrtPriceLimitX96,
            tokenIn: tokenIn,
            tokenOut: tokenOut
        });

        return abi.decode(poolManager.unlock(abi.encode(data)), (BalanceDelta));
    }

    function unlockCallback(bytes calldata rawData) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "Not PM");

        SwapData memory data = abi.decode(rawData, (SwapData));

        IERC20(data.tokenIn).forceApprove(address(poolManager), type(uint256).max);

        SwapParams memory params = SwapParams({
            zeroForOne: data.zeroForOne,
            amountSpecified: data.amountSpecified,
            sqrtPriceLimitX96: data.sqrtPriceLimitX96
        });

        BalanceDelta delta = poolManager.swap(data.poolKey, params, "");

        int128 amount0 = delta.amount0();
        int128 amount1 = delta.amount1();

        // Settle (pay negative deltas)
        if (amount0 < 0) {
            Currency(data.poolKey.currency0).settle(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                uint256(uint128(-amount0)),
                false
            );
        }
        if (amount1 < 0) {
            Currency(data.poolKey.currency1).settle(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                uint256(uint128(-amount1)),
                false
            );
        }

        // Take (receive positive deltas) - send directly to sender
        if (amount0 > 0) {
            Currency(data.poolKey.currency0).take(
                IUniswapV4PoolManager(address(poolManager)),
                data.sender,
                uint256(uint128(amount0)),
                false
            );
        }
        if (amount1 > 0) {
            Currency(data.poolKey.currency1).take(
                IUniswapV4PoolManager(address(poolManager)),
                data.sender,
                uint256(uint128(amount1)),
                false
            );
        }

        // Return remaining input tokens to sender
        uint256 remaining = IERC20(data.tokenIn).balanceOf(address(this));
        if (remaining > 0) {
            IERC20(data.tokenIn).safeTransfer(data.sender, remaining);
        }

        return abi.encode(delta);
    }

    receive() external payable {}
}

/**
 * @title FlashOpenMorphoDirect
 * @notice 使用 Morpho Blue 闪电贷 + Uniswap V4 单跳 Swap 执行杠杆开仓
 * @dev 流程:
 *   1. 部署 MorphoFlashRouter
 *   2. 初始化 V4 池: fxUSD/wstETH (直接池, 无中间代币)
 *   3. 添加流动性
 *   4. 再平衡池子价格 (修复再次运行时价格偏移)
 *   5. 部署 UniswapV4SingleHopSwapTarget
 *   6. 执行 Morpho 闪电贷开仓:
 *      - 用户提供 1 wstETH 初始抵押品
 *      - Morpho 闪电贷借入 2 wstETH
 *      - 总共 3 wstETH 存入 FxProtocol, 铸造 7500 fxUSD
 *      - fxUSD 通过单跳 swap 直接兑换 wstETH
 *      - 用 swap 得到的 wstETH 偿还 Morpho 闪电贷
 *
 * 运行命令:
 *   forge script script/FlashOpenMorphoDirect.s.sol \
 *     --rpc-url sepolia --broadcast -vvv \
 *     --tc FlashOpenMorphoDirect
 */
contract FlashOpenMorphoDirect is Script {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IUniswapV4PoolManager;

    // ==========================================
    // 常量
    // ==========================================
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant UNISWAP_V4_PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    // fxUSD/wstETH 池参数
    // fxUSD (0x2f7A) < wstETH (0x4709), fxUSD 是 currency0
    // 3000 fxUSD = 1 wstETH, 两者都是 18 decimals
    // price = wstETH/fxUSD = 1/3000 = 0.000333
    // sqrtPriceX96 = sqrt(1/3000) * 2^96
    // 由 USDT/wstETH sqrtPriceX96 (1446501726624926402955187851362304) / 1e6 推导
    uint160 constant FXUSD_WSTETH_SQRT_PRICE_X96 = 1446501726624926402955187851;
    uint24 constant FXUSD_WSTETH_FEE = 500;       // 0.05% 低手续费
    int24 constant FXUSD_WSTETH_TICK_SPACING = 10;

    // FxProtocol 地址 (从部署文件加载)
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address deployer;

    // 部署的合约
    MorphoFlashRouter router;
    UniswapV4SingleHopSwapTarget swapTarget;
    PoolKey poolKey; // fxUSD/wstETH

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=============================================");
        console.log("  Morpho Flash Loan + V4 Direct Swap (1-hop)");
        console.log("=============================================");
        console.log("User:", deployer);

        _loadAddresses();

        console.log("\nAddresses:");
        console.log("  Morpho Blue:", MORPHO);
        console.log("  Uniswap V4 PM:", UNISWAP_V4_PM);
        console.log("  FxProtocol PM:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  MockWstETH:", MOCK_WSTETH);

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: 部署 MorphoFlashRouter
        _deployRouter();

        // Step 2: 构建 PoolKey
        _buildPoolKey();

        // Step 3: 初始化 V4 池
        _initializePool();

        // Step 4: 添加流动性
        _addLiquidity();

        // Step 4b: 再平衡池子价格 (修复再次运行导致的价格偏移)
        _rebalancePool();

        // Step 5: 部署 SwapTarget
        _deploySwapTarget();

        // Step 6: 配置 Router
        _configureRouter();

        // Step 7: 准备环境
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
            address(0),
            fxUSD
        );
        console.log("  Router:", address(router));
    }

    function _buildPoolKey() internal {
        console.log("\n--- Step 2: Build PoolKey ---");

        // fxUSD (0x2f7A) < wstETH (0x4709)
        poolKey = PoolKey({
            currency0: Currency.wrap(fxUSD),
            currency1: Currency.wrap(MOCK_WSTETH),
            fee: FXUSD_WSTETH_FEE,
            tickSpacing: FXUSD_WSTETH_TICK_SPACING,
            hooks: IHooks(address(0))
        });
        console.log("  Pool (fxUSD/wstETH): fee=500, tickSpacing=10");
        console.log("  Price: 3000 fxUSD = 1 wstETH");
    }

    function _initializePool() internal {
        console.log("\n--- Step 3: Initialize V4 Pool ---");

        IUniswapV4PoolManager v4PM = IUniswapV4PoolManager(UNISWAP_V4_PM);

        PoolId poolId = poolKey.toId();
        (uint160 sqrtPriceX96,,,) = v4PM.getSlot0(poolId);
        if (sqrtPriceX96 == 0) {
            int24 tick = UniswapV4PoolManager(UNISWAP_V4_PM).initialize(poolKey, FXUSD_WSTETH_SQRT_PRICE_X96);
            console.log("  Pool (fxUSD/wstETH) initialized at tick:", int256(tick));
        } else {
            console.log("  Pool (fxUSD/wstETH) already initialized, sqrtPriceX96:", sqrtPriceX96);
        }
    }

    function _addLiquidity() internal {
        console.log("\n--- Step 4: Add Liquidity ---");

        // 4a. 获取 fxUSD: 通过开仓铸造
        _obtainFxUSD();

        // 4b. 准备 wstETH
        _prepareTokensForLiquidity();

        // 4c. 添加流动性到池
        _addLiquidityToPool();
    }

    function _obtainFxUSD() internal {
        console.log("  4a: Open position to obtain fxUSD...");
        MockERC20(MOCK_WSTETH).mint(deployer, 50 ether);
        MockERC20(MOCK_WSTETH).approve(poolManager, 50 ether);

        uint256 lpPositionId = IPoolManager(poolManager).operate(
            wstETHPool, 0, int256(50 ether), int256(100_000 ether)
        );
        console.log("  Liquidity position opened, ID:", lpPositionId);
        console.log("  fxUSD balance:", IERC20(fxUSD).balanceOf(deployer));
    }

    function _prepareTokensForLiquidity() internal {
        console.log("  4b: Prepare wstETH for liquidity...");
        MockERC20(MOCK_WSTETH).mint(deployer, 30 ether);
        console.log("  Minted 30 wstETH for pool liquidity");
    }

    function _addLiquidityToPool() internal {
        LiquidityAdder liquidityAdder = new LiquidityAdder(UNISWAP_V4_PM);
        console.log("  LiquidityAdder:", address(liquidityAdder));

        IERC20(fxUSD).approve(address(liquidityAdder), type(uint256).max);
        IERC20(MOCK_WSTETH).approve(address(liquidityAdder), type(uint256).max);

        // fxUSD/wstETH 池 (tickSpacing=10, 全范围)
        // liquidityDelta = 1.5e21, 需要约 82k fxUSD + 27 wstETH
        console.log("  4c: Add liquidity to Pool (fxUSD/wstETH)...");
        try liquidityAdder.addLiquidity(
            poolKey,
            int24(-887270), int24(887270),
            1500000000000000000000, // liquidityDelta = 1.5e21
            fxUSD, MOCK_WSTETH,
            100_000 ether, 30 ether
        ) returns (BalanceDelta delta) {
            console.log("  Pool liquidity added");
            console.log("    delta0 (fxUSD):", int256(delta.amount0()));
            console.log("    delta1 (wstETH):", int256(delta.amount1()));
        } catch Error(string memory reason) {
            console.log("  Pool liquidity failed:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("  Pool liquidity failed (low-level):");
            console.logBytes(lowLevelData);
        }
    }

    /**
     * @notice 再平衡 V4 池子价格
     * @dev 前一次运行的 fxUSD -> wstETH swap 会使池子价格偏移 (fxUSD 变便宜)。
     *      通过反向 swap (wstETH -> fxUSD) 将价格恢复到目标值,
     *      确保后续 flash open 的 swap 能获得足够的 wstETH。
     *      使用 sqrtPriceLimitX96 精确控制恢复到目标价格。
     */
    function _rebalancePool() internal {
        console.log("\n--- Step 4b: Rebalance Pool ---");

        IUniswapV4PoolManager v4PM = IUniswapV4PoolManager(UNISWAP_V4_PM);
        PoolId poolId = poolKey.toId();
        (uint160 currentSqrtPriceX96,,,) = v4PM.getSlot0(poolId);

        console.log("  Current sqrtPriceX96:", currentSqrtPriceX96);
        console.log("  Target  sqrtPriceX96:", FXUSD_WSTETH_SQRT_PRICE_X96);

        // 如果价格在目标的 95% 以上，不需要再平衡
        if (currentSqrtPriceX96 >= FXUSD_WSTETH_SQRT_PRICE_X96 * 95 / 100) {
            console.log("  Pool price within tolerance, no rebalance needed");
            return;
        }

        console.log("  Price drifted, rebalancing...");

        PoolSwapper swapper = new PoolSwapper(UNISWAP_V4_PM);

        // 铸造足够的 wstETH 用于反向 swap
        uint256 maxRebalanceAmount = 100 ether;
        MockERC20(MOCK_WSTETH).mint(deployer, maxRebalanceAmount);
        IERC20(MOCK_WSTETH).approve(address(swapper), maxRebalanceAmount);

        // 反向 swap: wstETH (token1) -> fxUSD (token0)
        // zeroForOne = false (token1 -> token0), 价格上升
        // sqrtPriceLimitX96 = 目标价格, swap 到达目标价格自动停止
        // amountSpecified = -maxRebalanceAmount (exactIn, 最多用这么多)
        swapper.swap(
            poolKey,
            false,  // oneForZero: wstETH -> fxUSD
            -int256(maxRebalanceAmount),
            FXUSD_WSTETH_SQRT_PRICE_X96,  // 恢复到目标价格
            MOCK_WSTETH,
            fxUSD,
            maxRebalanceAmount
        );

        (currentSqrtPriceX96,,,) = v4PM.getSlot0(poolId);
        console.log("  Rebalanced sqrtPriceX96:", currentSqrtPriceX96);
    }

    function _deploySwapTarget() internal {
        console.log("\n--- Step 5: Deploy UniswapV4SingleHopSwapTarget ---");
        swapTarget = new UniswapV4SingleHopSwapTarget(
            UNISWAP_V4_PM,
            fxUSD,
            MOCK_WSTETH,
            poolKey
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
        uint256 fxUSDToMint = 7500 ether;       // 铸造 7500 fxUSD (~83% debt ratio)

        console.log("  Initial Collateral: 1 wstETH");
        console.log("  Flash Loan: 2 wstETH");
        console.log("  Total Collateral: 3 wstETH");
        console.log("  fxUSD to Mint: 7500");
        console.log("  Leverage: 3x");
        console.log("  Swap Path: fxUSD -> wstETH (direct, 1-hop)");

        // ConvertInParams: wstETH 作为输入代币
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: MOCK_WSTETH,
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });

        // swapData: 编码 fxUSD 数量和最小 wstETH 输出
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
        console.log("        -> PoolManager.operate(+3 wstETH, +7500 fxUSD)");
        console.log("        -> _swap(fxUSD -> wstETH via V4 direct)");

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
            for (uint256 i = 50; i >= 1; i--) {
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

        console.log("\n=============================================");
        console.log("  Flash Open Complete! (Direct 1-hop swap)");
        console.log("=============================================");
    }
}
