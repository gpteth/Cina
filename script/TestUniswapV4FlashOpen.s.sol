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
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Enumerable} from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Enumerable.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/**
 * @title UniswapV4FlashOpenRouter
 * @notice 使用 Uniswap V4 PoolKey 进行闪电贷开仓
 */
contract UniswapV4FlashOpenRouter is IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;
    using SafeERC20 for IERC20;

    address public immutable fxProtocolPoolManager;
    address public immutable fxUSD;
    address public immutable uniswapV4PoolManager;

    error NotFromPoolManager();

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
     * @param positionId 仓位 ID (0 表示新仓位)
     * @param collateralToken 抵押品代币地址
     * @param initialCollateral 初始抵押品数量
     * @param flashLoanAmount 闪电贷借入数量
     * @param fxUSDToMint 要铸造的 FxUSD 数量
     * @param swapTarget 交换目标合约地址
     */
    function flashOpenPosition(
        PoolKey calldata poolKey,
        address fxProtocolPool,
        uint256 positionId,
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
            positionId: positionId,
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
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != uniswapV4PoolManager) {
            revert NotFromPoolManager();
        }

        FlashOpenParams memory params = abi.decode(data, (FlashOpenParams));

        console.log("UniswapV4FlashOpen: Flash loan callback");
        console.log("  Borrower:", params.sender);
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

        // 2. 将借入的代币转给调用者进行开仓
        IERC20(params.collateralToken).transfer(params.sender, params.flashLoanAmount);

        // 3. 调用者执行开仓后需要将还款转回
        // 这里我们假设调用者会还款

        return "";
    }

    /**
     * @notice 还款函数（由调用者在开仓后调用）
     * @param currency 代币地址
     * @param amount 还款数量
     */
    function repayFlashLoan(address currency, uint256 amount) external {
        Currency tokenCurrency = Currency.wrap(currency);
        tokenCurrency.settle(
            IUniswapV4PoolManager(uniswapV4PoolManager),
            address(this),
            amount,
            false
        );
    }
}

/**
 * @title MockSwapTargetForOpen
 * @notice 用于开仓的模拟交换目标合约
 */
contract MockSwapTargetForOpen {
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
     * @notice 模拟交换：接收 FxUSD，输出抵押品代币
     */
    fallback() external payable {
        uint256 amountToOutput = outputAmount;
        IERC20(collateralToken).transfer(msg.sender, amountToOutput);

        assembly {
            mstore(0, amountToOutput)
            return(0, 0x20)
        }
    }
}

/**
 * @title TestUniswapV4FlashOpen
 * @notice 使用 Uniswap V4 PoolKey 进行闪电贷开仓测试
 * @dev 运行命令: forge script script/TestUniswapV4FlashOpen.s.sol --rpc-url sepolia --broadcast -vvv --tc TestUniswapV4FlashOpen
 */
contract TestUniswapV4FlashOpen is Script {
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
        console.log("   Test Uniswap V4 Flash Open Position");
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
        UniswapV4FlashOpenRouter router = new UniswapV4FlashOpenRouter(
            poolManager,
            fxUSD,
            address(uniV4PM)
        );
        console.log("UniswapV4FlashOpenRouter deployed:", address(router));

        // 3. 获取抵押品代币
        address collateralToken = ILongPool(wstETHPool).collateralToken();
        console.log("Collateral Token:", collateralToken);

        // 4. 为 Uniswap V4 PoolManager 注入流动性
        MockERC20 wstETH = MockERC20(collateralToken);
        wstETH.mint(address(uniV4PM), 1000 ether);
        console.log("Added liquidity to UniswapV4PoolManager");

        // 5. 部署 MockSwapTarget
        MockSwapTargetForOpen swapTarget = new MockSwapTargetForOpen();
        swapTarget.setup(collateralToken, 5 ether);
        console.log("MockSwapTargetForOpen deployed:", address(swapTarget));

        // 给 SwapTarget 铸造代币
        wstETH.mint(address(swapTarget), 1000 ether);
        console.log("Minted tokens to SwapTarget");

        // 6. 准备开仓参数
        uint256 initialCollateral = 1 ether;
        uint256 flashLoanAmount = 5 ether;
        uint256 fxUSDToMint = 10000 ether;

        // 7. 为用户准备初始抵押品
        wstETH.mint(deployer, initialCollateral);
        IERC20(collateralToken).approve(poolManager, initialCollateral);
        console.log("Prepared collateral for user");

        // 8. 授权 Router 转移代币
        IERC20(collateralToken).approve(address(router), type(uint256).max);
        console.log("Approved collateral to Router");

        // 9. 准备 PoolKey (Uniswap V4)
        // 注意：这是一个简化的 PoolKey，实际使用时需要根据具体池子配置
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

        // 10. 执行闪电贷开仓
        try router.flashOpenPosition(
            poolKey,
            wstETHPool,
            0, // 新仓位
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
    uint256 positionId;      // 仓位 ID
    address collateralToken; // 抵押品代币地址
    uint256 initialCollateral; // 初始抵押品数量
    uint256 flashLoanAmount; // 闪电贷借入数量
    uint256 fxUSDToMint;     // 要铸造的 FxUSD 数量
    address swapTarget;       // 交换目标合约地址
}
