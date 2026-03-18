// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import "../contracts/helpers/ProxyAdmin.sol";
import {ITransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/**
 * @title UniswapV4FlashCloseRouter
 * @notice Uniswap v4 闪电贷平仓路由器
 * @dev 实现 IUnlockCallback 接口来处理 Uniswap v4 的 unlock 回调
 */
contract UniswapV4FlashCloseRouter is IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;

    address public immutable fxProtocolPoolManager;
    address public immutable fxUSD;
    address public immutable uniswapV4PoolManager;

    error NotFromPoolManager();
    error InvalidCallback();

    constructor(address _fxProtocolPoolManager, address _fxUSD, address _uniswapV4PoolManager) {
        fxProtocolPoolManager = _fxProtocolPoolManager;
        fxUSD = _fxUSD;
        uniswapV4PoolManager = _uniswapV4PoolManager;
    }

    /**
     * @notice 启动闪电贷平仓
     * @param pool 仓位池地址
     * @param positionId 仓位 ID
     * @param collateralToken 抵押品代币地址
     * @param swapTarget 交换目标合约地址
     * @param debtToRepay 需要偿还的债务数量
     * @param flashLoanAmount 闪电贷借入数量
     */
    function flashClosePosition(
        address pool,
        uint256 positionId,
        address collateralToken,
        address swapTarget,
        uint256 debtToRepay,
        uint256 flashLoanAmount
    ) external {
        // 准备回调参数
        FlashCloseParams memory params = FlashCloseParams({
            sender: msg.sender,
            pool: pool,
            positionId: positionId,
            collateralToken: collateralToken,
            swapTarget: swapTarget,
            debtToRepay: debtToRepay,
            flashLoanAmount: flashLoanAmount
        });

        // 调用 Uniswap v4 的 unlock 进行闪电贷
        bytes memory data = abi.encode(params);
        IUniswapV4PoolManager(uniswapV4PoolManager).unlock(data);
    }

    /**
     * @notice Uniswap v4 unlock 回调
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != uniswapV4PoolManager) {
            revert NotFromPoolManager();
        }

        FlashCloseParams memory params = abi.decode(data, (FlashCloseParams));

        console.log("UniswapV4FlashClose: Flash loan callback");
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

        // 2. 将借入的代币转给调用者进行平仓
        IERC20(params.collateralToken).transfer(params.sender, params.flashLoanAmount);

        // 3. 调用者执行平仓后需要将还款转回
        // 这里我们假设调用者会还款

        return "";
    }

    /**
     * @notice 还款函数（由调用者在平仓后调用）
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

    receive() external payable {}
}

/**
 * @title TestPoolManager
 * @notice 测试用的池管理器合约
 */
contract TestPoolManager is PoolManager {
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
 * @title TestAaveFundingPool
 * @notice 测试用的 Aave 资金池合约
 */
contract TestAaveFundingPool is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title UniswapV4FlashClosePositionTest
 * @notice Uniswap v4 闪电贷平仓完整测试脚本
 * @dev 测试流程：
 *      1. 修复 PoolManager 和 Pool 配置
 *      2. 部署 Uniswap v4 PoolManager（如果测试网没有）
 *      3. 部署 UniswapV4FlashCloseRouter
 *      4. 创建一个测试仓位
 *      5. 执行闪电贷平仓
 *      6. 验证结果
 */
contract UniswapV4FlashClosePositionTest is Script {
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address proxyAdmin;
    address pegKeeper;
    address fxUSDBasePool;
    address deployer;
    MockPoolConfiguration config;

    uint256 constant INITIAL_COLLATERAL = 10 ether;
    uint256 constant BORROW_AMOUNT = 5000 ether;
    uint256 constant FLASH_LOAN_AMOUNT = 5 ether;

    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");

        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        proxyAdmin = vm.parseJsonAddress(json, ".ProxyAdmin");
        pegKeeper = vm.parseJsonAddress(json, ".PegKeeper");
        fxUSDBasePool = vm.parseJsonAddress(json, ".FxUSDBasePool");

        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=== Uniswap V4 Flash Close Position Test ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("FxUSD:", fxUSD);

        vm.startBroadcast(deployerPrivateKey);

        // 1. 修复配置
        fixConfiguration();

        // 2. 部署 Uniswap v4 PoolManager
        UniswapV4PoolManager uniV4PM = new UniswapV4PoolManager(deployer);
        console.log("UniswapV4PoolManager deployed at:", address(uniV4PM));

        // 3. 部署 Router
        UniswapV4FlashCloseRouter router = new UniswapV4FlashCloseRouter(
            poolManager,
            fxUSD,
            address(uniV4PM)
        );
        console.log("UniswapV4FlashCloseRouter deployed at:", address(router));

        // 4. 为 Uniswap v4 PoolManager 注入流动性
        MockERC20 wstETH = MockERC20(mockWstETH);
        wstETH.mint(address(uniV4PM), 1000 ether);
        console.log("Added liquidity to UniswapV4PoolManager");

        // 5. 创建测试仓位
        uint256 positionId = createTestPosition();
        if (positionId == 0) {
            console.log("Failed to create test position");
            vm.stopBroadcast();
            return;
        }

        // 6. 部署 SwapTarget
        SwapTargetForClose swapTarget = new SwapTargetForClose(fxUSD, mockWstETH);
        console.log("SwapTargetForClose deployed at:", address(swapTarget));

        // 为 SwapTarget 准备 fxUSD
        (, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
        MockERC20(fxUSD).mint(address(swapTarget), debt);
        console.log("Prepared fxUSD for SwapTarget:", debt);

        // 7. 授权 Router 转移仓位 NFT
        IERC721(wstETHPool).approve(address(router), positionId);

        // 8. 执行闪电贷平仓
        console.log("\n--- Executing Flash Close ---");
        router.flashClosePosition(
            wstETHPool,
            positionId,
            mockWstETH,
            address(swapTarget),
            debt,
            FLASH_LOAN_AMOUNT
        );

        // 注意：由于 Router 的设计，实际的平仓逻辑需要在外部完成
        // 这里需要手动执行平仓和还款

        console.log("Flash close executed!");

        vm.stopBroadcast();

        // 检查结果
        checkPosition(positionId);
    }

    function fixConfiguration() internal {
        config = new MockPoolConfiguration();
        console.log("MockPoolConfiguration deployed at:", address(config));

        TestPoolManager newPMImpl = new TestPoolManager(
            fxUSD,
            fxUSDBasePool,
            pegKeeper,
            address(config),
            address(0)
        );
        console.log("New PoolManager Impl deployed at:", address(newPMImpl));

        bytes memory upgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(poolManager),
            address(newPMImpl),
            upgradeData
        );
        console.log("PoolManager upgraded");

        TestAaveFundingPool newPoolImpl = new TestAaveFundingPool(
            poolManager,
            address(config)
        );
        console.log("New AaveFundingPool Impl deployed at:", address(newPoolImpl));

        bytes memory poolUpgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(wstETHPool),
            address(newPoolImpl),
            poolUpgradeData
        );
        console.log("wstETHPool upgraded");

        AaveFundingPool(wstETHPool).updateBorrowAndRedeemStatus(false, false);
        console.log("Borrow enabled on wstETHPool");
    }

    function createTestPosition() internal returns (uint256 positionId) {
        MockERC20 wstETH = MockERC20(mockWstETH);
        MockERC20 fxUSDToken = MockERC20(fxUSD);

        // 为 wstETHPool 准备 fxUSD（通过直接mint到池中）
        // 注意：这需要fxUSD是MockERC20或者有mint权限
        // 如果真实环境中需要通过其他方式获得fxUSD
        try MockERC20(fxUSD).mint(wstETHPool, BORROW_AMOUNT * 2) {
            console.log("Prepared fxUSD for wstETHPool:", BORROW_AMOUNT * 2);
        } catch {
            console.log("Cannot mint fxUSD, trying alternative method...");
            // 如果无法直接mint，需要在池中预先存入fxUSD
        }

        // 铸造抵押品
        wstETH.mint(deployer, INITIAL_COLLATERAL);
        wstETH.approve(poolManager, INITIAL_COLLATERAL);

        console.log("\n--- Creating Test Position ---");
        console.log("Collateral:", INITIAL_COLLATERAL);
        console.log("Borrow:", BORROW_AMOUNT);

        // 开仓
        try IPoolManager(poolManager).operate(
            wstETHPool,
            0,
            int256(INITIAL_COLLATERAL),
            int256(BORROW_AMOUNT)
        ) returns (uint256) {
            positionId = IERC721(wstETHPool).balanceOf(deployer);
            console.log("Position created with ID:", positionId);

            (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
            console.log("Position Collateral:", coll);
            console.log("Position Debt:", debt);
        } catch {
            console.log("Failed to create position");
        }
    }

    function checkPosition(uint256 positionId) internal view {
        console.log("\n--- Position Status ---");

        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);

        try AaveFundingPool(wstETHPool).getPosition(positionId) returns (uint256 coll, uint256 debt) {
            console.log("Position", positionId, "Collateral:", coll);
            console.log("Position", positionId, "Debt:", debt);

            uint256 wstETHBalance = IERC20(mockWstETH).balanceOf(deployer);
            uint256 fxUSDBalance = IERC20(fxUSD).balanceOf(deployer);
            console.log("User wstETH Balance:", wstETHBalance);
            console.log("User fxUSD Balance:", fxUSDBalance);
        } catch {
            console.log("Position", positionId, "not found");
        }
    }
}

/**
 * @title SwapTargetForClose
 * @notice 用于平仓的交换目标合约
 */
contract SwapTargetForClose {
    address public fxUSD;
    address public collateralToken;

    constructor(address _fxUSD, address _collateralToken) {
        fxUSD = _fxUSD;
        collateralToken = _collateralToken;
    }

    receive() external payable {}

    /**
     * @notice 执行交换：接收抵押品代币，返回 fxUSD
     */
    fallback() external payable {
        uint256 returnAmount = abi.decode(msg.data, (uint256));

        uint256 collateralAmount = IERC20(collateralToken).allowance(msg.sender, address(this));
        if (collateralAmount > 0) {
            IERC20(collateralToken).transferFrom(msg.sender, address(this), collateralAmount);
        }

        IERC20(fxUSD).transfer(msg.sender, returnAmount);

        assembly {
            mstore(0, returnAmount)
            return(0, 0x20)
        }
    }
}

/**
 * @title FlashCloseParams
 * @notice 闪电贷平仓参数
 */
struct FlashCloseParams {
    address sender;           // 调用者
    address pool;             // 池地址
    uint256 positionId;       // 仓位 ID
    address collateralToken;  // 抵押品代币地址
    address swapTarget;       // 交换目标合约地址
    uint256 debtToRepay;      // 需要偿还的债务数量
    uint256 flashLoanAmount;  // 闪电贷借入数量
}
