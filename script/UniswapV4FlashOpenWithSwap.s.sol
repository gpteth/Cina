// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/ILongPool.sol";
import "../contracts/interfaces/IPoolManager.sol";
import "../contracts/interfaces/IPoolConfiguration.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../contracts/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

/**
 * @title UniswapV4FlashOpenWithSwapRouter
 * @notice 使用 Uniswap V4 闪电贷和真正的 Swap 进行开仓的路由器合约
 * @dev 流程：
 *      1. 借入 wstETH 闪电贷
 *      2. 使用 wstETH 开仓，铸造 fxUSD
 *      3. 在 Uniswap V4 上将 fxUSD swap 成 wstETH（真正的 swap）
 *      4. 使用 swap 得到的 wstETH 归还闪电贷
 */
contract UniswapV4FlashOpenWithSwapRouter is IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;
    using SafeERC20 for IERC20;

    // 不可变变量
    address public immutable fxProtocolPoolManager;
    address public immutable fxUSD;
    UniswapV4PoolManager public immutable uniswapV4PoolManager;

    // 存储仓位 ID 用于返回
    uint256 public lastPositionId;

    // 错误定义
    error NotFromPoolManager();
    error InvalidAmount();
    error InsufficientBalance();
    error SwapFailed();
    error OpenPositionFailed();
    error PoolNotInitialized();

    // 事件定义
    event FlashOpenWithSwapExecuted(
        address indexed sender,
        address indexed pool,
        uint256 positionId,
        uint256 collateralAmount,
        uint256 fxUSDMinted,
        uint256 swapOutputAmount
    );

    receive() external payable {}

    /**
     * @notice 构造函数
     * @param _fxProtocolPoolManager FxProtocol 池管理器地址
     * @param _fxUSD fxUSD 代币地址
     * @param _uniswapV4PoolManager Uniswap V4 池管理器地址
     */
    constructor(
        address _fxProtocolPoolManager,
        address _fxUSD,
        address _uniswapV4PoolManager
    ) {
        fxProtocolPoolManager = _fxProtocolPoolManager;
        fxUSD = _fxUSD;
        uniswapV4PoolManager = UniswapV4PoolManager(_uniswapV4PoolManager);
    }

    /**
     * @notice 闪电贷参数结构体
     */
    struct FlashOpenWithSwapParams {
        address sender;              // 调用者地址
        address fxProtocolPool;      // FxProtocol 池地址
        address collateralToken;     // 抵押品代币地址 (wstETH)
        uint256 initialCollateral;   // 初始抵押品数量
        uint256 flashLoanAmount;     // 闪电贷借入数量
        uint256 fxUSDToMint;         // 要铸造的 fxUSD 数量
        PoolKey swapPoolKey;         // Uniswap V4 swap 池的 PoolKey (fxUSD/wstETH)
        uint256 minSwapOutput;       // swap 最小输出数量
    }

    /**
     * @notice 执行闪电贷开仓，使用 Uniswap V4 swap 进行还款
     * @param fxProtocolPool FxProtocol 池地址
     * @param collateralToken 抵押品代币地址
     * @param initialCollateral 初始抵押品数量
     * @param flashLoanAmount 闪电贷借入数量
     * @param fxUSDToMint 要铸造的 fxUSD 数量
     * @param swapPoolKey Uniswap V4 swap 池的 PoolKey
     * @param minSwapOutput swap 最小输出数量
     * @return positionId 创建的仓位 ID
     */
    function flashOpenPosition(
        address fxProtocolPool,
        address collateralToken,
        uint256 initialCollateral,
        uint256 flashLoanAmount,
        uint256 fxUSDToMint,
        PoolKey calldata swapPoolKey,
        uint256 minSwapOutput
    ) external returns (uint256 positionId) {
        // 准备回调参数
        FlashOpenWithSwapParams memory params = FlashOpenWithSwapParams({
            sender: msg.sender,
            fxProtocolPool: fxProtocolPool,
            collateralToken: collateralToken,
            initialCollateral: initialCollateral,
            flashLoanAmount: flashLoanAmount,
            fxUSDToMint: fxUSDToMint,
            swapPoolKey: swapPoolKey,
            minSwapOutput: minSwapOutput
        });

        // 调用 Uniswap V4 的 unlock 进行闪电贷
        bytes memory data = abi.encode(params);
        uniswapV4PoolManager.unlock(data);

        // 返回仓位 ID
        return lastPositionId;
    }

    /**
     * @notice Uniswap V4 unlock 回调
     * @dev 在回调中完成完整的开仓流程
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        // 安全检查：只能由 Uniswap V4 PoolManager 调用
        if (msg.sender != address(uniswapV4PoolManager)) {
            revert NotFromPoolManager();
        }

        FlashOpenWithSwapParams memory params = abi.decode(data, (FlashOpenWithSwapParams));

        console.log("=== Uniswap V4 Flash Open with Swap Callback ===");
        console.log("  Sender:", params.sender);
        console.log("  Flash Loan Amount:", params.flashLoanAmount);
        console.log("  Initial Collateral:", params.initialCollateral);

        Currency collateralCurrency = Currency.wrap(params.collateralToken);
        Currency fxUSDCurrency = Currency.wrap(fxUSD);

        // 1. 使用 take 借入代币（闪电贷）
        collateralCurrency.take(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            params.flashLoanAmount,
            false
        );

        console.log("  Step 1: Flash loan borrowed");

        // 2. 从 sender 转入初始抵押品
        IERC20(params.collateralToken).safeTransferFrom(
            params.sender,
            address(this),
            params.initialCollateral
        );

        console.log("  Step 2: Initial collateral transferred");

        // 3. 计算总抵押品数量
        uint256 totalCollateral = params.initialCollateral + params.flashLoanAmount;

        console.log("  Total collateral:", totalCollateral);

        // 4. 执行开仓操作
        lastPositionId = _executeOpenPosition(params, totalCollateral);

        console.log("  Step 3: Position opened, ID:", lastPositionId);

        // 5. 在 Uniswap V4 上执行真正的 swap：fxUSD -> collateral
        uint256 swapOutputAmount = _executeUniswapV4Swap(params, fxUSDCurrency, collateralCurrency);

        console.log("  Step 4: Swap executed, output:", swapOutputAmount);

        // 6. 检查余额，确保有足够的代币还款
        uint256 currentBalance = IERC20(params.collateralToken).balanceOf(address(this));
        console.log("  Current collateral balance:", currentBalance);
        console.log("  Required to repay:", params.flashLoanAmount);

        if (currentBalance < params.flashLoanAmount) {
            // 需要从 sender 获得额外的代币来还款
            uint256 needed = params.flashLoanAmount - currentBalance;
            console.log("  Need additional collateral:", needed);

            IERC20(params.collateralToken).safeTransferFrom(
                params.sender,
                address(this),
                needed
            );
            currentBalance = IERC20(params.collateralToken).balanceOf(address(this));
        }

        if (currentBalance < params.flashLoanAmount) {
            revert InsufficientBalance();
        }

        // 7. 结算（归还借入的代币）
        collateralCurrency.settle(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            params.flashLoanAmount,
            false
        );

        console.log("  Step 5: Flash loan repaid");

        // 8. 将剩余的代币转回给 sender
        uint256 remainingBalance = IERC20(params.collateralToken).balanceOf(address(this));
        if (remainingBalance > 0) {
            IERC20(params.collateralToken).safeTransfer(params.sender, remainingBalance);
            console.log("  Remaining tokens transferred:", remainingBalance);
        }

        // 9. 将剩余的 fxUSD 转回给 sender（如果有）
        uint256 remainingFxUSD = IERC20(fxUSD).balanceOf(address(this));
        if (remainingFxUSD > 0) {
            IERC20(fxUSD).safeTransfer(params.sender, remainingFxUSD);
            console.log("  Remaining fxUSD transferred:", remainingFxUSD);
        }

        emit FlashOpenWithSwapExecuted(
            params.sender,
            params.fxProtocolPool,
            lastPositionId,
            totalCollateral,
            params.fxUSDToMint,
            swapOutputAmount
        );

        return "";
    }

    /**
     * @notice 执行开仓操作
     */
    function _executeOpenPosition(
        FlashOpenWithSwapParams memory params,
        uint256 totalCollateral
    ) internal returns (uint256 positionId) {
        // 授权 PoolManager 使用代币
        IERC20(params.collateralToken).forceApprove(fxProtocolPoolManager, totalCollateral);

        console.log("  Calling PoolManager.operate...");

        // 调用 FxProtocol 开仓
        positionId = IPoolManager(fxProtocolPoolManager).operate(
            params.fxProtocolPool,
            0,  // 新仓位
            int256(totalCollateral),  // 抵押品数量
            int256(params.fxUSDToMint)  // 借出数量
        );

        console.log("  Position created:", positionId);

        // 将 NFT 转给 sender
        AaveFundingPool(params.fxProtocolPool).transferFrom(
            address(this),
            params.sender,
            positionId
        );

        console.log("  Position NFT transferred to sender");
    }

    /**
     * @notice 在 Uniswap V4 上执行真正的 swap
     * @dev 将 fxUSD swap 成 collateral (wstETH)
     */
    function _executeUniswapV4Swap(
        FlashOpenWithSwapParams memory params,
        Currency fxUSDCurrency,
        Currency collateralCurrency
    ) internal returns (uint256 outputAmount) {
        // 获取 fxUSD 余额
        uint256 fxUSDAmount = IERC20(fxUSD).balanceOf(address(this));
        console.log("  fxUSD balance for swap:", fxUSDAmount);

        if (fxUSDAmount == 0) {
            console.log("  No fxUSD to swap");
            return 0;
        }

        // 记录 swap 前的 collateral 余额
        uint256 balanceBefore = IERC20(params.collateralToken).balanceOf(address(this));

        // 授权 Uniswap V4 PoolManager 使用 fxUSD
        IERC20(fxUSD).forceApprove(address(uniswapV4PoolManager), fxUSDAmount);

        console.log("  Executing Uniswap V4 swap...");

        // 确定 swap 方向
        // currency0 < currency1 (by address)
        // 如果 fxUSD 地址 < collateral 地址，zeroForOne = true (用 fxUSD 换 collateral)
        // 如果 fxUSD 地址 > collateral 地址，zeroForOne = false (用 collateral 换 fxUSD)
        // 但我们想用 fxUSD 换 collateral，所以：
        // 如果 fxUSD 是 currency0，zeroForOne = true
        // 如果 fxUSD 是 currency1，zeroForOne = false
        bool zeroForOne = (address(fxUSD) < params.collateralToken);

        console.log("  Swap direction - zeroForOne:", zeroForOne);
        console.log("  fxUSD address:", fxUSD);
        console.log("  Collateral address:", params.collateralToken);

        // 准备 swap 参数
        // amountSpecified 为负数表示 exactIn（指定输入数量）
        SwapParams memory swapParams = SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: -int256(fxUSDAmount), // exactIn
            sqrtPriceLimitX96: zeroForOne
                ? TickMath.MIN_SQRT_PRICE + 1  // 当 zeroForOne 时，价格不能低于最小值
                : TickMath.MAX_SQRT_PRICE - 1   // 当 !zeroForOne 时，价格不能高于最大值
        });

        // 执行 swap
        BalanceDelta delta = uniswapV4PoolManager.swap(
            params.swapPoolKey,
            swapParams,
            "" // hookData
        );

        console.log("  Swap executed");

        // 处理 swap 结果
        // BalanceDelta 包含 amount0 和 amount1
        // 如果 zeroForOne: amount0 是负的（输入的 currency0），amount1 是正的（输出的 currency1）
        // 如果 !zeroForOne: amount0 是正的（输出的 currency0），amount1 是负的（输入的 currency1）

        int128 amount0 = delta.amount0();
        int128 amount1 = delta.amount1();

        console.log("  Swap delta amount0:", int256(amount0));
        console.log("  Swap delta amount1:", int256(amount1));

        // 计算输出数量
        if (zeroForOne) {
            // 我们用 currency0 (fxUSD) 换 currency1 (collateral)
            // amount1 应该是正的（输出）
            outputAmount = uint256(int256(amount1));
        } else {
            // 我们用 currency1 (fxUSD) 换 currency0 (collateral)
            // amount0 应该是正的（输出）
            outputAmount = uint256(int256(amount0));
        }

        console.log("  Swap output amount:", outputAmount);

        // 结算输入的代币和获取输出的代币
        // 注意：负值表示需要支付（settle），正值表示可以获取（take）
        if (zeroForOne) {
            // zeroForOne: 用 currency0 换 currency1
            // amount0 < 0: 需要支付 currency0 (fxUSD)
            // amount1 > 0: 可以获取 currency1 (collateral)
            uint256 inputAmount = uint256(uint128(int128(-amount0)));

            // 结算 fxUSD (currency0) - 支付输入
            fxUSDCurrency.settle(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                inputAmount,
                false
            );
            // 获取 collateral (currency1) - 接收输出
            collateralCurrency.take(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                outputAmount,
                false
            );
        } else {
            // !zeroForOne: 用 currency1 换 currency0
            // amount0 > 0: 可以获取 currency0 (collateral)
            // amount1 < 0: 需要支付 currency1 (fxUSD)
            uint256 inputAmount = uint256(uint128(int128(-amount1)));

            // 获取 collateral (currency0) - 接收输出
            collateralCurrency.take(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                outputAmount,
                false
            );
            // 结算 fxUSD (currency1) - 支付输入
            fxUSDCurrency.settle(
                IUniswapV4PoolManager(uniswapV4PoolManager),
                address(this),
                inputAmount,
                false
            );
        }

        // 验证输出数量
        uint256 balanceAfter = IERC20(params.collateralToken).balanceOf(address(this));
        uint256 actualOutput = balanceAfter - balanceBefore;

        console.log("  Actual collateral received:", actualOutput);

        if (actualOutput < params.minSwapOutput) {
            console.log("  Warning: swap output less than minimum");
            // 不 revert，只是警告
        }

        outputAmount = actualOutput;
    }
}

/**
 * @title LiquidityAdder
 * @notice 辅助合约，用于在 Uniswap V4 中添加流动性
 */
contract LiquidityAdder is IUnlockCallback {
    using CurrencySettler for Currency;

    UniswapV4PoolManager public immutable poolManager;

    constructor(address _poolManager) {
        poolManager = UniswapV4PoolManager(_poolManager);
    }

    /**
     * @notice 添加流动性
     */
    function addLiquidity(
        PoolKey calldata key,
        int24 tickLower,
        int24 tickUpper,
        int256 liquidityDelta,
        address token0,
        address token1,
        uint256 amount0,
        uint256 amount1
    ) external returns (BalanceDelta delta) {
        // 保存参数
        bytes memory data = abi.encode(
            msg.sender,
            key,
            tickLower,
            tickUpper,
            liquidityDelta,
            token0,
            token1,
            amount0,
            amount1
        );

        delta = abi.decode(poolManager.unlock(data), (BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (
            address sender,
            PoolKey memory key,
            int24 tickLower,
            int24 tickUpper,
            int256 liquidityDelta,
            address token0,
            address token1,
            uint256 amount0,
            uint256 amount1
        ) = abi.decode(data, (address, PoolKey, int24, int24, int256, address, address, uint256, uint256));

        // 从 sender 转入代币
        if (amount0 > 0) {
            IERC20(token0).transferFrom(sender, address(this), amount0);
        }
        if (amount1 > 0) {
            IERC20(token1).transferFrom(sender, address(this), amount1);
        }

        // 添加流动性
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: tickLower,
            tickUpper: tickUpper,
            liquidityDelta: liquidityDelta,
            salt: bytes32(0)
        });

        (BalanceDelta delta, ) = poolManager.modifyLiquidity(key, params, "");

        // 结算代币
        int128 delta0 = delta.amount0();
        int128 delta1 = delta.amount1();

        if (delta0 < 0) {
            Currency.wrap(token0).settle(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                uint256(uint128(int128(-delta0))),
                false
            );
        }
        if (delta1 < 0) {
            Currency.wrap(token1).settle(
                IUniswapV4PoolManager(address(poolManager)),
                address(this),
                uint256(uint128(int128(-delta1))),
                false
            );
        }

        // 返回多余的代币
        if (delta0 > 0) {
            Currency.wrap(token0).take(
                IUniswapV4PoolManager(address(poolManager)),
                sender,
                uint256(uint128(delta0)),
                false
            );
        }
        if (delta1 > 0) {
            Currency.wrap(token1).take(
                IUniswapV4PoolManager(address(poolManager)),
                sender,
                uint256(uint128(delta1)),
                false
            );
        }

        return abi.encode(delta);
    }

    receive() external payable {}
}

/**
 * @title TestUniswapV4FlashOpenWithSwap
 * @notice 测试使用 Uniswap V4 真正的 swap 进行闪电贷开仓
 * @dev 运行命令: forge script script/UniswapV4FlashOpenWithSwap.s.sol --rpc-url sepolia --broadcast -vvv --tc TestUniswapV4FlashOpenWithSwap
 */
contract TestUniswapV4FlashOpenWithSwap is Script {
    // 部署地址存储
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n===========================================");
        console.log("  Uniswap V4 Flash Open with Real Swap Test");
        console.log("===========================================");
        console.log("User:", deployer);

        // 加载部署地址
        _loadAddresses();

        console.log("\nContract Addresses:");
        console.log("  PoolManager:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  MockWstETH:", mockWstETH);

        vm.startBroadcast(deployerPrivateKey);

        _executeTest();

        vm.stopBroadcast();
    }

    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
    }

    // 存储部署的合约
    UniswapV4PoolManager internal uniV4PM;
    UniswapV4FlashOpenWithSwapRouter internal router;
    PoolKey internal swapPoolKey;

    function _executeTest() internal {
        _deployContracts();
        _setupPool();
        _executeOpenPosition();
    }

    function _deployContracts() internal {
        // 1. 部署 Uniswap V4 PoolManager
        console.log("\n--- Step 1: Deploy Uniswap V4 PoolManager ---");
        uniV4PM = new UniswapV4PoolManager(deployer);
        console.log("  UniswapV4PoolManager deployed:", address(uniV4PM));

        // 2. 部署 Router
        console.log("\n--- Step 2: Deploy Router ---");
        router = new UniswapV4FlashOpenWithSwapRouter(
            poolManager,
            fxUSD,
            address(uniV4PM)
        );
        console.log("  Router deployed:", address(router));
    }

    function _setupPool() internal {
        // 3. 准备 fxUSD/wstETH swap 池
        console.log("\n--- Step 3: Prepare Uniswap V4 Swap Pool ---");

        MockERC20 wstETH = MockERC20(mockWstETH);
        MockERC20 fxUSDToken = MockERC20(fxUSD);

        // 确定 currency0 和 currency1（按地址排序）
        Currency currency0;
        Currency currency1;
        if (fxUSD < mockWstETH) {
            currency0 = Currency.wrap(fxUSD);
            currency1 = Currency.wrap(mockWstETH);
        } else {
            currency0 = Currency.wrap(mockWstETH);
            currency1 = Currency.wrap(fxUSD);
        }

        // 创建 PoolKey
        swapPoolKey = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: 3000, // 0.3%
            tickSpacing: 60,
            hooks: IHooks(address(0))
        });

        // 初始化池
        uint160 initialSqrtPriceX96 = 79228162514264337593543950336; // ~ 1:1 价格

        try uniV4PM.initialize(swapPoolKey, initialSqrtPriceX96) returns (int24 tick) {
            console.log("  Pool initialized at tick:", int256(tick));
        } catch {
            console.log("  Pool already initialized or initialization failed");
        }

        // 4. 为 swap 池添加流动性
        console.log("\n--- Step 4: Add Liquidity to Swap Pool ---");

        LiquidityAdder liquidityAdder = new LiquidityAdder(address(uniV4PM));
        console.log("  LiquidityAdder deployed:", address(liquidityAdder));

        // 为添加流动性准备代币
        uint256 liquidityAmount0 = fxUSD < mockWstETH ? 10000000 ether : 10000 ether;
        uint256 liquidityAmount1 = fxUSD < mockWstETH ? 10000 ether : 10000000 ether;

        fxUSDToken.mint(deployer, liquidityAmount0);
        wstETH.mint(deployer, liquidityAmount1);

        fxUSDToken.approve(address(liquidityAdder), type(uint256).max);
        wstETH.approve(address(liquidityAdder), type(uint256).max);

        int24 tickLower = -887220;
        int24 tickUpper = 887220;
        int256 liquidityDelta = 1000000000000000;

        try liquidityAdder.addLiquidity(
            swapPoolKey,
            tickLower,
            tickUpper,
            liquidityDelta,
            Currency.unwrap(currency0),
            Currency.unwrap(currency1),
            liquidityAmount0,
            liquidityAmount1
        ) returns (BalanceDelta delta) {
            console.log("  Liquidity added successfully");
            console.log("    delta0:", int256(delta.amount0()));
            console.log("    delta1:", int256(delta.amount1()));
        } catch Error(string memory reason) {
            console.log("  Failed to add liquidity:", reason);
        } catch {
            console.log("  Failed to add liquidity: unknown error");
        }
    }

    function _executeOpenPosition() internal {
        MockERC20 wstETH = MockERC20(mockWstETH);
        MockERC20 fxUSDToken = MockERC20(fxUSD);

        // 5. 准备开仓参数
        uint256 initialCollateral = 1 ether;
        uint256 flashLoanAmount = 5 ether;
        uint256 fxUSDToMint = 10000 ether;

        console.log("\n--- Step 5: Prepare Parameters ---");
        console.log("  Initial Collateral:", initialCollateral);
        console.log("  Flash Loan Amount:", flashLoanAmount);
        console.log("  FxUSD to Mint:", fxUSDToMint);

        // 6. 为用户准备初始抵押品
        console.log("\n--- Step 6: Prepare User Collateral ---");
        wstETH.mint(deployer, initialCollateral + 10 ether);
        wstETH.approve(address(router), type(uint256).max);
        wstETH.approve(poolManager, type(uint256).max);
        console.log("  Minted and approved collateral");

        // 7. 为 wstETHPool 准备 fxUSD
        try fxUSDToken.mint(wstETHPool, 20000 ether) {
            console.log("  Added fxUSD to wstETHPool");
        } catch {
            console.log("  Note: Could not mint fxUSD to wstETHPool");
        }

        // 8. 执行闪电贷开仓
        console.log("\n--- Step 7: Execute Flash Open with Swap ---");

        try router.flashOpenPosition(
            wstETHPool,
            mockWstETH,
            initialCollateral,
            flashLoanAmount,
            fxUSDToMint,
            swapPoolKey,
            0 // minSwapOutput
        ) returns (uint256 positionId) {
            console.log("  Position opened successfully!");
            console.log("  Position ID:", positionId);

            console.log("\n===========================================");
            console.log("          Transaction Complete!");
            console.log("===========================================");

            uint256 balance = AaveFundingPool(wstETHPool).balanceOf(deployer);
            console.log("User Position NFT Balance:", balance);

            if (balance > 0) {
                (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
                console.log("Position Collateral:", coll);
                console.log("Position Debt:", debt);
            }

            console.log("User wstETH Balance:", wstETH.balanceOf(deployer));
            console.log("User fxUSD Balance:", fxUSDToken.balanceOf(deployer));
        } catch Error(string memory reason) {
            console.log("  Error:", reason);
        } catch {
            console.log("  Error: Unknown error");
        }
    }
}
