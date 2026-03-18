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
 * @title UniswapV4FlashOpenRouterComplete
 * @notice 使用 Uniswap V4 PoolKey 进行闪电贷开仓 - 完整版
 * @dev 实现完整的闪电贷逻辑，在回调中完成开仓和还款
 */
contract UniswapV4FlashOpenRouterComplete is IUnlockCallback {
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
     * @param flashLoanAmount 闪电贷借入数量
     * @param fxUSDToMint 要铸造的 FxUSD 数量
     */
    function flashOpenPosition(
        PoolKey calldata poolKey,
        address fxProtocolPool,
        address collateralToken,
        uint256 flashLoanAmount,
        uint256 fxUSDToMint
    ) external {
        // 准备回调参数
        FlashOpenParams memory params = FlashOpenParams({
            sender: msg.sender,
            poolKey: poolKey,
            fxProtocolPool: fxProtocolPool,
            collateralToken: collateralToken,
            flashLoanAmount: flashLoanAmount,
            fxUSDToMint: fxUSDToMint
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

        // 2. 从 sender 转移初始抵押品（如果有）
        // 注意：我们只在闪电贷的代币上操作，不涉及额外的代币转移

        // 3. 执行开仓操作
        _executeOpenPosition(params);

        // 4. 归还闪电贷
        // 由于我们已经完成了开仓，现在需要归还借入的代币
        // 检查当前余额
        uint256 currentBalance = IERC20(params.collateralToken).balanceOf(address(this));
        console.log("  Current collateral balance:", currentBalance);
        console.log("  Required to repay:", params.flashLoanAmount);

        if (currentBalance < params.flashLoanAmount) {
            // 需要从 sender 获得额外的代币来还款
            uint256 needed = params.flashLoanAmount - currentBalance;
            console.log("  Need additional collateral:", needed);

            try IERC20(params.collateralToken).transferFrom(params.sender, address(this), needed) {
                console.log("  Transferred additional collateral for repayment");
            } catch {
                console.log("  Warning: Could not transfer additional collateral");
                // 如果无法转移，尝试使用其他方式
                // 这里我们假设 sender 已经预先授权了足够的代币
                revert("Insufficient collateral for repayment");
            }
        }

        // 5. 结算（归还借入的代币）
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
        IERC20 collateralToken = IERC20(params.collateralToken);

        console.log("  Executing open position");
        console.log("  Collateral:", params.flashLoanAmount);
        console.log("  Mint FxUSD:", params.fxUSDToMint);

        // 1. 授权 PoolManager 使用代币
        collateralToken.approve(fxProtocolPoolManager, params.flashLoanAmount);

        // 2. 调用 FxProtocol 的 operate 函数开仓
        try IPoolManager(fxProtocolPoolManager).operate(
            params.fxProtocolPool,
            0, // 新仓位
            int256(params.flashLoanAmount), // 抵押品数量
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
    }
}

/**
 * @title TestUniswapV4FlashOpenComplete
 * @notice 使用 Uniswap V4 PoolKey 进行闪电贷开仓测试 - 完整版
 * @dev 运行命令: forge script script/TestUniswapV4FlashOpenComplete.s.sol --rpc-url sepolia --broadcast -vvv --tc TestUniswapV4FlashOpenComplete
 */
contract TestUniswapV4FlashOpenComplete is Script {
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
        console.log("   Complete Implementation");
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
        UniswapV4FlashOpenRouterComplete router = new UniswapV4FlashOpenRouterComplete(
            poolManager,
            fxUSD,
            address(uniV4PM)
        );
        console.log("UniswapV4FlashOpenRouterComplete deployed:", address(router));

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

        // 6. 为用户准备额外的抵押品（用于还款）
        wstETH.mint(deployer, 2 ether);
        IERC20(collateralToken).approve(address(router), type(uint256).max);
        console.log("Prepared additional collateral for repayment");

        // 7. 授权 Router 转移代币
        IERC20(collateralToken).approve(address(router), type(uint256).max);
        console.log("Approved collateral to Router");

        // 8. 准备开仓参数
        uint256 flashLoanAmount = 5 ether;
        uint256 fxUSDToMint = 10000 ether;

        // 9. 准备 PoolKey (Uniswap V4)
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
        console.log("Flash Loan Amount:", flashLoanAmount / 1e18);
        console.log("Minting FxUSD:", fxUSDToMint / 1e18);
        console.log("\n");

        // 10. 执行闪电贷开仓
        try router.flashOpenPosition(
            poolKey,
            wstETHPool,
            collateralToken,
            flashLoanAmount,
            fxUSDToMint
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
    uint256 flashLoanAmount; // 闪电贷借入数量
    uint256 fxUSDToMint;     // 要铸造的 FxUSD 数量
}
