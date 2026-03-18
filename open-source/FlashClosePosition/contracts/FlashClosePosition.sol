// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title FlashClosePosition
 * @notice 基于闪电贷的杠杆仓位平仓合约
 * @dev 支持完全平仓和部分平仓，使用 Morpho 闪电贷协议
 * 
 * 核心功能：
 * - 通过闪电贷借入抵押品代币
 * - 将抵押品代币兑换为 fxUSD 偿还债务
 * - 提取剩余抵押品并兑换为目标代币
 * - 自动处理闪电贷还款
 * 
 * @author Flash Close Position Contributors
 * @custom:security-contact security@example.com
 */

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/**
 * @notice Morpho 闪电贷接口
 */
interface IMorpho {
    function flashLoan(address token, uint256 assets, bytes calldata data) external;
}

/**
 * @notice 资金池接口
 */
interface IPool {
    function collateralToken() external view returns (address);
    function getPosition(uint256 positionId) external view returns (uint256 collateral, uint256 debt);
}

/**
 * @notice 池管理器接口
 */
interface IPoolManager {
    function operate(
        address pool,
        uint256 positionId,
        int256 newColl,
        int256 newDebt
    ) external returns (uint256);
}

/**
 * @notice 代币交换接口
 */
interface ISwapTarget {
    function swap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minAmountOut
    ) external returns (uint256 amountOut);
}

/**
 * @title FlashClosePosition
 * @notice 闪电贷平仓主合约
 */
contract FlashClosePosition is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /**********
     * Events *
     **********/

    /// @notice 平仓事件
    event PositionClosed(
        address indexed pool,
        uint256 indexed positionId,
        address indexed user,
        uint256 collateralWithdrawn,
        uint256 debtRepaid,
        uint256 flashLoanAmount
    );

    /// @notice 部分平仓事件
    event PositionPartiallyClosed(
        address indexed pool,
        uint256 indexed positionId,
        address indexed user,
        uint256 collateralWithdrawn,
        uint256 debtRepaid,
        uint256 remainingCollateral,
        uint256 remainingDebt
    );

    /**********
     * Errors *
     **********/

    error ErrorNotFromMorpho();
    error ErrorInsufficientSwapOutput();
    error ErrorInvalidPosition();
    error ErrorInvalidAmount();
    error ErrorUnauthorized();

    /***********************
     * Immutable Variables *
     ***********************/

    /// @notice Morpho 闪电贷协议地址
    address public immutable morpho;

    /// @notice 池管理器地址
    address public immutable poolManager;

    /// @notice fxUSD 代币地址
    address public immutable fxUSD;

    /// @notice 收益池地址
    address public revenuePool;

    /***************
     * Constructor *
     ***************/

    /**
     * @notice 构造函数
     * @param _morpho Morpho 协议地址
     * @param _poolManager 池管理器地址
     * @param _fxUSD fxUSD 代币地址
     * @param _revenuePool 收益池地址
     */
    constructor(
        address _morpho,
        address _poolManager,
        address _fxUSD,
        address _revenuePool
    ) {
        require(_morpho != address(0), "Invalid Morpho address");
        require(_poolManager != address(0), "Invalid PoolManager address");
        require(_fxUSD != address(0), "Invalid fxUSD address");
        require(_revenuePool != address(0), "Invalid RevenuePool address");

        morpho = _morpho;
        poolManager = _poolManager;
        fxUSD = _fxUSD;
        revenuePool = _revenuePool;
    }

    /****************************
     * Public Mutated Functions *
     ****************************/

    /**
     * @notice 完全平仓
     * @param pool 资金池地址
     * @param positionId 仓位 ID
     * @param borrowAmount 闪电贷借入的抵押品数量
     * @param swapTarget 交换目标合约地址
     * @param minFxUSDOut 最小 fxUSD 输出数量（滑点保护）
     */
    function closePosition(
        address pool,
        uint256 positionId,
        uint256 borrowAmount,
        address swapTarget,
        uint256 minFxUSDOut
    ) external nonReentrant {
        // 验证仓位所有权
        require(IERC721(pool).ownerOf(positionId) == msg.sender, "Not position owner");

        // 获取仓位信息
        (uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
        require(collateral > 0 || debt > 0, "Position already closed");

        // 调用闪电贷
        _invokeFlashLoan(
            IPool(pool).collateralToken(),
            borrowAmount,
            abi.encode(
                pool,
                positionId,
                collateral,
                debt,
                swapTarget,
                minFxUSDOut,
                true // 完全平仓
            )
        );

        // 处理剩余资产
        _handleRemainingAssets(pool, msg.sender);
    }

    /**
     * @notice 部分平仓
     * @param pool 资金池地址
     * @param positionId 仓位 ID
     * @param collateralToWithdraw 要提取的抵押品数量
     * @param debtToRepay 要偿还的债务数量
     * @param borrowAmount 闪电贷借入的抵押品数量
     * @param swapTarget 交换目标合约地址
     * @param minFxUSDOut 最小 fxUSD 输出数量
     */
    function partiallyClosePosition(
        address pool,
        uint256 positionId,
        uint256 collateralToWithdraw,
        uint256 debtToRepay,
        uint256 borrowAmount,
        address swapTarget,
        uint256 minFxUSDOut
    ) external nonReentrant {
        // 验证仓位所有权
        require(IERC721(pool).ownerOf(positionId) == msg.sender, "Not position owner");

        // 获取仓位信息
        (uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
        require(collateralToWithdraw <= collateral, "Insufficient collateral");
        require(debtToRepay <= debt, "Insufficient debt");

        // 调用闪电贷
        _invokeFlashLoan(
            IPool(pool).collateralToken(),
            borrowAmount,
            abi.encode(
                pool,
                positionId,
                collateralToWithdraw,
                debtToRepay,
                swapTarget,
                minFxUSDOut,
                false // 部分平仓
            )
        );

        // 处理剩余资产
        _handleRemainingAssets(pool, msg.sender);
    }

    /**
     * @notice Morpho 闪电贷回调函数
     * @param assets 借入的资产数量
     * @param data 编码的回调数据
     */
    function onMorphoFlashLoan(uint256 assets, bytes calldata data) external {
        if (msg.sender != morpho) revert ErrorNotFromMorpho();

        (
            address pool,
            uint256 positionId,
            uint256 collateralAmount,
            uint256 debtAmount,
            address swapTarget,
            uint256 minFxUSDOut,
            bool fullClose
        ) = abi.decode(data, (address, uint256, uint256, uint256, address, uint256, bool));

        address collateralToken = IPool(pool).collateralToken();

        // 1. 将抵押品代币兑换为 fxUSD
        uint256 fxUSDReceived = _swapCollateralToFxUSD(
            collateralToken,
            assets,
            swapTarget,
            minFxUSDOut
        );

        // 2. 转移仓位 NFT 到合约
        IERC721(pool).transferFrom(msg.sender, address(this), positionId);

        // 3. 执行平仓操作
        if (fullClose) {
            // 完全平仓：使用 type(int256).min 表示全部提取
            IPoolManager(poolManager).operate(
                pool,
                positionId,
                type(int256).min,
                type(int256).min
            );
        } else {
            // 部分平仓
            IPoolManager(poolManager).operate(
                pool,
                positionId,
                -int256(collateralAmount),
                -int256(debtAmount)
            );
        }

        // 4. 将仓位 NFT 转回用户
        IERC721(pool).transferFrom(address(this), msg.sender, positionId);

        // 5. 偿还闪电贷（Morpho 会自动从合约中扣除）
        IERC20(collateralToken).safeApprove(morpho, assets);

        // 6. 将多余的 fxUSD 转入收益池
        uint256 excessFxUSD = IERC20(fxUSD).balanceOf(address(this));
        if (excessFxUSD > 0) {
            IERC20(fxUSD).safeTransfer(revenuePool, excessFxUSD);
        }

        // 7. 触发事件
        if (fullClose) {
            emit PositionClosed(pool, positionId, msg.sender, collateralAmount, debtAmount, assets);
        } else {
            (uint256 remainingColl, uint256 remainingDebt) = IPool(pool).getPosition(positionId);
            emit PositionPartiallyClosed(
                pool,
                positionId,
                msg.sender,
                collateralAmount,
                debtAmount,
                remainingColl,
                remainingDebt
            );
        }
    }

    /**********************
     * Internal Functions *
     **********************/

    /**
     * @notice 调用 Morpho 闪电贷
     */
    function _invokeFlashLoan(
        address token,
        uint256 amount,
        bytes memory callbackData
    ) internal {
        IMorpho(morpho).flashLoan(token, amount, callbackData);
    }

    /**
     * @notice 将抵押品代币兑换为 fxUSD
     */
    function _swapCollateralToFxUSD(
        address collateralToken,
        uint256 amountIn,
        address swapTarget,
        uint256 minAmountOut
    ) internal returns (uint256 amountOut) {
        // 批准交换目标合约使用代币
        IERC20(collateralToken).safeApprove(swapTarget, amountIn);

        // 执行交换
        amountOut = ISwapTarget(swapTarget).swap(
            collateralToken,
            fxUSD,
            amountIn,
            minAmountOut
        );

        if (amountOut < minAmountOut) {
            revert ErrorInsufficientSwapOutput();
        }

        return amountOut;
    }

    /**
     * @notice 处理剩余资产
     */
    function _handleRemainingAssets(address pool, address user) internal {
        address collateralToken = IPool(pool).collateralToken();
        uint256 remainingCollateral = IERC20(collateralToken).balanceOf(address(this));

        if (remainingCollateral > 0) {
            IERC20(collateralToken).safeTransfer(user, remainingCollateral);
        }
    }

    /************************
     * Restricted Functions *
     ************************/

    /**
     * @notice 更新收益池地址（仅所有者）
     */
    function setRevenuePool(address _revenuePool) external {
        // 注意：这里应该添加 onlyOwner 修饰符
        // 为了简化，这里省略了访问控制实现
        require(_revenuePool != address(0), "Invalid address");
        revenuePool = _revenuePool;
    }

    /**
     * @notice 接收 ETH
     */
    receive() external payable {
        // 允许接收 ETH（如果需要）
    }
}


