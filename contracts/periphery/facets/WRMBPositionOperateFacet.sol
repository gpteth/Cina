// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { IERC721 } from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

import { IPoolManager } from "../../interfaces/IPoolManager.sol";
import { IPool } from "../../interfaces/IPool.sol";
import { IPriceOracle } from "../../price-oracle/interfaces/IPriceOracle.sol";
import { WordCodec } from "../../common/codec/WordCodec.sol";
import { LibRouter } from "../libraries/LibRouter.sol";
import { MorphoFlashLoanFacetBase } from "./MorphoFlashLoanFacetBase.sol";

/// @title IUniswapV3SwapRouter
/// @notice Uniswap V3 路由接口
interface IUniswapV3SwapRouter {
    function swapExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn,
        uint256 amountOutMinimum,
        address recipient
    ) external returns (uint256 amountOut);

    function swapWRMBToCollateral(
        address collateralToken,
        uint256 wrmbAmount,
        uint256 minCollateralOut,
        address recipient
    ) external returns (uint256 collateralAmount);

    function swapCollateralToWRMB(
        address collateralToken,
        uint256 collateralAmount,
        uint256 minWRMBOut,
        address recipient
    ) external returns (uint256 wrmbAmount);

    function swapFxUSDToCollateral(
        address collateralToken,
        uint256 fxUSDAmount,
        uint256 minCollateralOut,
        uint24 fxUSDToUSDTFee,
        uint24 usdtToCollateralFee,
        address recipient
    ) external returns (uint256 collateralAmount);

    function swapCollateralToFxUSD(
        address collateralToken,
        uint256 collateralAmount,
        uint256 minFxUSDOut,
        uint24 collateralToUSDTFee,
        uint24 usdtToFxUSDFee,
        address recipient
    ) external returns (uint256 fxUSDAmount);
}

/// @title WRMBPositionOperateFacet
/// @notice WRMB 仓位操作门面合约，支持使用 WRMB 通过 Uniswap 路由进行开仓和平仓
/// @dev 继承 MorphoFlashLoanFacetBase，作为 Diamond 代理模式的一个 facet
contract WRMBPositionOperateFacet is MorphoFlashLoanFacetBase {
    using SafeERC20 for IERC20;
    using WordCodec for bytes32;

    /**********
     * Events *
     **********/

    /// @notice WRMB 开仓事件
    /// @param pool 池子地址
    /// @param positionId 仓位 ID
    /// @param recipient 接收者地址
    /// @param wrmbAmount WRMB 输入数量
    /// @param collateralAmount 抵押品数量
    /// @param debtAmount 债务数量
    /// @param flashLoanAmount 闪电贷数量
    event WRMBOpenPosition(
        address indexed pool,
        uint256 indexed positionId,
        address indexed recipient,
        uint256 wrmbAmount,
        uint256 collateralAmount,
        uint256 debtAmount,
        uint256 flashLoanAmount
    );

    /// @notice WRMB 平仓事件
    /// @param pool 池子地址
    /// @param positionId 仓位 ID
    /// @param recipient 接收者地址
    /// @param collateralAmount 抵押品数量
    /// @param debtAmount 债务数量
    /// @param wrmbAmount WRMB 输出数量
    event WRMBClosePosition(
        address indexed pool,
        uint256 indexed positionId,
        address indexed recipient,
        uint256 collateralAmount,
        uint256 debtAmount,
        uint256 wrmbAmount
    );

    /**********
     * Errors *
     **********/

    /// @dev 兑换数量不足
    error ErrorInsufficientSwapOutput();

    /// @dev 债务比率超出范围
    error ErrorDebtRatioOutOfRange();

    /// @dev 无效的参数
    error ErrorInvalidParams();

    /***********************
     * Immutable Variables *
     ***********************/

    /// @dev fxUSD 代币地址
    address private immutable fxUSD;

    /// @dev 池管理器地址
    address private immutable poolManager;

    /// @dev WRMB 代币地址
    address private immutable wrmb;

    /// @dev Uniswap V3 路由地址
    address private immutable uniswapRouter;

    /***********
     * Structs *
     ***********/

    /// @notice WRMB 开仓参数
    /// @param pool 池子地址
    /// @param positionId 仓位 ID（0 表示新开仓）
    /// @param wrmbAmount WRMB 输入数量
    /// @param flashLoanAmount 闪电贷数量
    /// @param minCollateralOut 最小抵押品输出
    /// @param targetDebtRatio 目标债务比率
    /// @param swapFee Uniswap 交易池费率
    struct WRMBOpenParams {
        address pool;
        uint256 positionId;
        uint256 wrmbAmount;
        uint256 flashLoanAmount;
        uint256 minCollateralOut;
        uint256 targetDebtRatio;
        uint24 swapFee;
    }

    /// @notice WRMB 平仓参数
    /// @param pool 池子地址
    /// @param positionId 仓位 ID
    /// @param collateralToWithdraw 要提取的抵押品数量
    /// @param debtToRepay 要偿还的债务数量（fxUSD）
    /// @param flashLoanAmount 闪电贷数量（抵押品）
    /// @param minWRMBOut 最小 WRMB 输出
    /// @param swapFee Uniswap 交易池费率
    struct WRMBCloseParams {
        address pool;
        uint256 positionId;
        uint256 collateralToWithdraw;
        uint256 debtToRepay;
        uint256 flashLoanAmount;
        uint256 minWRMBOut;
        uint24 swapFee;
    }

    /// @notice WRMB 平仓回调数据
    struct WRMBCloseCallbackData {
        address pool;
        uint256 positionId;
        uint256 collateralToWithdraw;
        uint256 debtToRepay;
        uint256 flashLoanAmount;
        uint256 minWRMBOut;
        uint24 swapFee;
        address recipient;
    }

    /***************
     * Constructor *
     ***************/

    /// @notice 构造函数
    /// @param _morpho Morpho Blue 地址
    /// @param _poolManager 池管理器地址
    /// @param _whitelist 白名单地址
    /// @param _fxUSD fxUSD 代币地址
    /// @param _wrmb WRMB 代币地址
    /// @param _uniswapRouter Uniswap V3 路由地址
    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD,
        address _wrmb,
        address _uniswapRouter
    ) MorphoFlashLoanFacetBase(_morpho, _whitelist) {
        poolManager = _poolManager;
        fxUSD = _fxUSD;
        wrmb = _wrmb;
        uniswapRouter = _uniswapRouter;
    }

    /****************************
     * Public Mutated Functions *
     ****************************/

    /// @notice 使用 WRMB 通过 Uniswap 开仓
    /// @dev 流程：WRMB -> Uniswap -> 抵押品 -> 闪电贷 -> 开仓 -> 借 fxUSD -> 兑换 -> 还闪电贷
    /// @param params 开仓参数
    function openPositionWithWRMB(
        WRMBOpenParams calldata params
    ) external nonReentrant onlyTopLevelCall {
        if (params.wrmbAmount == 0) revert ErrorInvalidParams();

        address collateralToken = IPool(params.pool).collateralToken();

        // 1. 转入 WRMB
        IERC20(wrmb).safeTransferFrom(msg.sender, address(this), params.wrmbAmount);

        // 2. 通过 Uniswap 将 WRMB 兑换为抵押品
        IERC20(wrmb).forceApprove(uniswapRouter, params.wrmbAmount);
        uint256 collateralFromWRMB = IUniswapV3SwapRouter(uniswapRouter).swapWRMBToCollateral(
            collateralToken,
            params.wrmbAmount,
            params.minCollateralOut,
            address(this)
        );

        // 3. 发起闪电贷
        if (params.flashLoanAmount > 0) {
            bytes memory callbackData = abi.encode(
                params.pool,
                params.positionId,
                collateralFromWRMB + params.flashLoanAmount,
                params.flashLoanAmount,
                params.targetDebtRatio,
                params.swapFee,
                msg.sender
            );

            _invokeFlashLoan(collateralToken, params.flashLoanAmount, 
                abi.encodeCall(this.onWRMBOpenPositionCallback, callbackData));
        } else {
            // 无闪电贷，直接开仓
            _executeOpenPosition(
                params.pool,
                params.positionId,
                collateralFromWRMB,
                0,
                params.targetDebtRatio,
                params.swapFee,
                msg.sender
            );
        }

        // 4. 退还多余代币
        LibRouter.refundERC20(collateralToken, LibRouter.routerStorage().revenuePool);
        LibRouter.refundERC20(fxUSD, LibRouter.routerStorage().revenuePool);

        emit WRMBOpenPosition(
            params.pool,
            params.positionId,
            msg.sender,
            params.wrmbAmount,
            collateralFromWRMB,
            0, // 实际债务在回调中计算
            params.flashLoanAmount
        );
    }

    /// @notice 平仓并将抵押品兑换为 WRMB（通过 Uniswap 路由）
    /// @dev 流程：
    ///   1. 闪电贷借入抵押品 (wstETH)
    ///   2. 将部分抵押品兑换为 WRMB
    ///   3. 将 WRMB 兑换为 fxUSD 用于还债
    ///   4. 还债并取出抵押品
    ///   5. 偿还闪电贷
    ///   6. 剩余抵押品兑换为 WRMB 返还给用户
    /// @param params 平仓参数
    function closePositionToWRMB(
        WRMBCloseParams calldata params
    ) external nonReentrant onlyTopLevelCall {
        if (params.positionId == 0) revert ErrorInvalidParams();

        address collateralToken = IPool(params.pool).collateralToken();

        // 编码回调数据
        WRMBCloseCallbackData memory callbackData = WRMBCloseCallbackData({
            pool: params.pool,
            positionId: params.positionId,
            collateralToWithdraw: params.collateralToWithdraw,
            debtToRepay: params.debtToRepay,
            flashLoanAmount: params.flashLoanAmount,
            minWRMBOut: params.minWRMBOut,
            swapFee: params.swapFee,
            recipient: msg.sender
        });

        // 发起闪电贷
        _invokeFlashLoan(
            collateralToken, 
            params.flashLoanAmount,
            abi.encodeCall(this.onWRMBClosePositionCallback, abi.encode(callbackData))
        );

        // 退还多余代币
        LibRouter.refundERC20(collateralToken, LibRouter.routerStorage().revenuePool);
        LibRouter.refundERC20(fxUSD, LibRouter.routerStorage().revenuePool);
        LibRouter.refundERC20(wrmb, LibRouter.routerStorage().revenuePool);
    }

    /**********************
     * Callback Functions *
     **********************/

    /// @notice WRMB 开仓闪电贷回调
    /// @param data 编码的回调数据
    function onWRMBOpenPositionCallback(bytes calldata data) external onlySelf {
        (
            address pool,
            uint256 positionId,
            uint256 totalCollateral,
            uint256 flashLoanAmount,
            uint256 targetDebtRatio,
            uint24 swapFee,
            address recipient
        ) = abi.decode(data, (address, uint256, uint256, uint256, uint256, uint24, address));

        _executeOpenPosition(pool, positionId, totalCollateral, flashLoanAmount, targetDebtRatio, swapFee, recipient);
    }

    /// @notice WRMB 平仓闪电贷回调
    /// @dev 执行完整的平仓流程：抵押品 -> WRMB -> fxUSD -> 还债 -> 取抵押品 -> WRMB
    /// @param data 编码的回调数据
    function onWRMBClosePositionCallback(bytes calldata data) external onlySelf {
        WRMBCloseCallbackData memory p = abi.decode(data, (WRMBCloseCallbackData));
        
        address collateralToken = IPool(p.pool).collateralToken();

        // 1. 将闪电贷借来的抵押品兑换为 WRMB，再兑换为 fxUSD
        _swapCollateralToFxUSDViaWRMB(
            collateralToken, 
            p.flashLoanAmount, 
            p.debtToRepay, 
            p.swapFee
        );

        // 2. 执行平仓操作
        (uint256 collWithdrawn, uint256 debtRepaid) = _executeClosePositionCore(
            p.pool, 
            p.positionId, 
            p.collateralToWithdraw, 
            p.debtToRepay, 
            p.recipient
        );

        // 3. 将剩余抵押品兑换为 WRMB 并发送给用户
        uint256 totalWRMBOut = _convertRemainingToWRMB(
            collateralToken,
            p.flashLoanAmount,
            p.minWRMBOut,
            p.swapFee,
            p.recipient
        );

        emit WRMBClosePosition(p.pool, p.positionId, p.recipient, collWithdrawn, debtRepaid, totalWRMBOut);
    }

    /// @dev 将抵押品通过 WRMB 路由兑换为 fxUSD
    function _swapCollateralToFxUSDViaWRMB(
        address collateralToken,
        uint256 collateralAmount,
        uint256 minFxUSDOut,
        uint24 swapFee
    ) internal returns (uint256) {
        // 抵押品 -> WRMB
        IERC20(collateralToken).forceApprove(uniswapRouter, collateralAmount);
        uint256 wrmbAmount = IUniswapV3SwapRouter(uniswapRouter).swapCollateralToWRMB(
            collateralToken,
            collateralAmount,
            0,
            address(this)
        );

        // WRMB -> fxUSD
        IERC20(wrmb).forceApprove(uniswapRouter, wrmbAmount);
        return IUniswapV3SwapRouter(uniswapRouter).swapExactInputSingle(
            wrmb,
            fxUSD,
            swapFee,
            wrmbAmount,
            minFxUSDOut,
            address(this)
        );
    }

    /// @dev 执行核心平仓逻辑
    function _executeClosePositionCore(
        address pool,
        uint256 positionId,
        uint256 collateralToWithdraw,
        uint256 debtToRepay,
        address recipient
    ) internal returns (uint256 collWithdrawn, uint256 debtRepaid) {
        // 转移仓位 NFT
        IERC721(pool).transferFrom(recipient, address(this), positionId);

        (, uint256 maxDebt) = IPool(pool).getPosition(positionId);
        
        if (debtToRepay >= maxDebt) {
            // 全部平仓
            (collWithdrawn, debtRepaid) = _closeEntirePosition(pool, positionId);
        } else {
            // 部分平仓
            LibRouter.approve(fxUSD, poolManager, debtToRepay);
            IPoolManager(poolManager).operate(pool, positionId, -int256(collateralToWithdraw), -int256(debtToRepay));
            collWithdrawn = collateralToWithdraw;
            debtRepaid = debtToRepay;
            // 转移仓位 NFT 回用户
            IERC721(pool).transferFrom(address(this), recipient, positionId);
        }
    }

    /// @dev 将剩余抵押品兑换为 WRMB
    function _convertRemainingToWRMB(
        address collateralToken,
        uint256 flashLoanAmount,
        uint256 minWRMBOut,
        uint24 swapFee,
        address recipient
    ) internal returns (uint256 totalWRMBOut) {
        uint256 collateralBalance = IERC20(collateralToken).balanceOf(address(this));
        
        // 将剩余抵押品兑换为 WRMB
        if (collateralBalance > flashLoanAmount) {
            uint256 collateralForWRMB = collateralBalance - flashLoanAmount;
            IERC20(collateralToken).forceApprove(uniswapRouter, collateralForWRMB);
            totalWRMBOut = IUniswapV3SwapRouter(uniswapRouter).swapCollateralToWRMB(
                collateralToken,
                collateralForWRMB,
                minWRMBOut,
                recipient
            );
        }

        // 将多余的 fxUSD 兑换回 WRMB
        uint256 excessFxUSD = IERC20(fxUSD).balanceOf(address(this));
        if (excessFxUSD > 0) {
            IERC20(fxUSD).forceApprove(uniswapRouter, excessFxUSD);
            totalWRMBOut += IUniswapV3SwapRouter(uniswapRouter).swapExactInputSingle(
                fxUSD,
                wrmb,
                swapFee,
                excessFxUSD,
                0,
                recipient
            );
        }

        if (totalWRMBOut < minWRMBOut) revert ErrorInsufficientSwapOutput();
    }

    /// @dev 完全平仓
    function _closeEntirePosition(
        address pool, 
        uint256 positionId
    ) internal returns (uint256 collateralWithdrawn, uint256 debtRepaid) {
        (uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
        
        // 授权 fxUSD 用于还债
        LibRouter.approve(fxUSD, poolManager, debt);
        
        // 执行完全平仓
        IPoolManager(poolManager).operate(pool, positionId, type(int256).min, type(int256).min);
        
        return (collateral, debt);
    }

    /**********************
     * Internal Functions *
     **********************/

    /// @dev 执行开仓逻辑
    function _executeOpenPosition(
        address pool,
        uint256 positionId,
        uint256 totalCollateral,
        uint256 flashLoanAmount,
        uint256 targetDebtRatio,
        uint24 swapFee,
        address recipient
    ) internal {
        address collateralToken = IPool(pool).collateralToken();

        // 1. 转移仓位 NFT（如果是增加抵押品）
        if (positionId != 0) {
            IERC721(pool).transferFrom(recipient, address(this), positionId);
        }

        // 2. 计算债务数量（基于目标债务比率）
        // 债务 = 抵押品价值 * 债务比率
        address priceOracle = IPool(pool).priceOracle();
        (uint256 collateralPrice, , ) = IPriceOracle(priceOracle).getPrice();
        uint256 debtAmount = (totalCollateral * collateralPrice * targetDebtRatio) / (1e18 * 1e18);

        // 3. 授权并开仓
        LibRouter.approve(collateralToken, poolManager, totalCollateral);
        positionId = IPoolManager(poolManager).operate(
            pool, 
            positionId, 
            int256(totalCollateral), 
            int256(debtAmount)
        );

        // 4. 转移仓位 NFT 给用户
        IERC721(pool).transferFrom(address(this), recipient, positionId);

        // 5. 如果有闪电贷，用 fxUSD 通过 WRMB 路由兑换抵押品还款
        if (flashLoanAmount > 0) {
            _swapFxUSDToCollateralViaWRMB(collateralToken, debtAmount, flashLoanAmount, swapFee);
        }
    }

    /// @dev fxUSD 通过 WRMB 路由兑换为抵押品
    /// @param collateralToken 抵押品代币地址
    /// @param fxUSDAmount fxUSD 数量
    /// @param minCollateralOut 最小抵押品输出
    /// @param swapFee Uniswap 费率
    function _swapFxUSDToCollateralViaWRMB(
        address collateralToken,
        uint256 fxUSDAmount,
        uint256 minCollateralOut,
        uint24 swapFee
    ) internal returns (uint256) {
        // fxUSD -> WRMB
        IERC20(fxUSD).forceApprove(uniswapRouter, fxUSDAmount);
        uint256 wrmbAmount = IUniswapV3SwapRouter(uniswapRouter).swapExactInputSingle(
            fxUSD,
            wrmb,
            swapFee,
            fxUSDAmount,
            0,
            address(this)
        );

        // WRMB -> 抵押品
        IERC20(wrmb).forceApprove(uniswapRouter, wrmbAmount);
        return IUniswapV3SwapRouter(uniswapRouter).swapWRMBToCollateral(
            collateralToken,
            wrmbAmount,
            minCollateralOut,
            address(this)
        );
    }
}
