# Fx Protocol 代码示例

本文件包含生产级别的 TypeScript/JavaScript 代码示例，展示如何与 Fx Protocol 交互。

## 目录

- [基础设置](#基础设置)
- [Mint FxUSD](#mint-fxusd)
- [Redeem FxUSD](#redeem-fxusd)
- [Deposit 抵押品](#deposit-抵押品)
- [Borrow FxUSD](#borrow-fxusd)
- [Liquidate 位置](#liquidate-位置)
- [完整集成示例](#完整集成示例)

---

## 基础设置

### 初始化合约和提供者

```typescript
import { ethers } from 'ethers';
import config from './frontend-config.json';
import { ContractService } from './services/ContractService';

// 初始化合约服务
const contractService = new ContractService();

// 连接浏览器钱包
async function connectWallet() {
  try {
    if (!window.ethereum) {
      throw new Error('MetaMask 未安装');
    }

    await contractService.initializeBrowserSigner();
    const address = await contractService.getUserAddress();
    
    console.log('已连接到:', address);
    return address;
  } catch (error) {
    console.error('连接失败:', error);
    throw error;
  }
}

// 获取合约实例
function getContracts() {
  return {
    fxUSD: contractService.getFxUSDContract(),
    poolManager: contractService.getPoolManagerContract(),
    wstETHPool: contractService.getPoolContract('WstETHPool'),
    mockUSDC: contractService.getContract('MockUSDC'),
    mockWstETH: contractService.getContract('MockWstETH'),
  };
}
```

---

## Mint FxUSD

### 完整的 Mint 示例

```typescript
import { ethers } from 'ethers';
import { parseAmount, calculateMinOutput, getUserFriendlyError } from './UTILITIES';

/**
 * Mint FxUSD 的完整工作流
 * 
 * @param collateralToken - 抵押品代币地址
 * @param collateralAmount - 抵押品数量（人类可读格式）
 * @param expectedFxUSD - 预期的 FxUSD 输出（人类可读格式）
 * @param slippagePercent - 滑点百分比（默认 0.5%）
 * @returns 交易收据
 */
async function mintFxUSD(
  collateralToken: string,
  collateralAmount: string,
  expectedFxUSD: string,
  slippagePercent: number = 0.5
) {
  try {
    const { fxUSD, mockUSDC } = getContracts();
    const userAddress = await contractService.getUserAddress();

    // 步骤 1: 解析金额
    const parsedCollateral = parseAmount(collateralAmount, 6); // USDC 是 6 位小数
    const parsedExpectedFxUSD = parseAmount(expectedFxUSD, 18);
    const minFxUSDOut = calculateMinOutput(parsedExpectedFxUSD, slippagePercent);

    console.log('=== Mint FxUSD ===');
    console.log('抵押品数量:', collateralAmount);
    console.log('预期 FxUSD:', expectedFxUSD);
    console.log('最小输出:', ethers.formatUnits(minFxUSDOut, 18));

    // 步骤 2: 批准抵押品代币
    console.log('\n步骤 1: 批准抵押品代币...');
    const allowance = await mockUSDC.allowance(userAddress, fxUSD.target);
    
    if (allowance < parsedCollateral) {
      const approveTx = await mockUSDC.approve(
        fxUSD.target,
        parsedCollateral
      );
      const approveReceipt = await approveTx.wait();
      console.log('✓ 批准成功:', approveReceipt?.hash);
    } else {
      console.log('✓ 已有足够的批准额度');
    }

    // 步骤 3: 估算 Gas
    console.log('\n步骤 2: 估算 Gas...');
    const gasEstimate = await fxUSD.mint.estimateGas(
      userAddress,
      minFxUSDOut
    );
    console.log('✓ 估算 Gas:', gasEstimate.toString());

    // 步骤 4: 执行 Mint
    console.log('\n步骤 3: 执行 Mint...');
    const mintTx = await fxUSD.mint(
      userAddress,
      minFxUSDOut,
      {
        gasLimit: gasEstimate * 120n / 100n // 增加 20% 缓冲
      }
    );

    console.log('交易已提交:', mintTx.hash);
    const receipt = await mintTx.wait();
    console.log('✓ Mint 成功:', receipt?.hash);

    // 步骤 5: 验证结果
    console.log('\n步骤 4: 验证结果...');
    const newBalance = await fxUSD.balanceOf(userAddress);
    console.log('✓ 新 FxUSD 余额:', ethers.formatUnits(newBalance, 18));

    return receipt;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error('❌ Mint 失败:', friendlyError);
    throw error;
  }
}

// 使用示例
async function exampleMint() {
  await connectWallet();
  
  const receipt = await mintFxUSD(
    config.contracts.MockUSDC.address,
    '100',      // 100 USDC
    '100',      // 预期 100 FxUSD
    0.5         // 0.5% 滑点
  );
  
  console.log('Mint 完成！交易哈希:', receipt?.hash);
}
```

---

## Redeem FxUSD

### 完整的 Redeem 示例

```typescript
/**
 * Redeem FxUSD 的完整工作流
 * 
 * @param baseToken - 基础代币地址
 * @param fxUSDAmount - FxUSD 数量（人类可读格式）
 * @param expectedCollateral - 预期的抵押品输出（人类可读格式）
 * @param slippagePercent - 滑点百分比（默认 1%）
 * @returns 交易收据
 */
async function redeemFxUSD(
  baseToken: string,
  fxUSDAmount: string,
  expectedCollateral: string,
  slippagePercent: number = 1.0
) {
  try {
    const { fxUSD, mockUSDC } = getContracts();
    const userAddress = await contractService.getUserAddress();

    // 步骤 1: 解析金额
    const parsedFxUSD = parseAmount(fxUSDAmount, 18);
    const parsedExpectedCollateral = parseAmount(expectedCollateral, 6);
    const minCollateralOut = calculateMinOutput(parsedExpectedCollateral, slippagePercent);

    console.log('=== Redeem FxUSD ===');
    console.log('FxUSD 数量:', fxUSDAmount);
    console.log('预期抵押品:', expectedCollateral);
    console.log('最小输出:', ethers.formatUnits(minCollateralOut, 6));

    // 步骤 2: 批准 FxUSD
    console.log('\n步骤 1: 批准 FxUSD...');
    const allowance = await fxUSD.allowance(userAddress, fxUSD.target);
    
    if (allowance < parsedFxUSD) {
      const approveTx = await fxUSD.approve(
        fxUSD.target,
        parsedFxUSD
      );
      await approveTx.wait();
      console.log('✓ 批准成功');
    }

    // 步骤 3: 估算 Gas
    console.log('\n步骤 2: 估算 Gas...');
    const gasEstimate = await fxUSD.redeem.estimateGas(
      baseToken,
      parsedFxUSD,
      userAddress,
      minCollateralOut
    );
    console.log('✓ 估算 Gas:', gasEstimate.toString());

    // 步骤 4: 执行 Redeem
    console.log('\n步骤 3: 执行 Redeem...');
    const redeemTx = await fxUSD.redeem(
      baseToken,
      parsedFxUSD,
      userAddress,
      minCollateralOut,
      {
        gasLimit: gasEstimate * 120n / 100n
      }
    );

    console.log('交易已提交:', redeemTx.hash);
    const receipt = await redeemTx.wait();
    console.log('✓ Redeem 成功:', receipt?.hash);

    // 步骤 5: 验证结果
    console.log('\n步骤 4: 验证结果...');
    const fxUSDBalance = await fxUSD.balanceOf(userAddress);
    const collateralBalance = await mockUSDC.balanceOf(userAddress);
    
    console.log('✓ 新 FxUSD 余额:', ethers.formatUnits(fxUSDBalance, 18));
    console.log('✓ 新抵押品余额:', ethers.formatUnits(collateralBalance, 6));

    return receipt;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error('❌ Redeem 失败:', friendlyError);
    throw error;
  }
}

// 使用示例
async function exampleRedeem() {
  await connectWallet();
  
  const receipt = await redeemFxUSD(
    config.contracts.MockUSDC.address,
    '100',      // 100 FxUSD
    '100',      // 预期 100 USDC
    1.0         // 1% 滑点
  );
  
  console.log('Redeem 完成！');
}
```

---

## Deposit 抵押品

### 完整的 Deposit 示例

```typescript
/**
 * Deposit 抵押品的完整工作流
 * 
 * @param collateralAmount - 抵押品数量（人类可读格式）
 * @param expectedShares - 预期的池份额（人类可读格式）
 * @param slippagePercent - 滑点百分比（默认 0.5%）
 * @returns 交易收据
 */
async function depositCollateral(
  collateralAmount: string,
  expectedShares: string,
  slippagePercent: number = 0.5
) {
  try {
    const { wstETHPool, mockWstETH } = getContracts();
    const userAddress = await contractService.getUserAddress();

    // 步骤 1: 解析金额
    const parsedCollateral = parseAmount(collateralAmount, 18);
    const parsedExpectedShares = parseAmount(expectedShares, 18);
    const minSharesOut = calculateMinOutput(parsedExpectedShares, slippagePercent);

    console.log('=== Deposit 抵押品 ===');
    console.log('抵押品数量:', collateralAmount);
    console.log('预期池份额:', expectedShares);
    console.log('最小份额:', ethers.formatUnits(minSharesOut, 18));

    // 步骤 2: 批准抵押品
    console.log('\n步骤 1: 批准抵押品...');
    const approveTx = await mockWstETH.approve(
      wstETHPool.target,
      parsedCollateral
    );
    await approveTx.wait();
    console.log('✓ 批准成功');

    // 步骤 3: 预览结果
    console.log('\n步骤 2: 预览结果...');
    const previewShares = await wstETHPool.previewDeposit(
      mockWstETH.target,
      parsedCollateral
    );
    console.log('✓ 预期获得:', ethers.formatUnits(previewShares, 18), '份额');

    // 步骤 4: 估算 Gas
    console.log('\n步骤 3: 估算 Gas...');
    const gasEstimate = await wstETHPool.deposit.estimateGas(
      userAddress,
      mockWstETH.target,
      parsedCollateral,
      minSharesOut
    );
    console.log('✓ 估算 Gas:', gasEstimate.toString());

    // 步骤 5: 执行 Deposit
    console.log('\n步骤 4: 执行 Deposit...');
    const depositTx = await wstETHPool.deposit(
      userAddress,
      mockWstETH.target,
      parsedCollateral,
      minSharesOut,
      {
        gasLimit: gasEstimate * 120n / 100n
      }
    );

    console.log('交易已提交:', depositTx.hash);
    const receipt = await depositTx.wait();
    console.log('✓ Deposit 成功:', receipt?.hash);

    // 步骤 6: 验证结果
    console.log('\n步骤 5: 验证结果...');
    const poolBalance = await wstETHPool.balanceOf(userAddress);
    console.log('✓ 池份额余额:', ethers.formatUnits(poolBalance, 18));

    return receipt;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error('❌ Deposit 失败:', friendlyError);
    throw error;
  }
}

// 使用示例
async function exampleDeposit() {
  await connectWallet();
  
  const receipt = await depositCollateral(
    '10',       // 10 wstETH
    '10',       // 预期 10 份额
    0.5         // 0.5% 滑点
  );
  
  console.log('Deposit 完成！');
}
```

---

## Borrow FxUSD

### 完整的 Borrow 示例

```typescript
/**
 * Borrow FxUSD 的完整工作流
 * 
 * @param collateralAmount - 抵押品数量（人类可读格式）
 * @param borrowAmount - 借入数量（人类可读格式）
 * @returns 交易收据
 */
async function borrowFxUSD(
  collateralAmount: string,
  borrowAmount: string
) {
  try {
    const { poolManager, wstETHPool, mockWstETH } = getContracts();
    const userAddress = await contractService.getUserAddress();

    // 步骤 1: 解析金额
    const parsedCollateral = parseAmount(collateralAmount, 18);
    const parsedBorrow = parseAmount(borrowAmount, 18);

    console.log('=== Borrow FxUSD ===');
    console.log('抵押品数量:', collateralAmount);
    console.log('借入数量:', borrowAmount);

    // 步骤 2: 验证抵押品比率
    console.log('\n步骤 1: 验证抵押品比率...');
    const collateralValue = parsedCollateral; // 假设 1:1 价格
    const debtValue = parsedBorrow;
    const ratio = (collateralValue * 100n) / debtValue;
    
    console.log('抵押品比率:', ethers.formatUnits(ratio, 0), '%');
    
    if (ratio < 150n) {
      throw new Error('抵押品不足，需要至少 150% 的比率');
    }
    console.log('✓ 抵押品比率满足要求');

    // 步骤 3: 批准抵押品
    console.log('\n步骤 2: 批准抵押品...');
    const approveTx = await mockWstETH.approve(
      wstETHPool.target,
      parsedCollateral
    );
    await approveTx.wait();
    console.log('✓ 批准成功');

    // 步骤 4: 估算 Gas
    console.log('\n步骤 3: 估算 Gas...');
    const gasEstimate = await poolManager.operate.estimateGas(
      wstETHPool.target,
      0, // 新位置
      parsedCollateral,
      parsedBorrow
    );
    console.log('✓ 估算 Gas:', gasEstimate.toString());

    // 步骤 5: 执行 Borrow
    console.log('\n步骤 4: 执行 Borrow...');
    const borrowTx = await poolManager.operate(
      wstETHPool.target,
      0,
      parsedCollateral,
      parsedBorrow,
      {
        gasLimit: gasEstimate * 120n / 100n
      }
    );

    console.log('交易已提交:', borrowTx.hash);
    const receipt = await borrowTx.wait();
    console.log('✓ Borrow 成功:', receipt?.hash);

    // 步骤 6: 验证结果
    console.log('\n步骤 5: 验证结果...');
    const position = await wstETHPool.getPosition(0);
    console.log('✓ 位置抵押品:', ethers.formatUnits(position.rawColls, 18));
    console.log('✓ 位置债务:', ethers.formatUnits(position.rawDebts, 18));

    return receipt;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error('❌ Borrow 失败:', friendlyError);
    throw error;
  }
}

// 使用示例
async function exampleBorrow() {
  await connectWallet();
  
  const receipt = await borrowFxUSD(
    '150',      // 150 wstETH 抵押品
    '100'       // 借入 100 FxUSD
  );
  
  console.log('Borrow 完成！');
}
```

---

## Liquidate 位置

### 完整的 Liquidate 示例

```typescript
/**
 * Liquidate 位置的完整工作流
 * 
 * @param positionId - 要清算的位置 ID
 * @param maxFxUSD - 最大 FxUSD 支付
 * @returns 交易收据
 */
async function liquidatePosition(
  positionId: number,
  maxFxUSD: string
) {
  try {
    const { poolManager, wstETHPool, fxUSD } = getContracts();
    const userAddress = await contractService.getUserAddress();

    // 步骤 1: 解析金额
    const parsedMaxFxUSD = parseAmount(maxFxUSD, 18);

    console.log('=== Liquidate 位置 ===');
    console.log('位置 ID:', positionId);
    console.log('最大 FxUSD:', maxFxUSD);

    // 步骤 2: 检查位置状态
    console.log('\n步骤 1: 检查位置状态...');
    const position = await wstETHPool.getPosition(positionId);
    const debtRatio = await wstETHPool.getPositionDebtRatio(positionId);
    
    console.log('位置抵押品:', ethers.formatUnits(position.rawColls, 18));
    console.log('位置债务:', ethers.formatUnits(position.rawDebts, 18));
    console.log('债务比率:', ethers.formatUnits(debtRatio, 18), '%');

    if (debtRatio <= 100n) {
      throw new Error('位置不可清算（债务比率 <= 100%）');
    }
    console.log('✓ 位置可被清算');

    // 步骤 3: 批准 FxUSD
    console.log('\n步骤 2: 批准 FxUSD...');
    const approveTx = await fxUSD.approve(
      poolManager.target,
      parsedMaxFxUSD
    );
    await approveTx.wait();
    console.log('✓ 批准成功');

    // 步骤 4: 估算 Gas
    console.log('\n步骤 3: 估算 Gas...');
    const gasEstimate = await poolManager.liquidate.estimateGas(
      wstETHPool.target,
      userAddress,
      parsedMaxFxUSD,
      0 // maxStable
    );
    console.log('✓ 估算 Gas:', gasEstimate.toString());

    // 步骤 5: 执行清算
    console.log('\n步骤 4: 执行清算...');
    const liquidateTx = await poolManager.liquidate(
      wstETHPool.target,
      userAddress,
      parsedMaxFxUSD,
      0,
      {
        gasLimit: gasEstimate * 120n / 100n
      }
    );

    console.log('交易已提交:', liquidateTx.hash);
    const receipt = await liquidateTx.wait();
    console.log('✓ 清算成功:', receipt?.hash);

    // 步骤 6: 验证结果
    console.log('\n步骤 5: 验证结果...');
    const collateralBalance = await wstETHPool.balanceOf(userAddress);
    console.log('✓ 获得的抵押品:', ethers.formatUnits(collateralBalance, 18));

    return receipt;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error('❌ 清算失败:', friendlyError);
    throw error;
  }
}

// 使用示例
async function exampleLiquidate() {
  await connectWallet();
  
  const receipt = await liquidatePosition(
    0,          // 位置 ID
    '100'       // 最大 100 FxUSD
  );
  
  console.log('清算完成！');
}
```

---

## 完整集成示例

### React 组件示例

```typescript
import React, { useState, useEffect } from 'react';
import { ethers } from 'ethers';
import { formatAmount, getUserFriendlyError } from './UTILITIES';

interface FxProtocolDashboard {
  userAddress: string | null;
  fxUSDBalance: string;
  collateralBalance: string;
  isLoading: boolean;
  error: string | null;
}

export function FxProtocolDashboard() {
  const [state, setState] = useState<FxProtocolDashboard>({
    userAddress: null,
    fxUSDBalance: '0',
    collateralBalance: '0',
    isLoading: false,
    error: null,
  });

  // 连接钱包
  const handleConnect = async () => {
    try {
      setState(prev => ({ ...prev, isLoading: true, error: null }));
      
      const address = await connectWallet();
      const { fxUSD, mockUSDC } = getContracts();

      // 获取余额
      const fxUSDBalance = await fxUSD.balanceOf(address);
      const collateralBalance = await mockUSDC.balanceOf(address);

      setState(prev => ({
        ...prev,
        userAddress: address,
        fxUSDBalance: formatAmount(fxUSDBalance, 18),
        collateralBalance: formatAmount(collateralBalance, 6),
        isLoading: false,
      }));
    } catch (error) {
      const friendlyError = getUserFriendlyError(error);
      setState(prev => ({
        ...prev,
        error: friendlyError,
        isLoading: false,
      }));
    }
  };

  // 刷新余额
  const handleRefresh = async () => {
    if (!state.userAddress) return;

    try {
      setState(prev => ({ ...prev, isLoading: true }));
      
      const { fxUSD, mockUSDC } = getContracts();
      const fxUSDBalance = await fxUSD.balanceOf(state.userAddress);
      const collateralBalance = await mockUSDC.balanceOf(state.userAddress);

      setState(prev => ({
        ...prev,
        fxUSDBalance: formatAmount(fxUSDBalance, 18),
        collateralBalance: formatAmount(collateralBalance, 6),
        isLoading: false,
      }));
    } catch (error) {
      const friendlyError = getUserFriendlyError(error);
      setState(prev => ({
        ...prev,
        error: friendlyError,
        isLoading: false,
      }));
    }
  };

  // Mint FxUSD
  const handleMint = async (amount: string) => {
    try {
      setState(prev => ({ ...prev, isLoading: true, error: null }));
      
      await mintFxUSD(
        config.contracts.MockUSDC.address,
        amount,
        amount,
        0.5
      );

      // 刷新余额
      await handleRefresh();
    } catch (error) {
      const friendlyError = getUserFriendlyError(error);
      setState(prev => ({
        ...prev,
        error: friendlyError,
        isLoading: false,
      }));
    }
  };

  return (
    <div className="dashboard">
      <h1>Fx Protocol 仪表板</h1>

      {state.error && (
        <div className="error-message">
          {state.error}
        </div>
      )}

      {!state.userAddress ? (
        <button onClick={handleConnect} disabled={state.isLoading}>
          {state.isLoading ? '连接中...' : '连接钱包'}
        </button>
      ) : (
        <div className="dashboard-content">
          <div className="user-info">
            <p>地址: {state.userAddress.slice(0, 6)}...{state.userAddress.slice(-4)}</p>
          </div>

          <div className="balances">
            <div className="balance-card">
              <h3>FxUSD 余额</h3>
              <p>{state.fxUSDBalance}</p>
            </div>

            <div className="balance-card">
              <h3>抵押品余额</h3>
              <p>{state.collateralBalance}</p>
            </div>
          </div>

          <div className="actions">
            <button onClick={() => handleMint('100')} disabled={state.isLoading}>
              Mint 100 FxUSD
            </button>
            <button onClick={handleRefresh} disabled={state.isLoading}>
              刷新余额
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
```

---

## 错误处理最佳实践

```typescript
/**
 * 安全的交易执行包装器
 */
async function executeTransaction<T>(
  operation: () => Promise<T>,
  operationName: string,
  onSuccess?: (result: T) => void,
  onError?: (error: Error) => void
): Promise<T | null> {
  try {
    console.log(`开始执行: ${operationName}`);
    const result = await operation();
    console.log(`✓ ${operationName} 成功`);
    
    if (onSuccess) {
      onSuccess(result);
    }
    
    return result;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error(`❌ ${operationName} 失败:`, friendlyError);
    
    if (onError) {
      onError(new Error(friendlyError));
    }
    
    return null;
  }
}

// 使用示例
const result = await executeTransaction(
  () => mintFxUSD(
    config.contracts.MockUSDC.address,
    '100',
    '100',
    0.5
  ),
  'Mint FxUSD',
  (receipt) => {
    console.log('交易已确认:', receipt?.hash);
  },
  (error) => {
    console.error('用户友好的错误:', error.message);
  }
);
```

---

**需要更多帮助？** 查看 [工作流指南](./WORKFLOWS.md) 或 [错误处理](./ERROR_HANDLING.md)
