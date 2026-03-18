// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/ILongPool.sol";
import "../contracts/interfaces/ILongPoolManager.sol";
import "../contracts/interfaces/IPoolConfiguration.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Enumerable} from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Enumerable.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

/**
 * @title UniswapV4FlashOpenRouterV3
 * @notice 使用 Uniswap V4 PoolKey 进行闪电贷开仓 - 完整版
 * @dev 实现完整的闪电贷逻辑，在回调中完成开仓和还款
 */
contract UniswapV4FlashOpenRouterV3 is IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;
    using SafeERC20 for IERC20;

    address public immutable fxProtocolPoolManager;
    address public immutable fxUSD;
    address public immutable uniswapV4PoolManager;

    error NotFromPoolManager();
    error InvalidAmount();
    error OpenFailed();

    constructor(address _fxProtocolPoolManager, address _fxUSD, address _uniswapV4PoolManager) {
        fxProtocolPoolManager = _fxProtocolPoolManager;
        fxUSD = _fxUSD;
        uniswapV4PoolManager = _uniswapV4PoolManager;
    }

    receive() external payable {}

    /**
     * @notice 执行闪电贷开仓
     * @param poolKey Uniswap V4 池的关键信息
     * @param fxProtocolPool FxProtocol 池地址
     * @param collateralToken 抵押品代币地址
     * @param initialCollateral 初始抵押品数量
     * @param flashLoanAmount 闪电贷借入数量
     * @param fxUSDToMint 要铸造的 FxUSD 数量
     * @param swapTarget 交换目标合约地址
     */
    function flashOpenPosition(
        PoolKey calldata poolKey,
        address fxProtocolPool,
        address collateralToken,
        uint256 initialCollateral,
        uint256 flashLoanAmount,
        uint256 fxUSDToMint,
        address swapTarget
    ) external {
        // 准备回调参数
        FlashOpenParams memory params = FlashOpenParams({
            sender: msg.sender,
            poolKey: poolKey,
            fxProtocolPool: fxProtocolPool,
            collateralToken: collateralToken,
            initialCollateral: initialCollateral,
            flashLoanAmount: flashLoanAmount,
            fxUSDToMint: fxUSDToMint,
            swapTarget: swapTarget
        });

        // 调用 Uniswap V4 的 unlock 进行闪电贷
        bytes memory data = abi.encode(params);
        IUniswapV4PoolManager(uniswapV4PoolManager).unlock(data);
    }

    /**
     * @notice Uniswap V4 unlock 回调
     * @dev 在回调中完成完整的开仓流程
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != uniswapV4PoolManager) {
            revert NotFromPoolManager();
        }

        FlashOpenParams memory params = abi.decode(data, (FlashOpenParams));

        console.log("UniswapV4FlashOpen: Flash loan callback");
        console.log("  Sender:", params.sender);
        console.log("  Flash Loan Amount:", params.flashLoanAmount);

        // 1. 使用 take 借入代币（闪电贷）
        Currency collateralCurrency = Currency.wrap(params.collateralToken);
        collateralCurrency.take(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            params.flashLoanAmount,
            false
        );

        console.log("  Borrowed via flash loan");

        // 2. 执行开仓操作
        _executeOpenPosition(params);

        // 3. 归还闪电贷
        // 由于我们已经完成了开仓，现在需要归还借入的代币
        // 注意：这里假设开仓操作会消耗掉借入的代币
        // 如果没有完全消耗，我们需要从 sender 那里获得额外的代币来还款

        // 检查当前余额，看是否需要额外的代币来还款
        uint256 currentBalance = IERC20(params.collateralToken).balanceOf(address(this));
        if (currentBalance < params.flashLoanAmount) {
            // 需要从 sender 获得额外的代币来还款
            uint256 needed = params.flashLoanAmount - currentBalance;
            try IERC20(params.collateralToken).transferFrom(params.sender, address(this), needed) {
                console.log("  Transferred additional collateral for repayment");
            } catch {
                console.log("  Warning: Could not transfer additional collateral");
            }
        }

        // 4. 结算（归还借入的代币）
        collateralCurrency.settle(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            params.flashLoanAmount,
            false
        );

        console.log("  Flash loan repaid");

        return "";
    }

    /**
     * @notice 执行开仓操作
     * @dev 在回调内部完成开仓
     */
    function _executeOpenPosition(FlashOpenParams memory params) internal {
        // 1. 将借入的代币转给 swapTarget
        IERC20 collateralToken = IERC20(params.collateralToken);
        uint256 totalCollateral = params.initialCollateral + params.flashLoanAmount;

        // 授权 swapTarget 使用代币
        collateralToken.approve(params.swapTarget, totalCollateral);

        console.log("  Total collateral:", totalCollateral);
        console.log("  Initial:", params.initialCollateral);
        console.log("  Flash loan:", params.flashLoanAmount);

        // 2. 调用 swapTarget 执行交换（模拟）
        // 这里我们假设 swapTarget 会接收 collateral 并输出 collateral
        // 实际上，这应该是一个 DEX 交换操作
        (bool success, bytes memory returnData) = params.swapTarget.call(
            abi.encodeWithSignature("executeSwap(uint256)", totalCollateral)
        );

        if (success) {
            console.log("  Swap executed successfully");
        } else {
            console.log("  Swap failed");
        }

        // 3. 执行开仓操作
        // 授权 PoolManager 使用代币
        collateralToken.approve(fxProtocolPoolManager, totalCollateral);

        // 4. 调用 FxProtocol 的 operate 函数开仓
        try IPoolManager(fxProtocolPoolManager).operate(
            params.fxProtocolPool,
            0, // 新仓位
            int256(totalCollateral), // 抵押品数量
            int256(params.fxUSDToMint) // 借出数量
        ) returns (uint256 positionId) {
            console.log("  Position opened successfully");
            console.log("  Position ID:", positionId);
        } catch Error(string memory reason) {
            console.log("  Open failed:", reason);
            revert OpenFailed();
        } catch {
            console.log("  Open failed: unknown error");
            revert OpenFailed();
        }

        // 5. 将剩余的 collateral 转回 sender
        uint256 remainingCollateral = collateralToken.balanceOf(address(this));
        if (remainingCollateral > 0) {
            collateralToken.transfer(params.sender, remainingCollateral);
            console.log("  Remaining collateral transferred back");
        }
    }
}

/**
 * @title MockSwapTargetV3
 * @notice 用于开仓的模拟交换目标合约 V3
 * @dev 这个合约模拟在 Uniswap 上的交换操作
 */
contract MockSwapTargetV3 {
    address public collateralToken;
    uint256 public outputAmount;

    constructor() {}

    receive() external payable {}

    function setup(address _collateralToken, uint256 _outputAmount) external {
        collateralToken = _collateralToken;
        outputAmount = _outputAmount;
    }

    function mint(address token, uint256 amount) external {
        MockERC20(token).mint(address(this), amount);
    }

    /**
     * @notice 执行交换
     * @dev 这个函数模拟交换操作，实际上只是转移代币
     */
    function executeSwap(uint256 amountIn) external returns (uint256) {
        // 模拟交换：从调用者那里接收抵押品，然后输出相同的抵押品
        IERC20 token = IERC20(collateralToken);

        // 从调用者那里接收代币
        token.transferFrom(msg.sender, address(this), amountIn);

        // 输出代币（这里简化处理，直接输出相同数量的代币）
        token.transfer(msg.sender, amountIn);

        console.log("    MockSwap: swapped", amountIn, "to", amountIn);

        return amountIn;
    }

    /**
     * @notice 另一个交换函数接口
     */
    function swap(uint256 amountIn, uint256 amountOutMin) external returns (uint256) {
        IERC20 token = IERC20(collateralToken);
        token.transferFrom(msg.sender, address(this), amountIn);
        token.transfer(msg.sender, amountIn);

        console.log("    MockSwap: swapped", amountIn);

        return amountIn;
    }
}

/**
 * @title TestUniswapV4FlashOpenV3
 * @notice 使用 Uniswap V4 PoolKey 进行闪电贷开仓测试 V3
 * @dev 运行命令: forge script script/TestUniswapV4FlashOpenV3.s.sol --rpc-url sepolia --broadcast -vvv --tc TestUniswapV4FlashOpenV3
 */
contract TestUniswapV4FlashOpenV3 is Script {
    // ============================================
    // 用户指定的代币地址 (Sepolia 测试网)
    // ============================================
    address constant WRMB = 0x795751385C9aB8F832fdA7f69A83e3804eE1d7F3;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;
    address constant CINA = 0xAD87E2353a23fefC6156aA9FC1d1C4258e00E193;
    address constant WBTC = 0x29f2D40B0605204364af54EC677bD022dA425d03;
    address constant WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("\n===========================================");
        console.log("   Test Uniswap V4 Flash Open Position V3");
        console.log("   with Token Addresses");
        console.log("===========================================");
        console.log("User:", deployer);
        console.log("\n");

        console.log("Token Addresses:");
        console.log("  WRMB:", WRMB);
        console.log("  USDT:", USDT);
        console.log("  CINA:", CINA);
        console.log("  WBTC:", WBTC);
        console.log("  WSTETH:", WSTETH);
        console.log("\n");

        // 加载部署地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        address poolManager = vm.parseJsonAddress(json, ".PoolManager");
        address fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        address wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");

        console.log("PoolManager:", poolManager);
        console.log("FxUSD:", fxUSD);
        console.log("WstETH Pool:", wstETHPool);
        console.log("\n");

        vm.startBroadcast(deployerPrivateKey);

        // 1. 部署 Uniswap V4 PoolManager
        console.log("Deploying UniswapV4PoolManager...");
        UniswapV4PoolManager uniV4PM = new UniswapV4PoolManager(deployer);
        console.log("UniswapV4PoolManager deployed:", address(uniV4PM));

        // 2. 部署 Router
        UniswapV4FlashOpenRouterV3 router = new UniswapV4FlashOpenRouterV3(
            poolManager,
            fxUSD,
            address(uniV4PM)
        );
        console.log("UniswapV4FlashOpenRouterV3 deployed:", address(router));

        // 3. 获取抵押品代币
        address collateralToken = ILongPool(wstETHPool).collateralToken();
        console.log("Collateral Token:", collateralToken);

        // 4. 为 Uniswap V4 PoolManager 注入流动性
        MockERC20 wstETH = MockERC20(collateralToken);
        wstETH.mint(address(uniV4PM), 1000 ether);
        console.log("Added liquidity to UniswapV4PoolManager");

        // 5. 为 FxUSD Pool 注入 fxUSD（用于借出）
        try MockERC20(fxUSD).mint(wstETHPool, 20000 ether) {
            console.log("Added fxUSD to wstETHPool");
        } catch {
            console.log("Note: Could not mint fxUSD to wstETHPool");
        }

        // 6. 部署 MockSwapTarget
        MockSwapTargetV3 swapTarget = new MockSwapTargetV3();
        swapTarget.setup(collateralToken, 5 ether);
        console.log("MockSwapTargetV3 deployed:", address(swapTarget));

        // 给 SwapTarget 铸造代币（用于模拟交换）
        wstETH.mint(address(swapTarget), 1000 ether);
        console.log("Minted tokens to SwapTarget");

        // 7. 准备开仓参数
        uint256 initialCollateral = 1 ether;
        uint256 flashLoanAmount = 5 ether;
        uint256 fxUSDToMint = 10000 ether;

        // 8. 为用户准备初始抵押品
        wstETH.mint(deployer, initialCollateral);
        IERC20(collateralToken).approve(address(router), type(uint256).max);
        console.log("Prepared collateral for user");

        // 9. 为用户准备一些额外的抵押品（用于还款）
        wstETH.mint(deployer, 2 ether);
        IERC20(collateralToken).approve(poolManager, initialCollateral);
        console.log("Prepared additional collateral for repayment");

        // 10. 授权 Router 转移代币
        IERC20(collateralToken).approve(address(router), type(uint256).max);
        console.log("Approved collateral to Router");

        // 11. 准备 PoolKey (Uniswap V4)
        PoolKey memory poolKey = PoolKey({
            currency0: Currency.wrap(collateralToken),
            currency1: Currency.wrap(fxUSD),
            fee: 3000, // 0.3%
            tickSpacing: 60,
            hooks: IHooks(address(0))
        });

        console.log("\n===========================================");
        console.log("      Opening Position with Flash Loan");
        console.log("===========================================");
        console.log("Initial Collateral:", initialCollateral / 1e18);
        console.log("Flash Loan Amount:", flashLoanAmount / 1e18);
        console.log("Minting FxUSD:", fxUSDToMint / 1e18);
        console.log("\n");

        // 12. 执行闪电贷开仓
        try router.flashOpenPosition(
            poolKey,
            wstETHPool,
            collateralToken,
            initialCollateral,
            flashLoanAmount,
            fxUSDToMint,
            address(swapTarget)
        ) {
            console.log("Flash open position executed successfully!");
        } catch Error(string memory reason) {
            console.log("Error:", reason);
        } catch {
            console.log("Error: Unknown error");
        }

        vm.stopBroadcast();

        console.log("\n===========================================");
        console.log("        Test Completed!");
        console.log("===========================================");
    }
}

/**
 * @title FlashOpenParams
 * @notice 闪电贷开仓参数
 */
struct FlashOpenParams {
    address sender;           // 调用者
    PoolKey poolKey;         // Uniswap V4 池的关键信息
    address fxProtocolPool;  // FxProtocol 池地址
    address collateralToken; // 抵押品代币地址
    uint256 initialCollateral; // 初始抵押品数量
    uint256 flashLoanAmount; // 闪电贷借入数量
    uint256 fxUSDToMint;     // 要铸造的 FxUSD 数量
    address swapTarget;       // 交换目标合约地址
}
