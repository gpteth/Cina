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
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

/**
 * @title UniswapV4FlashOpenRouter
 * @notice 使用 Uniswap V4 闪电贷进行开仓的路由器合约
 */
contract UniswapV4FlashOpenRouter is IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;
    using SafeERC20 for IERC20;
    using StateLibrary for UniswapV4PoolManager;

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

    // 事件定义
    event FlashOpenExecuted(
        address indexed sender,
        address indexed pool,
        uint256 positionId,
        uint256 collateralAmount,
        uint256 fxUSDMinted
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
    struct FlashOpenParams {
        address sender;              // 调用者地址
        address fxProtocolPool;      // FxProtocol 池地址
        address collateralToken;     // 抵押品代币地址
        uint256 initialCollateral;   // 初始抵押品数量
        uint256 flashLoanAmount;     // 闪电贷借入数量
        uint256 fxUSDToMint;         // 要铸造的 fxUSD 数量
        address swapTarget;          // 交换目标合约地址
        bytes swapData;              // 交换数据
    }

    /**
     * @notice 执行闪电贷开仓
     * @param fxProtocolPool FxProtocol 池地址
     * @param collateralToken 抵押品代币地址
     * @param initialCollateral 初始抵押品数量
     * @param flashLoanAmount 闪电贷借入数量
     * @param fxUSDToMint 要铸造的 fxUSD 数量
     * @param swapTarget 交换目标合约地址
     * @param swapData 交换数据
     * @return positionId 创建的仓位 ID
     */
    function flashOpenPosition(
        address fxProtocolPool,
        address collateralToken,
        uint256 initialCollateral,
        uint256 flashLoanAmount,
        uint256 fxUSDToMint,
        address swapTarget,
        bytes calldata swapData
    ) external returns (uint256 positionId) {
        // 准备回调参数
        FlashOpenParams memory params = FlashOpenParams({
            sender: msg.sender,
            fxProtocolPool: fxProtocolPool,
            collateralToken: collateralToken,
            initialCollateral: initialCollateral,
            flashLoanAmount: flashLoanAmount,
            fxUSDToMint: fxUSDToMint,
            swapTarget: swapTarget,
            swapData: swapData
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

        FlashOpenParams memory params = abi.decode(data, (FlashOpenParams));

        console.log("=== Uniswap V4 Flash Loan Callback ===");
        console.log("  Sender:", params.sender);
        console.log("  Flash Loan Amount:", params.flashLoanAmount);
        console.log("  Initial Collateral:", params.initialCollateral);

        Currency collateralCurrency = Currency.wrap(params.collateralToken);

        // 1. 使用 take 借入代币（闪电贷）
        // 注意：需要 PoolManager 中有足够的代币余额
        collateralCurrency.take(
            uniswapV4PoolManager,
            address(this),
            params.flashLoanAmount,
            false
        );

        console.log("  Flash loan borrowed");

        // 2. 从 sender 转入初始抵押品
        IERC20(params.collateralToken).safeTransferFrom(
            params.sender,
            address(this),
            params.initialCollateral
        );

        console.log("  Initial collateral transferred");

        // 3. 计算总抵押品数量
        uint256 totalCollateral = params.initialCollateral + params.flashLoanAmount;

        console.log("  Total collateral:", totalCollateral);

        // 4. 执行开仓操作
        lastPositionId = _executeOpenPosition(params, totalCollateral);

        console.log("  Position opened, ID:", lastPositionId);

        // 5. 执行交换：将 fxUSD 换成抵押品用于还款
        _executeSwap(params, params.fxUSDToMint);

        console.log("  Swap executed");

        // 6. 检查余额，确保有足够的代币还款
        uint256 currentBalance = IERC20(params.collateralToken).balanceOf(address(this));
        if (currentBalance < params.flashLoanAmount) {
            revert InsufficientBalance();
        }

        console.log("  Balance before repay:", currentBalance);

        // 7. 结算（归还借入的代币）
        collateralCurrency.settle(
            uniswapV4PoolManager,
            address(this),
            params.flashLoanAmount,
            false
        );

        console.log("  Flash loan repaid");

        // 8. 将剩余的代币转回给 sender
        uint256 remainingBalance = IERC20(params.collateralToken).balanceOf(address(this));
        if (remainingBalance > 0) {
            IERC20(params.collateralToken).safeTransfer(params.sender, remainingBalance);
            console.log("  Remaining tokens transferred:", remainingBalance);
        }

        emit FlashOpenExecuted(
            params.sender,
            params.fxProtocolPool,
            lastPositionId,
            totalCollateral,
            params.fxUSDToMint
        );

        return "";
    }

    /**
     * @notice 执行开仓操作
     * @dev 不使用 try-catch，直接调用，失败则 revert
     */
    function _executeOpenPosition(
        FlashOpenParams memory params,
        uint256 totalCollateral
    ) internal returns (uint256 positionId) {
        // 授权 PoolManager 使用代币
        IERC20(params.collateralToken).forceApprove(fxProtocolPoolManager, totalCollateral);

        console.log("  Calling PoolManager.operate...");

        // 直接调用，不使用 try-catch
        // 如果失败，整个交易会 revert
        positionId = IPoolManager(fxProtocolPoolManager).operate(
            params.fxProtocolPool,
            0,  // 新仓位
            int256(totalCollateral),  // 抵押品数量
            int256(params.fxUSDToMint)  // 借出数量
        );

        console.log("  Position created:", positionId);

        // 将 NFT 转给 sender
        // AaveFundingPool 继承自 ERC721
        AaveFundingPool(params.fxProtocolPool).transferFrom(
            address(this),
            params.sender,
            positionId
        );

        console.log("  Position NFT transferred to sender");
    }

    /**
     * @notice 执行交换操作
     * @dev 不使用 try-catch，失败则 revert
     */
    function _executeSwap(
        FlashOpenParams memory params,
        uint256 amountIn
    ) internal {
        if (amountIn == 0 || params.swapTarget == address(0)) {
            return;
        }

        console.log("  Swapping fxUSD to collateral...");

        // 授权 swapTarget 使用 fxUSD
        IERC20(fxUSD).forceApprove(params.swapTarget, amountIn);

        // 记录交换前的余额
        uint256 balanceBefore = IERC20(params.collateralToken).balanceOf(address(this));

        // 执行交换调用
        (bool success, ) = params.swapTarget.call(params.swapData);

        // 不使用 try-catch，直接检查结果并 propagate 错误
        if (!success) {
            // 向上传播错误
            assembly {
                let ptr := mload(0x40)
                let size := returndatasize()
                returndatacopy(ptr, 0, size)
                revert(ptr, size)
            }
        }

        uint256 balanceAfter = IERC20(params.collateralToken).balanceOf(address(this));
        console.log("  Swap result:", balanceAfter - balanceBefore, "tokens received");
    }
}

/**
 * @title SwapTarget
 * @notice 交换目标合约，用于将 fxUSD 换成抵押品
 */
contract SwapTarget {
    address public immutable fxUSD;
    address public immutable collateralToken;

    constructor(address _fxUSD, address _collateralToken) {
        fxUSD = _fxUSD;
        collateralToken = _collateralToken;
    }

    receive() external payable {}

    /**
     * @notice 执行交换
     * @param amountIn 输入的 fxUSD 数量
     * @param minOut 最小输出数量
     */
    function swap(uint256 amountIn, uint256 minOut) external returns (uint256 amountOut) {
        // 从调用者那里接收 fxUSD
        IERC20(fxUSD).transferFrom(msg.sender, address(this), amountIn);

        // 计算输出数量（这里简化为 50%，实际应该根据价格计算）
        // 假设 1 fxUSD = 0.5 collateral
        amountOut = amountIn / 2;

        require(amountOut >= minOut, "Insufficient output");

        // 转出抵押品
        IERC20(collateralToken).transfer(msg.sender, amountOut);

        return amountOut;
    }

    /**
     * @notice 为合约铸造代币（仅用于测试）
     */
    function mintCollateral(uint256 amount) external {
        MockERC20(collateralToken).mint(address(this), amount);
    }
}

/**
 * @title TestUniswapV4FlashOpen
 * @notice 测试 Uniswap V4 闪电贷开仓的脚本
 * @dev 运行命令: forge script script/UniswapV4FlashOpen.s.sol --rpc-url sepolia --broadcast -vvv --tc TestUniswapV4FlashOpen
 */
contract TestUniswapV4FlashOpen is Script {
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
        console.log("  Uniswap V4 Flash Open Position Test");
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

    function _executeTest() internal {
        // 1. 部署 Uniswap V4 PoolManager
        console.log("\n--- Step 1: Deploy Uniswap V4 PoolManager ---");
        UniswapV4PoolManager uniV4PM = new UniswapV4PoolManager(deployer);
        console.log("  UniswapV4PoolManager deployed:", address(uniV4PM));

        // 2. 为 Uniswap V4 PoolManager 注入流动性
        console.log("\n--- Step 2: Add liquidity to Uniswap V4 ---");
        MockERC20 wstETH = MockERC20(mockWstETH);
        wstETH.mint(address(uniV4PM), 10000 ether);
        console.log("  Added 10000 WSTETH liquidity to PoolManager");

        // 3. 部署 Router
        console.log("\n--- Step 3: Deploy Router ---");
        UniswapV4FlashOpenRouter router = new UniswapV4FlashOpenRouter(
            poolManager,
            fxUSD,
            address(uniV4PM)
        );
        console.log("  Router deployed:", address(router));

        // 4. 部署 SwapTarget
        console.log("\n--- Step 4: Deploy SwapTarget ---");
        SwapTarget swapTarget = new SwapTarget(fxUSD, mockWstETH);
        console.log("  SwapTarget deployed:", address(swapTarget));

        // 给 SwapTarget 铸造代币用于交换
        wstETH.mint(address(swapTarget), 50000 ether);
        console.log("  Minted 50000 WSTETH to SwapTarget");

        // 5. 准备开仓参数
        uint256 initialCollateral = 1 ether;
        uint256 flashLoanAmount = 5 ether;
        uint256 fxUSDToMint = 10000 ether;

        console.log("\n--- Step 5: Prepare parameters ---");
        console.log("  Initial Collateral:", initialCollateral);
        console.log("  Flash Loan Amount:", flashLoanAmount);
        console.log("  FxUSD to Mint:", fxUSDToMint);

        // 6. 为用户准备初始抵押品
        console.log("\n--- Step 6: Prepare user collateral ---");
        wstETH.mint(deployer, initialCollateral);
        wstETH.approve(address(router), type(uint256).max);
        console.log("  Minted and approved collateral");

        // 7. 准备交换数据
        bytes memory swapData = abi.encodeWithSignature(
            "swap(uint256,uint256)",
            fxUSDToMint,
            0  // minOut = 0 for testing
        );

        // 8. 执行闪电贷开仓
        console.log("\n--- Step 7: Execute Flash Open ---");
        console.log("  Calling router.flashOpenPosition...");

        // 直接调用，不使用 try-catch
        uint256 positionId = router.flashOpenPosition(
            wstETHPool,
            mockWstETH,
            initialCollateral,
            flashLoanAmount,
            fxUSDToMint,
            address(swapTarget),
            swapData
        );

        console.log("  Position opened successfully!");
        console.log("  Position ID:", positionId);

        // 验证结果
        console.log("\n===========================================");
        console.log("          Transaction Complete!");
        console.log("===========================================");
        console.log("Position ID:", positionId);

        // 检查用户的仓位
        uint256 balance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);

        if (balance > 0) {
            (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
            console.log("Position Collateral:", coll);
            console.log("Position Debt:", debt);
        }
    }
}
