// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../contracts/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

// 复用 LiquidityAdder
import {LiquidityAdder} from "./UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title SimpleSwapRouter
 * @notice 通过 Uniswap V4 执行简单 swap 的路由器
 */
contract SimpleSwapRouter is IUnlockCallback {
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;

    UniswapV4PoolManager public immutable poolManager;

    struct SwapCallbackData {
        address sender;
        address tokenIn;
        address tokenOut;
        uint256 amountIn;
        PoolKey poolKey;
    }

    constructor(address _poolManager) {
        poolManager = UniswapV4PoolManager(_poolManager);
    }

    function swap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        PoolKey calldata poolKey
    ) external returns (uint256 amountOut) {
        bytes memory data = abi.encode(SwapCallbackData({
            sender: msg.sender,
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            amountIn: amountIn,
            poolKey: poolKey
        }));

        bytes memory result = poolManager.unlock(data);
        amountOut = abi.decode(result, (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "Not PM");

        SwapCallbackData memory params = abi.decode(data, (SwapCallbackData));

        // 从 sender 转入 tokenIn
        IERC20(params.tokenIn).safeTransferFrom(params.sender, address(this), params.amountIn);

        // 确定 swap 方向
        bool zeroForOne = (params.tokenIn < params.tokenOut);

        // 执行 swap
        SwapParams memory swapParams = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: -int256(params.amountIn), // exactIn
            sqrtPriceLimitX96: zeroForOne
                ? TickMath.MIN_SQRT_PRICE + 1
                : TickMath.MAX_SQRT_PRICE - 1
        });

        BalanceDelta delta = poolManager.swap(params.poolKey, swapParams, "");

        int128 amount0 = delta.amount0();
        int128 amount1 = delta.amount1();

        console.log("  Swap delta amount0:", int256(amount0));
        console.log("  Swap delta amount1:", int256(amount1));

        // 结算输入和获取输出
        uint256 outputAmount;
        Currency currencyIn = Currency.wrap(params.tokenIn);
        Currency currencyOut = Currency.wrap(params.tokenOut);

        if (zeroForOne) {
            uint256 inputAmount = uint256(uint128(int128(-amount0)));
            outputAmount = uint256(uint128(amount1));

            // settle tokenIn (currency0)
            currencyIn.settle(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                inputAmount,
                false
            );
            // take tokenOut (currency1)
            currencyOut.take(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                outputAmount,
                false
            );
        } else {
            uint256 inputAmount = uint256(uint128(int128(-amount1)));
            outputAmount = uint256(uint128(amount0));

            // take tokenOut (currency0)
            currencyOut.take(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                outputAmount,
                false
            );
            // settle tokenIn (currency1)
            currencyIn.settle(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                inputAmount,
                false
            );
        }

        // 将输出转给 sender
        IERC20(params.tokenOut).safeTransfer(params.sender, outputAmount);

        // 退回多余的 tokenIn
        uint256 remainingIn = IERC20(params.tokenIn).balanceOf(address(this));
        if (remainingIn > 0) {
            IERC20(params.tokenIn).safeTransfer(params.sender, remainingIn);
        }

        return abi.encode(outputAmount);
    }

    receive() external payable {}
}

/**
 * @title SwapUSDTForWstETH
 * @notice 在 Uniswap V4 上将 USDT 换成 MockWstETH
 * @dev 运行命令:
 *   forge script script/SwapUSDTForWstETH.s.sol --rpc-url sepolia --broadcast -vvv --tc SwapUSDTForWstETH
 */
contract SwapUSDTForWstETH is Script {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IUniswapV4PoolManager;

    address constant UNISWAP_V4_PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    // 3000 USDT = 1 wstETH, accounting for decimals (6 vs 18)
    // price (token1/token0 raw) = 1e18 / (3000 * 1e6) = 333333333.33
    // sqrtPriceX96 = sqrt(333333333.33) * 2^96 ≈ 1.4465e33
    uint160 constant SQRT_PRICE_X96 = 1446501726624926402955187851362304;

    // 使用 fee=500, tickSpacing=10 创建新池（避免与已损坏的旧池冲突）
    uint24 constant POOL_FEE = 500;
    int24 constant TICK_SPACING = 10;

    address deployer;
    PoolKey swapPoolKey;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n===========================================");
        console.log("  Swap USDT -> MockWstETH via Uniswap V4");
        console.log("===========================================");
        console.log("User:", deployer);
        console.log("USDT:", USDT);
        console.log("MockWstETH:", MOCK_WSTETH);
        console.log("V4 PoolManager:", UNISWAP_V4_PM);

        uint256 usdtBalance = IERC20(USDT).balanceOf(deployer);
        uint256 wstETHBalance = IERC20(MOCK_WSTETH).balanceOf(deployer);
        console.log("\nBefore Balances:");
        console.log("  USDT:", usdtBalance);
        console.log("  MockWstETH:", wstETHBalance);

        vm.startBroadcast(deployerPrivateKey);

        // 1. 构建 PoolKey
        _buildPoolKey();

        // 2-3. 初始化池子 & 添加流动性（如果需要）
        _initializeAndAddLiquidity();

        // 4. 执行 swap
        _executeSwap();

        vm.stopBroadcast();
    }

    function _buildPoolKey() internal {
        console.log("\n--- Step 1: Build PoolKey ---");

        // USDT (0x45Dd) < MockWstETH (0x4709)
        Currency currency0 = Currency.wrap(USDT);
        Currency currency1 = Currency.wrap(MOCK_WSTETH);

        swapPoolKey = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: POOL_FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(0))
        });

        console.log("  currency0 (USDT):", USDT);
        console.log("  currency1 (wstETH):", MOCK_WSTETH);
    }

    function _isPoolInitialized() internal view returns (bool) {
        PoolId poolId = swapPoolKey.toId();
        (uint160 sqrtPriceX96,,,) = IUniswapV4PoolManager(UNISWAP_V4_PM).getSlot0(poolId);
        return sqrtPriceX96 != 0;
    }

    function _initializeAndAddLiquidity() internal {
        // 检查池子是否已初始化
        if (_isPoolInitialized()) {
            console.log("\n--- Step 2: Pool already initialized ---");
        } else {
            console.log("\n--- Step 2: Initialize Pool ---");
            UniswapV4PoolManager uniV4PM = UniswapV4PoolManager(UNISWAP_V4_PM);
            int24 tick = uniV4PM.initialize(swapPoolKey, SQRT_PRICE_X96);
            console.log("  Pool initialized at tick:", int256(tick));
        }

        // 始终添加流动性（确保池子有足够深度）
        console.log("\n--- Step 3: Add Liquidity ---");

        uint256 usdtForLiquidity = 100_000 * 1e6;  // 100,000 USDT
        uint256 wstETHForLiquidity = 34 ether;       // ~33.33 wstETH + buffer

        MockERC20(MOCK_WSTETH).mint(deployer, wstETHForLiquidity);
        console.log("  Minted wstETH for liquidity:", wstETHForLiquidity);

        LiquidityAdder liquidityAdder = new LiquidityAdder(UNISWAP_V4_PM);
        console.log("  LiquidityAdder deployed:", address(liquidityAdder));

        IERC20(USDT).approve(address(liquidityAdder), type(uint256).max);
        IERC20(MOCK_WSTETH).approve(address(liquidityAdder), type(uint256).max);

        int24 tickLower = -887270; // must be multiple of tickSpacing (10)
        int24 tickUpper = 887270;
        int256 liquidityDelta = 100000000000; // 1e11

        BalanceDelta delta = liquidityAdder.addLiquidity(
            swapPoolKey,
            tickLower,
            tickUpper,
            liquidityDelta,
            USDT,
            MOCK_WSTETH,
            usdtForLiquidity,
            wstETHForLiquidity
        );
        console.log("  Liquidity added successfully");
        console.log("    delta0 (USDT):", int256(delta.amount0()));
        console.log("    delta1 (wstETH):", int256(delta.amount1()));
    }

    function _executeSwap() internal {
        console.log("\n--- Step 4: Execute Swap ---");

        // 部署 SwapRouter
        SimpleSwapRouter swapRouter = new SimpleSwapRouter(UNISWAP_V4_PM);
        console.log("  SwapRouter deployed:", address(swapRouter));

        // Swap 1000 USDT -> wstETH
        uint256 swapAmount = 1000 * 1e6; // 1000 USDT

        console.log("  Swap amount:", swapAmount, "USDT");

        IERC20(USDT).approve(address(swapRouter), swapAmount);

        uint256 wstETHBefore = IERC20(MOCK_WSTETH).balanceOf(deployer);

        try swapRouter.swap(
            USDT,
            MOCK_WSTETH,
            swapAmount,
            swapPoolKey
        ) returns (uint256 amountOut) {
            uint256 wstETHAfter = IERC20(MOCK_WSTETH).balanceOf(deployer);

            console.log("\n===========================================");
            console.log("          Swap Complete!");
            console.log("===========================================");
            console.log("  USDT spent:", swapAmount);
            console.log("  wstETH received:", amountOut);
            console.log("  wstETH balance change:", wstETHAfter - wstETHBefore);

            console.log("\nFinal Balances:");
            console.log("  USDT:", IERC20(USDT).balanceOf(deployer));
            console.log("  MockWstETH:", IERC20(MOCK_WSTETH).balanceOf(deployer));
        } catch Error(string memory reason) {
            console.log("  Swap Error:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("  Swap Error (low-level):");
            console.logBytes(lowLevelData);
        }
    }
}
