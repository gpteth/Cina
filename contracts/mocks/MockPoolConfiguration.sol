// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract MockPoolConfiguration {
    function lock(address, bytes4) external {}

    function getPoolFeeRatio(address, address) external view returns (uint256, uint256, uint256, uint256) {
        return (0, 0, 0, 0);
    }

    function isStableRepayAllowed() external view returns (bool) {
        return true;
    }

    function isBorrowAllowed() external view returns (bool) {
        return true;
    }

    function isRedeemAllowed() external view returns (bool) {
        return true;
    }

    function getLongPoolFundingRatio(address) external view returns (uint256) {
        return 0;
    }

    function checkpoint(address) external {}
}

