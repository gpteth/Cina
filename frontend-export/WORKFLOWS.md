# Fx Protocol 操作工作流指南

本指南提供了 Fx Protocol 中常见操作的详细步骤说明。

## 目录

- [Mint 工作流](#mint-工作流)
- [Redeem 工作流](#redeem-工作流)
- [Deposit 工作流](#deposit-工作流)
- [Borrow 工作流](#borrow-工作流)
- [Liquidate 工作流](#liquidate-工作流)
- [多操作工作流](#多操作工作流)

---

## Mint 工作流

### 概述
Mint 操作允许用户通过存入抵押品来创建新的 FxUSD 代币。

### 前置条件
- 用户拥有抵押品代币（如 wstETH、USDC）
- 用户有足够的 ETH 支付 gas 费用
- 用户已连接到 Sepolia 测试网

### 步骤 1：批准抵押品代币

**参数说明：**
- `spender`: FxUSD 合约地址
- `amount`: 要批准的金额（需要转换为合约单位）

**代码示例：**
```typescript
import { ethers } from 'ethers';
import { parseAmount } from './UTILITIES';

const collateralToken = new ethers.Contract(
  mockUSDCAddress,
  ['function approve(address spender, uint256 amount) returns (bool)'],
  signer
);

const approveTx = await collateralToken.approve(
  fxUSDAddress,
  parseAmount('1000', 6) // 1000 USDC，6 位小数
);

const receipt = await approveTx.wait();
console.log('批准成功:', receipt?.hash);
```

**预期结果：**
- 交易成功提交
- 用户可以向 FxUSD 合约花费指定金额的代币

### 步骤 2：计算 Mint 参数

**参数说明：**
- `collateralAmount`: 要存入的抵押品数量
- `minFxUSDOut`: 最小接受的 FxUSD 输出（用于滑点保护）
- `receiver`: 接收 FxUSD 的地址

**代码示例：**
```typescript
import { calculateMinOutput, parseAmount } from './UTILITIES';

const collateralAmount = parseAmount('100', 6); // 100 USDC
const expectedFxUSD = parseAmount('100', 18); // 预期 100 FxUSD

// 计算最小输出（0.5% 滑点）
const minFxUSDOut = calculateMinOutput(expectedFxUSD, 0.5);

console.log('抵押品数量:', collateralAmount.toString());
console.log('最小 FxUSD 输出:', minFxUSDOut.toString());
```

### 步骤 3：执行 Mint 交易

**参数说明：**
- `to`: 接收者地址
- `amount`: FxUSD 数量

**代码示例：**
```typescript
try {
  // 估算 gas
  const gasEstimate = await fxUSD.mint.estimateGas(
    userAddress,
    minFxUSDOut
  );
  console.log('估算 Gas:', gasEstimate.toString());

  // 执行 Mint
  const mintTx = await fxUSD.mint(
    userAddress,
    minFxUSDOut,
    {
      gasLimit: gasEstimate * 120n / 100n // 增加 20% 缓冲
    }
  );

  const receipt = await mintTx.wait();
  console.log('Mint 成功:', receipt?.hash);
  
  return receipt;
} catch (error) {
  console.error('Mint 失败:', error);
  throw error;
}
```

### 步骤 4：验证结果

**验证项：**
- FxUSD 余额增加
- 抵押品余额减少
- 交易已确认

**代码示例：**
```typescript
// 检查 FxUSD 余额
const fxUSDBalance = await fxUSD.balanceOf(userAddress);
console.log('FxUSD 余额:', ethers.formatUnits(fxUSDBalance, 18));

// 检查抵押品余额
const collateralBalance = await collateralToken.balanceOf(userAddress);
console.log('抵押品余额:', ethers.formatUnits(collateralBalance, 6));
```

### 常见错误

| 错误 | 原因 | 解决方案 |
|------|------|--------|
| `ErrorExceedMintCap` | 超过 Mint 上限 | 减少 Mint 数量 |
| `ErrorInsufficientOutput` | 输出少于最小值 | 增加 `minFxUSDOut` 或重试 |
| `ErrorUnderCollateral` | 抵押品不足 | 增加抵押品数量 |
| `insufficient allowance` | 未批准足够的代币 | 重新批准代币 |

---

## Redeem 工作流

### 概述
Redeem 操作允许用户销毁 FxUSD 代币来提取抵押品。

### 前置条件
- 用户拥有 FxUSD 代币
- 用户有足够的 ETH 支付 gas 费用
- 选定的抵押品池有足够的流动性

### 步骤 1：批准 FxUSD 代币

**代码示例：**
```typescript
const approveTx = await fxUSD.approve(
  poolManagerAddress,
  parseAmount('100', 18) // 100 FxUSD
);

await approveTx.wait();
console.log('FxUSD 批准成功');
```

### 步骤 2：计算 Redeem 参数

**参数说明：**
- `baseToken`: 要提取的抵押品代币地址
- `amountIn`: 要销毁的 FxUSD 数量
- `minOut`: 最小接受的抵押品输出

**代码示例：**
```typescript
const fxUSDAmount = parseAmount('100', 18);
const expectedCollateral = parseAmount('100', 6);

// 计算最小输出（考虑费用）
const minCollateralOut = calculateMinOutput(expectedCollateral, 1.0); // 1% 滑点

console.log('FxUSD 数量:', fxUSDAmount.toString());
console.log('最小抵押品输出:', minCollateralOut.toString());
```

### 步骤 3：执行 Redeem 交易

**代码示例：**
```typescript
try {
  const gasEstimate = await fxUSD.redeem.estimateGas(
    mockUSDCAddress,
    fxUSDAmount,
    userAddress,
    minCollateralOut
  );

  const redeemTx = await fxUSD.redeem(
    mockUSDCAddress,
    fxUSDAmount,
    userAddress,
    minCollateralOut,
    {
      gasLimit: gasEstimate * 120n / 100n
    }
  );

  const receipt = await redeemTx.wait();
  console.log('Redeem 成功:', receipt?.hash);
  
  return receipt;
} catch (error) {
  console.error('Redeem 失败:', error);
  throw error;
}
```

### 步骤 4：验证结果

**代码示例：**
```typescript
// 检查 FxUSD 余额（应该减少）
const fxUSDBalance = await fxUSD.balanceOf(userAddress);
console.log('新 FxUSD 余额:', ethers.formatUnits(fxUSDBalance, 18));

// 检查抵押品余额（应该增加）
const collateralBalance = await collateralToken.balanceOf(userAddress);
console.log('新抵押品余额:', ethers.formatUnits(collateralBalance, 6));
```

### 费用计算

Redeem 操作可能产生以下费用：
- **即时赎回费**: 0.5% - 1.0%（取决于池的状态）
- **Gas 费**: 根据网络拥堵情况变化

---

## Deposit 工作流

### 概述
Deposit 操作允许用户向池中存入抵押品以获得池份额。

### 前置条件
- 用户拥有抵押品代币
- 用户有足够的 ETH 支付 gas 费用
- 池已初始化

### 步骤 1：批准抵押品代币

**代码示例：**
```typescript
const approveTx = await collateralToken.approve(
  poolAddress,
  parseAmount('1000', 18)
);

await approveTx.wait();
console.log('抵押品批准成功');
```

### 步骤 2：预览 Deposit 结果

**代码示例：**
```typescript
const collateralAmount = parseAmount('100', 18);

// 预览将获得的池份额
const sharesOut = await pool.previewDeposit(
  collateralTokenAddress,
  collateralAmount
);

console.log('预期池份额:', ethers.formatUnits(sharesOut, 18));
```

### 步骤 3：执行 Deposit 交易

**参数说明：**
- `receiver`: 接收池份额的地址
- `tokenIn`: 存入的代币地址
- `amountTokenToDeposit`: 存入的代币数量
- `minSharesOut`: 最小接受的池份额

**代码示例：**
```typescript
const minSharesOut = calculateMinOutput(sharesOut, 0.5);

try {
  const gasEstimate = await pool.deposit.estimateGas(
    userAddress,
    collateralTokenAddress,
    collateralAmount,
    minSharesOut
  );

  const depositTx = await pool.deposit(
    userAddress,
    collateralTokenAddress,
    collateralAmount,
    minSharesOut,
    {
      gasLimit: gasEstimate * 120n / 100n
    }
  );

  const receipt = await depositTx.wait();
  console.log('Deposit 成功:', receipt?.hash);
  
  return receipt;
} catch (error) {
  console.error('Deposit 失败:', error);
  throw error;
}
```

### 步骤 4：验证结果

**代码示例：**
```typescript
// 检查池份额余额
const poolBalance = await pool.balanceOf(userAddress);
console.log('池份额余额:', ethers.formatUnits(poolBalance, 18));

// 检查抵押品余额
const collateralBalance = await collateralToken.balanceOf(userAddress);
console.log('抵押品余额:', ethers.formatUnits(collateralBalance, 18));
```

---

## Borrow 工作流

### 概述
Borrow 操作允许用户在存入抵押品后借入 FxUSD。

### 前置条件
- 用户已存入抵押品
- 用户有足够的 ETH 支付 gas 费用
- 抵押品比率满足最低要求

### 步骤 1：检查抵押品比率

**代码示例：**
```typescript
import { isValidCollateralRatio } from './UTILITIES';

const collateralValue = parseAmount('150', 18); // $150
const debtValue = parseAmount('100', 18); // $100 债务
const minRatio = 150n; // 150%

if (isValidCollateralRatio(collateralValue, debtValue, minRatio)) {
  console.log('抵押品比率满足要求');
} else {
  console.log('抵押品不足');
}
```

### 步骤 2：计算 Borrow 参数

**参数说明：**
- `pool`: 池合约地址
- `positionId`: 位置 ID（如果是新位置则为 0）
- `newColl`: 新的抵押品数量
- `newDebt`: 新的债务数量

**代码示例：**
```typescript
const collateralAmount = parseAmount('150', 18);
const borrowAmount = parseAmount('100', 18);

console.log('抵押品数量:', ethers.formatUnits(collateralAmount, 18));
console.log('借入数量:', ethers.formatUnits(borrowAmount, 18));
```

### 步骤 3：执行 Borrow 交易

**代码示例：**
```typescript
try {
  const gasEstimate = await poolManager.operate.estimateGas(
    poolAddress,
    0, // 新位置
    collateralAmount,
    borrowAmount
  );

  const borrowTx = await poolManager.operate(
    poolAddress,
    0,
    collateralAmount,
    borrowAmount,
    {
      gasLimit: gasEstimate * 120n / 100n
    }
  );

  const receipt = await borrowTx.wait();
  console.log('Borrow 成功:', receipt?.hash);
  
  return receipt;
} catch (error) {
  console.error('Borrow 失败:', error);
  throw error;
}
```

### 步骤 4：验证结果

**代码示例：**
```typescript
// 检查位置信息
const position = await pool.getPosition(positionId);
console.log('抵押品:', ethers.formatUnits(position.rawColls, 18));
console.log('债务:', ethers.formatUnits(position.rawDebts, 18));

// 检查 FxUSD 余额
const fxUSDBalance = await fxUSD.balanceOf(userAddress);
console.log('FxUSD 余额:', ethers.formatUnits(fxUSDBalance, 18));
```

### 抵押品比率要求

| 操作 | 最小比率 | 说明 |
|------|--------|------|
| Borrow | 150% | 借入时需要 150% 的抵押品覆盖 |
| Liquidation | 100% | 低于 100% 时可被清算 |
| Safe | 200%+ | 安全的抵押品比率 |

---

## Liquidate 工作流

### 概述
Liquidate 操作允许清算人清算抵押品不足的位置。

### 前置条件
- 存在抵押品不足的位置
- 清算人有足够的 FxUSD 或稳定币
- 清算人有足够的 ETH 支付 gas 费用

### 步骤 1：识别可清算位置

**代码示例：**
```typescript
// 检查位置的债务比率
const position = await pool.getPosition(positionId);
const debtRatio = await pool.getPositionDebtRatio(positionId);

console.log('债务比率:', ethers.formatUnits(debtRatio, 18));

// 如果债务比率 > 100%，则可被清算
if (debtRatio > parseAmount('100', 18)) {
  console.log('位置可被清算');
}
```

### 步骤 2：批准清算代币

**代码示例：**
```typescript
// 批准 FxUSD
const approveTx = await fxUSD.approve(
  poolManagerAddress,
  parseAmount('100', 18)
);

await approveTx.wait();
console.log('FxUSD 批准成功');
```

### 步骤 3：执行清算交易

**参数说明：**
- `pool`: 池地址
- `receiver`: 接收清算奖励的地址
- `maxFxUSD`: 最大 FxUSD 支付
- `maxStable`: 最大稳定币支付

**代码示例：**
```typescript
try {
  const gasEstimate = await poolManager.liquidate.estimateGas(
    poolAddress,
    userAddress,
    parseAmount('100', 18), // maxFxUSD
    parseAmount('0', 6)      // maxStable
  );

  const liquidateTx = await poolManager.liquidate(
    poolAddress,
    userAddress,
    parseAmount('100', 18),
    parseAmount('0', 6),
    {
      gasLimit: gasEstimate * 120n / 100n
    }
  );

  const receipt = await liquidateTx.wait();
  console.log('清算成功:', receipt?.hash);
  
  return receipt;
} catch (error) {
  console.error('清算失败:', error);
  throw error;
}
```

### 步骤 4：验证清算结果

**代码示例：**
```typescript
// 检查清算奖励
const collateralBalance = await collateralToken.balanceOf(userAddress);
console.log('获得的抵押品:', ethers.formatUnits(collateralBalance, 18));

// 验证位置已关闭
try {
  const position = await pool.getPosition(positionId);
  console.log('位置仍存在:', position);
} catch {
  console.log('位置已关闭');
}
```

### 清算奖励

清算人获得的奖励包括：
- **抵押品**: 被清算位置的全部抵押品
- **清算奖励**: 额外的奖励（通常为 5-10%）

---

## 多操作工作流

### 场景 1：Deposit 然后 Borrow

**目标**: 用户想要存入抵押品并立即借入 FxUSD

**步骤**:
```typescript
async function depositAndBorrow(
  collateralAmount: bigint,
  borrowAmount: bigint
) {
  try {
    // 步骤 1: 批准抵押品
    await approveToken(collateralTokenAddress, poolAddress, collateralAmount);

    // 步骤 2: Deposit
    const depositReceipt = await pool.deposit(
      userAddress,
      collateralTokenAddress,
      collateralAmount,
      0 // minSharesOut
    );
    await depositReceipt.wait();
    console.log('Deposit 完成');

    // 步骤 3: Borrow
    const borrowReceipt = await poolManager.operate(
      poolAddress,
      0, // 新位置
      collateralAmount,
      borrowAmount
    );
    await borrowReceipt.wait();
    console.log('Borrow 完成');

    return { depositReceipt, borrowReceipt };
  } catch (error) {
    console.error('操作失败:', error);
    throw error;
  }
}
```

### 场景 2：Mint 然后 Swap

**目标**: 用户想要 Mint FxUSD 然后交换为其他代币

**步骤**:
```typescript
async function mintAndSwap(
  collateralAmount: bigint,
  swapPath: string[]
) {
  try {
    // 步骤 1: 批准抵押品
    await approveToken(collateralTokenAddress, fxUSDAddress, collateralAmount);

    // 步骤 2: Mint FxUSD
    const mintReceipt = await fxUSD.mint(
      userAddress,
      collateralAmount
    );
    await mintReceipt.wait();
    console.log('Mint 完成');

    // 步骤 3: 批准 FxUSD 用于交换
    await approveToken(fxUSDAddress, swapRouterAddress, collateralAmount);

    // 步骤 4: 执行交换（使用 DEX）
    // 这里需要根据具体的 DEX 实现
    console.log('Swap 完成');

    return { mintReceipt };
  } catch (error) {
    console.error('操作失败:', error);
    throw error;
  }
}
```

### 场景 3：Redeem 然后 Withdraw

**目标**: 用户想要 Redeem FxUSD 并从池中提取份额

**步骤**:
```typescript
async function redeemAndWithdraw(
  fxUSDAmount: bigint,
  poolShareAmount: bigint
) {
  try {
    // 步骤 1: 批准 FxUSD
    await approveToken(fxUSDAddress, poolManagerAddress, fxUSDAmount);

    // 步骤 2: Redeem FxUSD
    const redeemReceipt = await fxUSD.redeem(
      collateralTokenAddress,
      fxUSDAmount,
      userAddress,
      0 // minOut
    );
    await redeemReceipt.wait();
    console.log('Redeem 完成');

    // 步骤 3: 从池中提取份额
    const withdrawReceipt = await pool.redeem(
      userAddress,
      poolShareAmount
    );
    await withdrawReceipt.wait();
    console.log('Withdraw 完成');

    return { redeemReceipt, withdrawReceipt };
  } catch (error) {
    console.error('操作失败:', error);
    throw error;
  }
}
```

---

## 最佳实践

### 1. 始终使用滑点保护
```typescript
const minOutput = calculateMinOutput(expectedOutput, 0.5); // 0.5% 滑点
```

### 2. 估算 Gas 并添加缓冲
```typescript
const gasEstimate = await contract.method.estimateGas(...);
const gasWithBuffer = gasEstimate * 120n / 100n; // 增加 20%
```

### 3. 验证交易前的状态
```typescript
const balance = await token.balanceOf(userAddress);
if (balance < requiredAmount) {
  throw new Error('余额不足');
}
```

### 4. 处理所有可能的错误
```typescript
try {
  // 执行操作
} catch (error) {
  const friendlyError = getUserFriendlyError(error);
  console.error(friendlyError);
}
```

### 5. 监听事件以确认操作
```typescript
pool.on('Deposit', (caller, receiver, tokenIn, amountDeposited, amountSharesOut) => {
  console.log('Deposit 事件:', { caller, receiver, amountDeposited, amountSharesOut });
});
```

---

## 常见问题

**Q: 如何选择合适的滑点？**
A: 通常 0.5% - 1% 是安全的。在高波动性时期可以增加到 2%。

**Q: 如何计算最优的抵押品比率？**
A: 建议保持 200% 以上的比率以避免清算风险。

**Q: 多长时间后可以提取抵押品？**
A: 取决于池的配置。某些池可能有冷却期。

**Q: 清算会失败吗？**
A: 如果位置已经被清算或不符合清算条件，清算会失败。

---

**需要更多帮助？** 查看 [错误处理指南](./ERROR_HANDLING.md) 或 [最佳实践](./BEST_PRACTICES.md)
