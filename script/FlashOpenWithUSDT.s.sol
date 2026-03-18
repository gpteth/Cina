// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../contracts/mocks/MockERC20.sol";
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
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

import {LiquidityAdder} from "./UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title FlashOpenWithUSDTRouter
 * @notice 使用 USDT 通过 Uniswap V4 闪电贷进行开仓
 * @dev 流程：
 *      1. unlock() → 在 V4 上下文中执行
 *      2. take() 借入 wstETH（闪电贷）
 *      3. 用全部 wstETH 在 FxProtocol 开仓，铸造 fxUSD
 *      4. 从用户转入 USDT
 *      5. swap USDT → wstETH（通过 USDT/wstETH 池）
 *      6. settle() wstETH 归还闪电贷
 *      7. 将仓位 NFT + 剩余代币转给用户
 */
contract FlashOpenWithUSDTRouter is IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;
    using SafeERC20 for IERC20;

    address public immutable fxProtocolPoolManager;
    address public immutable fxUSD;
    UniswapV4PoolManager public immutable uniswapV4PoolManager;

    uint256 public lastPositionId;

    struct FlashOpenParams {
        address sender;
        address fxProtocolPool;     // WstETHPool
        address wstETH;             // 抵押品
        address usdt;               // 用户提供的代币
        uint256 usdtAmount;         // 用户提供的 USDT 数量
        uint256 flashLoanAmount;    // 闪电贷借入的 wstETH 数量
        uint256 fxUSDToMint;        // 要铸造的 fxUSD 数量
        PoolKey usdtWstETHPoolKey;  // USDT/wstETH 池
    }

    constructor(
        address _fxProtocolPoolManager,
        address _fxUSD,
        address _uniswapV4PoolManager
    ) {
        fxProtocolPoolManager = _fxProtocolPoolManager;
        fxUSD = _fxUSD;
        uniswapV4PoolManager = UniswapV4PoolManager(_uniswapV4PoolManager);
    }

    function flashOpenPosition(
        address fxProtocolPool,
        address wstETH,
        address usdt,
        uint256 usdtAmount,
        uint256 flashLoanAmount,
        uint256 fxUSDToMint,
        PoolKey calldata usdtWstETHPoolKey
    ) external returns (uint256 positionId) {
        FlashOpenParams memory params = FlashOpenParams({
            sender: msg.sender,
            fxProtocolPool: fxProtocolPool,
            wstETH: wstETH,
            usdt: usdt,
            usdtAmount: usdtAmount,
            flashLoanAmount: flashLoanAmount,
            fxUSDToMint: fxUSDToMint,
            usdtWstETHPoolKey: usdtWstETHPoolKey
        });

        uniswapV4PoolManager.unlock(abi.encode(params));
        return lastPositionId;
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(uniswapV4PoolManager), "Not PM");

        FlashOpenParams memory params = abi.decode(data, (FlashOpenParams));

        console.log("=== Flash Open with USDT Callback ===");
        console.log("  Flash Loan Amount (wstETH):", params.flashLoanAmount);
        console.log("  USDT Amount:", params.usdtAmount);

        Currency wstETHCurrency = Currency.wrap(params.wstETH);
        Currency usdtCurrency = Currency.wrap(params.usdt);

        // Step 1: 闪电贷借入 wstETH
        wstETHCurrency.take(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            params.flashLoanAmount,
            false
        );
        console.log("  Step 1: Flash loan wstETH borrowed");

        // Step 2: 用 wstETH 在 FxProtocol 开仓
        IERC20(params.wstETH).forceApprove(fxProtocolPoolManager, params.flashLoanAmount);

        lastPositionId = IPoolManager(fxProtocolPoolManager).operate(
            params.fxProtocolPool,
            0, // 新仓位
            int256(params.flashLoanAmount),
            int256(params.fxUSDToMint)
        );
        console.log("  Step 2: Position opened, ID:", lastPositionId);

        // 转 NFT 给用户
        AaveFundingPool(params.fxProtocolPool).transferFrom(
            address(this),
            params.sender,
            lastPositionId
        );
        console.log("  Step 2b: Position NFT transferred to sender");

        // Step 3: 从用户转入 USDT
        IERC20(params.usdt).safeTransferFrom(params.sender, address(this), params.usdtAmount);
        console.log("  Step 3: USDT transferred from sender");

        // Step 4: Swap USDT → wstETH（通过 USDT/wstETH 池偿还闪电贷）
        uint256 swapOutput = _swapUSDTForWstETH(params, usdtCurrency, wstETHCurrency);
        console.log("  Step 4: Swapped USDT -> wstETH, output:", swapOutput);

        // Step 5: 检查余额并归还闪电贷
        uint256 wstETHBalance = IERC20(params.wstETH).balanceOf(address(this));
        console.log("  wstETH balance:", wstETHBalance);
        console.log("  Required to repay:", params.flashLoanAmount);

        require(wstETHBalance >= params.flashLoanAmount, "Insufficient wstETH to repay");

        wstETHCurrency.settle(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            params.flashLoanAmount,
            false
        );
        console.log("  Step 5: Flash loan repaid");

        // Step 6: 退回剩余代币给用户
        uint256 remainingWstETH = IERC20(params.wstETH).balanceOf(address(this));
        if (remainingWstETH > 0) {
            IERC20(params.wstETH).safeTransfer(params.sender, remainingWstETH);
            console.log("  Remaining wstETH returned:", remainingWstETH);
        }

        uint256 remainingFxUSD = IERC20(fxUSD).balanceOf(address(this));
        if (remainingFxUSD > 0) {
            IERC20(fxUSD).safeTransfer(params.sender, remainingFxUSD);
            console.log("  fxUSD returned to sender:", remainingFxUSD);
        }

        uint256 remainingUSDT = IERC20(params.usdt).balanceOf(address(this));
        if (remainingUSDT > 0) {
            IERC20(params.usdt).safeTransfer(params.sender, remainingUSDT);
            console.log("  Remaining USDT returned:", remainingUSDT);
        }

        return "";
    }

    function _swapUSDTForWstETH(
        FlashOpenParams memory params,
        Currency usdtCurrency,
        Currency wstETHCurrency
    ) internal returns (uint256 outputAmount) {
        uint256 usdtBalance = IERC20(params.usdt).balanceOf(address(this));
        if (usdtBalance == 0) return 0;

        // Approve V4 PM to use USDT
        IERC20(params.usdt).forceApprove(address(uniswapV4PoolManager), usdtBalance);

        // USDT (0x45Dd) < wstETH (0x4709), so zeroForOne = true
        bool zeroForOne = (params.usdt < params.wstETH);

        SwapParams memory swapParams = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: -int256(usdtBalance), // exactIn
            sqrtPriceLimitX96: zeroForOne
                ? TickMath.MIN_SQRT_PRICE + 1
                : TickMath.MAX_SQRT_PRICE - 1
        });

        BalanceDelta delta = uniswapV4PoolManager.swap(
            params.usdtWstETHPoolKey,
            swapParams,
            ""
        );

        int128 amount0 = delta.amount0();
        int128 amount1 = delta.amount1();

        // 结算 swap
        if (zeroForOne) {
            // 输入 USDT (currency0), 输出 wstETH (currency1)
            uint256 inputAmount = uint256(uint128(int128(-amount0)));
            outputAmount = uint256(uint128(amount1));

            usdtCurrency.settle(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                inputAmount,
                false
            );
            wstETHCurrency.take(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                outputAmount,
                false
            );
        } else {
            uint256 inputAmount = uint256(uint128(int128(-amount1)));
            outputAmount = uint256(uint128(amount0));

            wstETHCurrency.take(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                outputAmount,
                false
            );
            usdtCurrency.settle(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                inputAmount,
                false
            );
        }
    }

    receive() external payable {}
}

/**
 * @title FlashOpenWithUSDT
 * @notice 用户提供 USDT，通过 Uniswap V4 闪电贷开仓
 * @dev 运行命令:
 *   forge script script/FlashOpenWithUSDT.s.sol --rpc-url sepolia --broadcast -vvv --tc FlashOpenWithUSDT
 */
contract FlashOpenWithUSDT is Script {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IUniswapV4PoolManager;

    address constant UNISWAP_V4_PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    // USDT/wstETH 池参数 (与 SwapUSDTForWstETH 一致)
    uint24 constant POOL_FEE = 500;
    int24 constant TICK_SPACING = 10;

    // 3000 USDT = 1 wstETH
    uint160 constant SQRT_PRICE_X96 = 1446501726624926402955187851362304;

    // FxProtocol 地址
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address deployer;

    PoolKey usdtWstETHPoolKey;
    FlashOpenWithUSDTRouter router;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=============================================");
        console.log("  Flash Open Position with USDT via Uni V4");
        console.log("=============================================");
        console.log("User:", deployer);

        _loadAddresses();

        console.log("\nAddresses:");
        console.log("  FxProtocol PM:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  USDT:", USDT);
        console.log("  MockWstETH:", MOCK_WSTETH);
        console.log("  Uniswap V4 PM:", UNISWAP_V4_PM);

        console.log("\nBefore Balances:");
        console.log("  USDT:", IERC20(USDT).balanceOf(deployer));
        console.log("  wstETH:", IERC20(MOCK_WSTETH).balanceOf(deployer));
        console.log("  fxUSD:", IERC20(fxUSD).balanceOf(deployer));

        vm.startBroadcast(deployerPrivateKey);

        // 1. 构建 PoolKey
        _buildPoolKey();

        // 2. 确保 USDT/wstETH 池有流动性
        _ensureLiquidity();

        // 3. 部署 Router
        _deployRouter();

        // 4. 执行闪电贷开仓
        _executeFlashOpen();

        vm.stopBroadcast();
    }

    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
    }

    function _buildPoolKey() internal {
        console.log("\n--- Step 1: Build PoolKey ---");

        // USDT (0x45Dd) < MockWstETH (0x4709)
        usdtWstETHPoolKey = PoolKey({
            currency0: Currency.wrap(USDT),
            currency1: Currency.wrap(MOCK_WSTETH),
            fee: POOL_FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(0))
        });

        console.log("  USDT/wstETH pool (fee=500, tickSpacing=10)");
    }

    function _ensureLiquidity() internal {
        // 检查池子是否已初始化
        PoolId poolId = usdtWstETHPoolKey.toId();
        (uint160 sqrtPriceX96,,,) = IUniswapV4PoolManager(UNISWAP_V4_PM).getSlot0(poolId);

        if (sqrtPriceX96 == 0) {
            console.log("\n--- Step 2a: Initialize USDT/wstETH Pool ---");
            UniswapV4PoolManager(UNISWAP_V4_PM).initialize(usdtWstETHPoolKey, SQRT_PRICE_X96);
            console.log("  Pool initialized");
        } else {
            console.log("\n--- Step 2: Pool already initialized ---");
        }

        // 补充流动性
        console.log("  Adding liquidity...");

        uint256 usdtForLiquidity = 100_000 * 1e6;
        uint256 wstETHForLiquidity = 34 ether;

        MockERC20(MOCK_WSTETH).mint(deployer, wstETHForLiquidity);

        LiquidityAdder liquidityAdder = new LiquidityAdder(UNISWAP_V4_PM);

        IERC20(USDT).approve(address(liquidityAdder), type(uint256).max);
        IERC20(MOCK_WSTETH).approve(address(liquidityAdder), type(uint256).max);

        BalanceDelta delta = liquidityAdder.addLiquidity(
            usdtWstETHPoolKey,
            -887270,  // tickLower (multiple of 10)
            887270,   // tickUpper
            100000000000, // liquidityDelta = 1e11
            USDT,
            MOCK_WSTETH,
            usdtForLiquidity,
            wstETHForLiquidity
        );
        console.log("  Liquidity added");
        console.log("    delta0:", int256(delta.amount0()));
        console.log("    delta1:", int256(delta.amount1()));
    }

    function _deployRouter() internal {
        console.log("\n--- Step 3: Deploy Router ---");
        router = new FlashOpenWithUSDTRouter(poolManager, fxUSD, UNISWAP_V4_PM);
        console.log("  Router:", address(router));
    }

    function _executeFlashOpen() internal {
        console.log("\n--- Step 4: Execute Flash Open ---");

        // 参数：
        // - 闪电贷借 1 wstETH 作为抵押品开仓
        // - 铸造 1666 fxUSD (debt ratio ~55%)
        // - 用户提供 ~3500 USDT 来偿还 1 wstETH 的闪电贷（含余量）
        uint256 flashLoanAmount = 1 ether;
        uint256 fxUSDToMint = 1666 ether;
        uint256 usdtAmount = 3500 * 1e6; // 3500 USDT

        console.log("  Flash Loan: ", flashLoanAmount, "wstETH");
        console.log("  fxUSD to Mint:", fxUSDToMint);
        console.log("  USDT provided:", usdtAmount);

        // Approve router 使用 USDT
        IERC20(USDT).approve(address(router), usdtAmount);

        try router.flashOpenPosition(
            wstETHPool,
            MOCK_WSTETH,
            USDT,
            usdtAmount,
            flashLoanAmount,
            fxUSDToMint,
            usdtWstETHPoolKey
        ) returns (uint256 positionId) {
            console.log("\n=============================================");
            console.log("          Position Opened!");
            console.log("=============================================");
            console.log("  Position ID:", positionId);

            (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
            console.log("  Collateral:", coll);
            console.log("  Debt:", debt);

            console.log("\nFinal Balances:");
            console.log("  USDT:", IERC20(USDT).balanceOf(deployer));
            console.log("  wstETH:", IERC20(MOCK_WSTETH).balanceOf(deployer));
            console.log("  fxUSD:", IERC20(fxUSD).balanceOf(deployer));
        } catch Error(string memory reason) {
            console.log("  Error:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("  Error (low-level):");
            console.logBytes(lowLevelData);
        }
    }
}
