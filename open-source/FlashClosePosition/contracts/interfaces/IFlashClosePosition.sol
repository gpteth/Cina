// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/**
 * @title IFlashClosePosition
 * @notice 闪电贷平仓接口
 */
interface IFlashClosePosition {
    /**
     * @notice 完全平仓
     * @param pool 资金池地址
     * @param positionId 仓位 ID
     * @param borrowAmount 闪电贷借入的抵押品数量
     * @param swapTarget 交换目标合约地址
     * @param minFxUSDOut 最小 fxUSD 输出数量
     */
    function closePosition(
        address pool,
        uint256 positionId,
        uint256 borrowAmount,
        address swapTarget,
        uint256 minFxUSDOut
    ) external;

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
    ) external;
}


