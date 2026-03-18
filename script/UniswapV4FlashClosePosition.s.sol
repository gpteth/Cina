// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {CurrencySettler} from "@uniswap/v4-core/test/utils/CurrencySettler.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/**
 * @title UniswapV4FlashClosePosition
 * @notice 使用 Uniswap v4 闪电贷进行平仓的测试脚本
 * @dev 实现 IUnlockCallback 接口来处理 Uniswap v4 的 unlock 回调
 *
 * 流程：
 * 1. 调用 unlock 进入 Uniswap v4 的锁定上下文
 * 2. 在 unlockCallback 中使用 take 借入代币（闪电贷）
 * 3. 执行平仓操作
 * 4. 使用 settle 还款
 */
contract UniswapV4FlashClosePosition is Script, IUnlockCallback {
    using CurrencySettler for Currency;
    using CurrencyLibrary for Currency;

    // 合约地址
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    IUniswapV4PoolManager uniswapV4PoolManager;
    address deployer;

    // 闪电贷参数
    uint256 constant FLASH_LOAN_AMOUNT = 10 ether;

    /**
     * @notice 主执行函数
     */
    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");

        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");

        // 获取部署者私钥和地址
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        // Uniswap v4 PoolManager 地址（Sepolia 测试网）
        // 如果 Sepolia 没有部署，需要先部署一个用于测试
        uniswapV4PoolManager = IUniswapV4PoolManager(0x0000000000000000000000000000000000000000); // 待更新

        console.log("\n=== Uniswap V4 Flash Close Position ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);
        console.log("UniswapV4PoolManager:", address(uniswapV4PoolManager));

        vm.startBroadcast(deployerPrivateKey);

        // 检查是否有现有仓位
        uint256 positionId = checkExistingPosition();

        if (positionId == 0) {
            console.log("\nNo existing position found. Please create a position first.");
            vm.stopBroadcast();
            return;
        }

        // 执行平仓
        executeClosePosition(positionId);

        vm.stopBroadcast();
    }

    /**
     * @notice 检查用户是否有现有仓位
     */
    function checkExistingPosition() internal view returns (uint256 positionId) {
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("\n--- Checking Existing Position ---");
        console.log("User Position NFT Balance:", balance);

        if (balance == 0) {
            console.log("No position found for user");
            return 0;
        }

        // 查找有实际余额的仓位
        for (uint256 i = 1; i <= 100; i++) {
            try AaveFundingPool(wstETHPool).ownerOf(i) returns (address owner) {
                if (owner == deployer) {
                    (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(i);
                    console.log("Checking Position ID:", i);
                    console.log("  Collateral:", coll);
                    console.log("  Debt:", debt);

                    if (coll > 0 || debt > 0) {
                        positionId = i;
                        console.log("Found valid position with balance!");
                        break;
                    }
                }
            } catch {
                continue;
            }
        }

        return positionId;
    }

    /**
     * @notice 执行平仓操作
     */
    function executeClosePosition(uint256 positionId) internal {
        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);

        console.log("\n--- Position Information ---");
        console.log("Position ID:", positionId);
        console.log("Collateral:", coll);
        console.log("Debt:", debt);

        // 部署 SwapTarget
        SwapTargetForClose swapTarget = new SwapTargetForClose(fxUSD, mockWstETH);
        console.log("SwapTargetForClose deployed at:", address(swapTarget));

        // 为 SwapTarget 准备 fxUSD
        MockERC20(fxUSD).mint(address(swapTarget), debt);
        console.log("Prepared fxUSD for SwapTarget:", debt);

        // 授权 PoolManager 转移仓位 NFT
        IERC721(wstETHPool).approve(poolManager, positionId);
        console.log("Approved PoolManager to transfer position NFT");

        // 准备闪电贷参数
        FlashCloseParams memory params = FlashCloseParams({
            positionId: positionId,
            pool: wstETHPool,
            collateralToken: mockWstETH,
            swapTarget: address(swapTarget),
            debtToRepay: debt,
            flashLoanAmount: FLASH_LOAN_AMOUNT
        });

        // 调用 Uniswap v4 的 unlock 进行闪电贷
        bytes memory data = abi.encode(params);
        uniswapV4PoolManager.unlock(data);

        console.log("Flash close executed successfully!");

        // 检查平仓后的状态
        checkPositionAfterClose(positionId);
    }

    /**
     * @notice Uniswap v4 的 unlock 回调函数
     * @dev 在这个函数中执行闪电贷逻辑：
     *      1. 使用 take 借入代币
     *      2. 执行平仓操作
     *      3. 使用 settle 还款
     */
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(uniswapV4PoolManager), "Not from PoolManager");

        FlashCloseParams memory params = abi.decode(data, (FlashCloseParams));

        console.log("\n--- Flash Loan Callback ---");
        console.log("Flash Loan Amount:", params.flashLoanAmount);

        // 1. 使用 take 借入代币（闪电贷）
        Currency collateralCurrency = Currency.wrap(params.collateralToken);
        collateralCurrency.take(
            uniswapV4PoolManager,
            address(this),
            params.flashLoanAmount,
            false // 不使用 ERC-6909 claims
        );

        console.log("Borrowed via flash loan:", params.flashLoanAmount);

        // 2. 执行平仓操作
        _executeClose(params);

        // 3. 还款
        uint256 balance = IERC20(params.collateralToken).balanceOf(address(this));
        console.log("Repaying flash loan:", balance);

        collateralCurrency.settle(
            uniswapV4PoolManager,
            address(this),
            balance,
            false
        );

        return "";
    }

    /**
     * @notice 执行实际的平仓逻辑
     */
    function _executeClose(FlashCloseParams memory params) internal {
        // 授权 PoolManager 使用抵押品代币
        IERC20(params.collateralToken).approve(poolManager, params.flashLoanAmount);

        // 准备交换数据（期望返回的 fxUSD 数量）
        bytes memory swapData = abi.encode(params.debtToRepay);

        // 调用 SwapTarget 进行交换
        (bool success, bytes memory returnData) = params.swapTarget.call(swapData);
        require(success, "Swap failed");

        // 检查收到的 fxUSD 数量
        uint256 fxUSDReceived = abi.decode(returnData, (uint256));
        console.log("Received fxUSD from swap:", fxUSDReceived);

        // 授权 PoolManager 使用 fxUSD
        IERC20(fxUSD).approve(poolManager, fxUSDReceived);

        // 执行平仓操作
        IPoolManager(poolManager).operate(
            params.pool,
            params.positionId,
            -int256(params.flashLoanAmount), // 减少抵押品
            -int256(fxUSDReceived) // 减少债务
        );

        console.log("Position closed successfully");
    }

    /**
     * @notice 检查平仓后的仓位状态
     */
    function checkPositionAfterClose(uint256 positionId) internal view {
        console.log("\n--- Position Status After Close ---");

        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);

        try AaveFundingPool(wstETHPool).getPosition(positionId) returns (uint256 coll, uint256 debt) {
            console.log("Position", positionId, "Collateral:", coll);
            console.log("Position", positionId, "Debt:", debt);
            if (coll == 0 && debt == 0) {
                console.log(" Position successfully closed!");
            } else {
                console.log(" Position still has collateral or debt");
            }
        } catch {
            console.log("Position", positionId, "not found or already closed");
        }

        // 检查用户余额
        uint256 wstETHBalance = IERC20(mockWstETH).balanceOf(deployer);
        uint256 fxUSDBalance = IERC20(fxUSD).balanceOf(deployer);
        console.log("User wstETH Balance:", wstETHBalance);
        console.log("User fxUSD Balance:", fxUSDBalance);
    }

    /**
     * @notice 接收 ETH 的回退函数
     */
    receive() external payable {}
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
        // 从调用数据中解码期望返回的 fxUSD 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));

        // 从调用者接收抵押品代币
        uint256 collateralAmount = IERC20(collateralToken).allowance(msg.sender, address(this));
        if (collateralAmount > 0) {
            IERC20(collateralToken).transferFrom(msg.sender, address(this), collateralAmount);
        }

        // 将 fxUSD 转给调用者
        IERC20(fxUSD).transfer(msg.sender, returnAmount);

        // 返回实际转移的 fxUSD 数量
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
    uint256 positionId;       // 仓位 ID
    address pool;             // 池地址
    address collateralToken;  // 抵押品代币地址
    address swapTarget;       // 交换目标合约地址
    uint256 debtToRepay;      // 需要偿还的债务数量
    uint256 flashLoanAmount;  // 闪电贷借入数量
}
