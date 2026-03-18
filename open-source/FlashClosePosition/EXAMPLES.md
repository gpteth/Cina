# Flash Close Position - 使用示例

本文档提供 Flash Close Position 合约的详细使用示例。

## 📋 目录

- [基本使用](#基本使用)
- [完全平仓](#完全平仓)
- [部分平仓](#部分平仓)
- [前端集成](#前端集成)
- [错误处理](#错误处理)

## 🚀 基本使用

### 前置准备

1. **批准 NFT 转移**
```solidity
// 用户需要先批准合约转移仓位 NFT
IERC721(pool).approve(flashClosePosition, positionId);
```

2. **准备交换目标合约**
```solidity
// 确保 SwapTarget 有足够的 fxUSD 余额
// 或者 SwapTarget 能够从其他地方获取 fxUSD
```

### 计算参数

```solidity
// 获取仓位信息
(uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);

// 计算需要的闪电贷金额
// 假设 1 抵押品 = 3000 USD，需要 debt / 3000 的抵押品
uint256 borrowAmount = (debt * 1e18) / (3000 * 1e18);
if (borrowAmount < collateral) {
    borrowAmount = collateral; // 至少借入与抵押品相等的数量
}

// 设置滑点保护（例如 1%）
uint256 minFxUSDOut = debt * 99 / 100;
```

## 💼 完全平仓

### Solidity 示例

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "./FlashClosePosition.sol";

contract ClosePositionExample {
    FlashClosePosition public flashClose;
    
    constructor(address _flashClose) {
        flashClose = FlashClosePosition(_flashClose);
    }
    
    function closeMyPosition(
        address pool,
        uint256 positionId,
        address swapTarget
    ) external {
        // 1. 获取仓位信息
        (uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
        
        // 2. 计算闪电贷金额
        uint256 borrowAmount = calculateBorrowAmount(collateral, debt);
        
        // 3. 设置滑点保护
        uint256 minFxUSDOut = debt * 99 / 100; // 1% 滑点
        
        // 4. 批准 NFT 转移
        IERC721(pool).approve(address(flashClose), positionId);
        
        // 5. 执行完全平仓
        flashClose.closePosition(
            pool,
            positionId,
            borrowAmount,
            swapTarget,
            minFxUSDOut
        );
    }
    
    function calculateBorrowAmount(
        uint256 collateral,
        uint256 debt
    ) internal pure returns (uint256) {
        // 简化计算：假设 1 抵押品 = 3000 USD
        uint256 needed = (debt * 1e18) / (3000 * 1e18);
        return needed > collateral ? needed : collateral;
    }
}
```

### JavaScript/TypeScript 示例

```typescript
import { ethers } from 'ethers';
import FlashClosePositionABI from './abis/FlashClosePosition.json';

async function closePosition(
  poolAddress: string,
  positionId: number,
  swapTargetAddress: string
) {
  // 1. 初始化合约
  const provider = new ethers.JsonRpcProvider('https://sepolia.infura.io/v3/YOUR_KEY');
  const signer = new ethers.Wallet(PRIVATE_KEY, provider);
  const flashClose = new ethers.Contract(
    FLASH_CLOSE_ADDRESS,
    FlashClosePositionABI,
    signer
  );

  // 2. 获取仓位信息
  const pool = new ethers.Contract(poolAddress, PoolABI, provider);
  const [collateral, debt] = await pool.getPosition(positionId);

  // 3. 计算参数
  const borrowAmount = calculateBorrowAmount(collateral, debt);
  const minFxUSDOut = debt.mul(99).div(100); // 1% 滑点

  // 4. 批准 NFT 转移
  const nft = new ethers.Contract(poolAddress, ERC721ABI, signer);
  await nft.approve(FLASH_CLOSE_ADDRESS, positionId);

  // 5. 执行平仓
  const tx = await flashClose.closePosition(
    poolAddress,
    positionId,
    borrowAmount,
    swapTargetAddress,
    minFxUSDOut,
    { gasLimit: 500000 }
  );

  const receipt = await tx.wait();
  console.log('Position closed!', receipt);
}

function calculateBorrowAmount(collateral: bigint, debt: bigint): bigint {
  // 假设 1 抵押品 = 3000 USD
  const needed = (debt * BigInt(1e18)) / BigInt(3000 * 1e18);
  return needed > collateral ? needed : collateral;
}
```

## 📊 部分平仓

### Solidity 示例

```solidity
function partiallyCloseMyPosition(
    address pool,
    uint256 positionId,
    uint256 collateralToWithdraw,
    uint256 debtToRepay,
    address swapTarget
) external {
    // 1. 验证参数
    (uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
    require(collateralToWithdraw <= collateral, "Insufficient collateral");
    require(debtToRepay <= debt, "Insufficient debt");
    
    // 2. 计算闪电贷金额
    uint256 borrowAmount = calculateBorrowAmount(collateralToWithdraw, debtToRepay);
    
    // 3. 设置滑点保护
    uint256 minFxUSDOut = debtToRepay * 99 / 100;
    
    // 4. 批准 NFT 转移
    IERC721(pool).approve(address(flashClose), positionId);
    
    // 5. 执行部分平仓
    flashClose.partiallyClosePosition(
        pool,
        positionId,
        collateralToWithdraw,
        debtToRepay,
        borrowAmount,
        swapTarget,
        minFxUSDOut
    );
}
```

### JavaScript/TypeScript 示例

```typescript
async function partiallyClosePosition(
  poolAddress: string,
  positionId: number,
  collateralToWithdraw: bigint,
  debtToRepay: bigint,
  swapTargetAddress: string
) {
  const flashClose = new ethers.Contract(
    FLASH_CLOSE_ADDRESS,
    FlashClosePositionABI,
    signer
  );

  // 计算参数
  const borrowAmount = calculateBorrowAmount(collateralToWithdraw, debtToRepay);
  const minFxUSDOut = debtToRepay * BigInt(99) / BigInt(100);

  // 批准 NFT
  const nft = new ethers.Contract(poolAddress, ERC721ABI, signer);
  await nft.approve(FLASH_CLOSE_ADDRESS, positionId);

  // 执行部分平仓
  const tx = await flashClose.partiallyClosePosition(
    poolAddress,
    positionId,
    collateralToWithdraw,
    debtToRepay,
    borrowAmount,
    swapTargetAddress,
    minFxUSDOut
  );

  await tx.wait();
  console.log('Position partially closed!');
}
```

## 🌐 前端集成

### React 示例

```typescript
import { useState, useEffect } from 'react';
import { useContract, useContractWrite } from 'wagmi';
import FlashClosePositionABI from './abis/FlashClosePosition.json';

function ClosePositionButton({ poolAddress, positionId }) {
  const [positionInfo, setPositionInfo] = useState(null);
  
  const { data, isLoading, write } = useContractWrite({
    address: FLASH_CLOSE_ADDRESS,
    abi: FlashClosePositionABI,
    functionName: 'closePosition',
  });

  useEffect(() => {
    // 获取仓位信息
    fetchPositionInfo();
  }, [positionId]);

  const handleClose = async () => {
    if (!positionInfo) return;

    const borrowAmount = calculateBorrowAmount(
      positionInfo.collateral,
      positionInfo.debt
    );
    const minFxUSDOut = positionInfo.debt * 99n / 100n;

    // 先批准 NFT
    await approveNFT();

    // 执行平仓
    write({
      args: [
        poolAddress,
        positionId,
        borrowAmount,
        SWAP_TARGET_ADDRESS,
        minFxUSDOut,
      ],
    });
  };

  return (
    <button onClick={handleClose} disabled={isLoading}>
      {isLoading ? 'Closing...' : 'Close Position'}
    </button>
  );
}
```

## ⚠️ 错误处理

### 常见错误和处理

```solidity
// 1. 检查仓位所有权
require(IERC721(pool).ownerOf(positionId) == msg.sender, "Not position owner");

// 2. 检查仓位状态
(uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
require(collateral > 0 || debt > 0, "Position already closed");

// 3. 检查滑点
require(actualFxUSD >= minFxUSDOut, "Slippage too high");

// 4. 检查交换目标余额
require(
    IERC20(fxUSD).balanceOf(swapTarget) >= debt,
    "Insufficient fxUSD in swap target"
);
```

### Try-Catch 处理

```solidity
try flashClose.closePosition(...) {
    // 成功处理
    emit PositionClosedSuccessfully(positionId);
} catch Error(string memory reason) {
    // 处理 require/revert 错误
    emit PositionCloseFailed(positionId, reason);
} catch (bytes memory lowLevelData) {
    // 处理其他错误
    emit PositionCloseFailedWithData(positionId, lowLevelData);
}
```

## 📝 完整示例脚本

查看 `scripts/ClosePositionExample.sol` 获取完整的可运行示例。

## 🔗 相关资源

- [合约文档](./README.md)
- [API 参考](./API.md)
- [安全最佳实践](./SECURITY.md)


