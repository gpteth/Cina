# Fx Protocol 最佳实践指南

本指南提供了在使用 Fx Protocol 时的最佳实践和优化建议。

## 目录

- [Gas 优化](#gas-优化)
- [交易管理](#交易管理)
- [状态管理](#状态管理)
- [安全考虑](#安全考虑)
- [性能优化](#性能优化)

---

## Gas 优化

### 1. 批量操作

**原则**: 将多个操作合并为一个交易以节省 Gas。

**示例 - 不推荐**:
```typescript
// 分别执行 3 个交易 - 浪费 Gas
await token.approve(spender, amount);
await pool.deposit(receiver, token, amount, minShares);
await poolManager.operate(pool, positionId, coll, debt);
```

**示例 - 推荐**:
```typescript
// 使用 multicall 或在一个交易中完成
// 如果合约支持，使用 multicall
const calls = [
  token.approve.populateTransaction(spender, amount),
  pool.deposit.populateTransaction(receiver, token, amount, minShares),
  poolManager.operate.populateTransaction(pool, positionId, coll, debt),
];

// 或者按顺序执行，但在同一个交易中
```

### 2. 优化 Gas 限制

**原则**: 准确估算 Gas 并添加适当的缓冲。

```typescript
import { estimateBatchGas } from './UTILITIES';

// 估算单个操作的 Gas
const gasPerOp = 100000n; // 根据实际情况调整
const operationCount = 3;

// 计算总 Gas
const totalGas = estimateBatchGas(gasPerOp, operationCount, 21000n);

// 设置 Gas 限制（添加 20% 缓冲）
const gasLimit = totalGas * 120n / 100n;

const tx = await contract.method(...args, { gasLimit });
```

### 3. 使用 EIP-1559 Gas 定价

**原则**: 在支持 EIP-1559 的网络上使用动态 Gas 定价。

```typescript
// 获取当前 Gas 价格
const feeData = await provider.getFeeData();

const tx = await contract.method(...args, {
  maxFeePerGas: feeData.maxFeePerGas,
  maxPriorityFeePerGas: feeData.maxPriorityFeePerGas,
});
```

### 4. 缓存合约调用结果

**原则**: 避免重复调用相同的只读函数。

```typescript
// 不推荐 - 重复调用
for (let i = 0; i < 10; i++) {
  const balance = await token.balanceOf(userAddress); // 重复调用
}

// 推荐 - 缓存结果
const balance = await token.balanceOf(userAddress);
for (let i = 0; i < 10; i++) {
  // 使用缓存的 balance
  console.log(balance);
}
```

### 5. 使用 View 函数进行预览

**原则**: 在执行交易前使用 View 函数预览结果。

```typescript
// 预览 Deposit 结果
const sharesOut = await pool.previewDeposit(
  tokenIn,
  amountTokenToDeposit
);

// 预览 Redeem 结果
const [yieldOut, stableOut] = await pool.previewRedeem(
  amountSharesToRedeem
);

// 只有在预览满足要求时才执行交易
if (sharesOut >= minSharesOut) {
  const tx = await pool.deposit(...);
}
```

---

## 交易管理

### 1. 实现重试机制

**原则**: 对失败的交易进行重试，使用指数退避。

```typescript
async function executeWithRetry(
  operation: () => Promise<any>,
  maxRetries: number = 3,
  baseDelay: number = 1000
): Promise<any> {
  for (let attempt = 0; attempt < maxRetries; attempt++) {
    try {
      return await operation();
    } catch (error) {
      if (attempt === maxRetries - 1) {
        throw error;
      }
      
      // 指数退避
      const delay = baseDelay * Math.pow(2, attempt);
      console.log(`重试 ${attempt + 1}/${maxRetries}，等待 ${delay}ms...`);
      await new Promise(resolve => setTimeout(resolve, delay));
    }
  }
}

// 使用示例
const receipt = await executeWithRetry(
  () => fxUSD.mint(userAddress, amount),
  3,
  1000
);
```

### 2. 监控交易状态

**原则**: 实时监控交易状态并提供用户反馈。

```typescript
async function monitorTransaction(txHash: string) {
  console.log('交易已提交:', txHash);
  
  // 监听交易确认
  const receipt = await provider.waitForTransaction(txHash, 1, 60000);
  
  if (receipt?.status === 1) {
    console.log('✓ 交易成功');
    return receipt;
  } else {
    console.log('❌ 交易失败');
    throw new Error('交易失败');
  }
}

// 使用示例
const tx = await contract.method(...args);
const receipt = await monitorTransaction(tx.hash);
```

### 3. 处理 Nonce 冲突

**原则**: 正确管理 Nonce 以避免交易冲突。

```typescript
// 获取当前 Nonce
const nonce = await provider.getTransactionCount(userAddress);

// 使用指定的 Nonce
const tx = await contract.method(...args, {
  nonce: nonce,
});

// 如果需要加速交易，使用相同的 Nonce 但更高的 Gas 价格
const acceleratedTx = await contract.method(...args, {
  nonce: nonce,
  gasPrice: (await provider.getGasPrice()) * 150n / 100n,
});
```

### 4. 实现交易队列

**原则**: 按顺序执行交易以避免 Nonce 问题。

```typescript
class TransactionQueue {
  private queue: Array<() => Promise<any>> = [];
  private isProcessing = false;

  async add(operation: () => Promise<any>) {
    this.queue.push(operation);
    this.process();
  }

  private async process() {
    if (this.isProcessing || this.queue.length === 0) {
      return;
    }

    this.isProcessing = true;

    while (this.queue.length > 0) {
      const operation = this.queue.shift();
      try {
        await operation?.();
      } catch (error) {
        console.error('交易失败:', error);
      }
    }

    this.isProcessing = false;
  }
}

// 使用示例
const txQueue = new TransactionQueue();

txQueue.add(() => fxUSD.mint(userAddress, amount1));
txQueue.add(() => fxUSD.mint(userAddress, amount2));
txQueue.add(() => fxUSD.mint(userAddress, amount3));
```

---

## 状态管理

### 1. 使用事件监听

**原则**: 监听合约事件以实时更新状态。

```typescript
// 监听 Transfer 事件
fxUSD.on('Transfer', (from, to, value, event) => {
  console.log('Transfer 事件:', { from, to, value: value.toString() });
  
  // 更新 UI 状态
  if (to === userAddress) {
    updateBalance(value);
  }
});

// 移除监听
fxUSD.off('Transfer');

// 监听所有事件
fxUSD.on('*', (event) => {
  console.log('事件:', event.eventName, event.args);
});
```

### 2. 缓存用户状态

**原则**: 缓存用户状态以减少 RPC 调用。

```typescript
interface UserState {
  fxUSDBalance: bigint;
  collateralBalance: bigint;
  positions: Position[];
  lastUpdated: number;
}

class UserStateManager {
  private state: UserState | null = null;
  private cacheTimeout = 30000; // 30 秒

  async getState(userAddress: string): Promise<UserState> {
    // 检查缓存是否有效
    if (this.state && Date.now() - this.state.lastUpdated < this.cacheTimeout) {
      return this.state;
    }

    // 获取新状态
    const { fxUSD, pool } = getContracts();
    
    this.state = {
      fxUSDBalance: await fxUSD.balanceOf(userAddress),
      collateralBalance: await pool.balanceOf(userAddress),
      positions: [], // 获取位置信息
      lastUpdated: Date.now(),
    };

    return this.state;
  }

  invalidateCache() {
    this.state = null;
  }
}
```

### 3. 实现状态同步

**原则**: 在交易后同步状态。

```typescript
async function executeAndSync(
  operation: () => Promise<any>,
  userAddress: string,
  stateManager: UserStateManager
) {
  try {
    const receipt = await operation();
    
    // 交易成功后，使缓存失效
    stateManager.invalidateCache();
    
    // 获取新状态
    const newState = await stateManager.getState(userAddress);
    console.log('状态已更新:', newState);
    
    return receipt;
  } catch (error) {
    console.error('操作失败:', error);
    throw error;
  }
}
```

---

## 安全考虑

### 1. 验证输入

**原则**: 始终验证用户输入。

```typescript
import {
  isValidAddress,
  isValidAmount,
  validateTransactionParams,
} from './UTILITIES';

function validateMintParams(
  collateralToken: string,
  amount: string,
  receiver: string
) {
  const errors = validateTransactionParams({
    to: collateralToken,
    amount: parseAmount(amount, 18),
    receiver: receiver,
  });

  if (errors.length > 0) {
    console.error('验证失败:', errors);
    throw new Error('参数无效');
  }
}
```

### 2. 使用滑点保护

**原则**: 始终设置最小输出以保护用户。

```typescript
import { calculateMinOutput } from './UTILITIES';

// 计算最小输出（0.5% 滑点）
const minOutput = calculateMinOutput(expectedOutput, 0.5);

// 验证滑点
const actualSlippage = ((expectedOutput - actualOutput) / expectedOutput) * 100;
if (actualSlippage > 1.0) {
  console.warn('滑点过大:', actualSlippage, '%');
}
```

### 3. 检查合约状态

**原则**: 在执行操作前检查合约状态。

```typescript
async function checkProtocolHealth() {
  const { fxUSD, poolManager } = getContracts();

  // 检查是否暂停
  const isPaused = await poolManager.paused();
  if (isPaused) {
    throw new Error('协议已暂停');
  }

  // 检查是否抵押不足
  const isUnderCollateral = await fxUSD.isUnderCollateral();
  if (isUnderCollateral) {
    console.warn('协议处于稳定模式');
  }

  return { isPaused, isUnderCollateral };
}
```

### 4. 使用 Permit 进行无 Gas 批准

**原则**: 使用 EIP-2612 Permit 减少交易数量。

```typescript
// 获取签名
const deadline = Math.floor(Date.now() / 1000) + 3600; // 1 小时后过期
const signature = await signer.signMessage(
  ethers.solidityPacked(
    ['address', 'address', 'uint256', 'uint256', 'uint8', 'bytes32', 'bytes32'],
    [userAddress, spenderAddress, amount, nonce, v, r, s]
  )
);

// 使用 Permit 代替 Approve
const tx = await token.permit(
  userAddress,
  spenderAddress,
  amount,
  deadline,
  v,
  r,
  s
);
```

---

## 性能优化

### 1. 使用 Multicall

**原则**: 在一个 RPC 调用中执行多个只读操作。

```typescript
// 使用 ethers.js 的 multicall
const multicall = new ethers.Contract(
  '0x5BA1e12693Dc8F9c48aAD8770482f4739bEeD696', // Multicall3 地址
  ['function aggregate3(tuple(address,bytes)[] calls) returns (uint256 blockNumber, bytes[] returnData)'],
  provider
);

const calls = [
  {
    target: fxUSD.target,
    callData: fxUSD.interface.encodeFunctionData('balanceOf', [userAddress]),
  },
  {
    target: pool.target,
    callData: pool.interface.encodeFunctionData('balanceOf', [userAddress]),
  },
];

const [blockNumber, returnData] = await multicall.aggregate3(calls);
```

### 2. 批量查询

**原则**: 使用批量查询函数而不是循环调用。

```typescript
// 不推荐 - 循环调用
const balances = [];
for (const address of addresses) {
  const balance = await token.balanceOf(address);
  balances.push(balance);
}

// 推荐 - 使用 multicall 或批量查询
const balances = await Promise.all(
  addresses.map(address => token.balanceOf(address))
);
```

### 3. 使用 WebSocket 连接

**原则**: 对于实时数据，使用 WebSocket 而不是 HTTP。

```typescript
// 使用 WebSocket 提供者
const wsProvider = new ethers.WebSocketProvider(
  'wss://sepolia.infura.io/ws/v3/YOUR-PROJECT-ID'
);

// 监听事件更高效
wsProvider.on('block', (blockNumber) => {
  console.log('新区块:', blockNumber);
});
```

### 4. 实现数据预加载

**原则**: 预加载常用数据以改善用户体验。

```typescript
async function preloadData(userAddress: string) {
  const { fxUSD, pool, poolManager } = getContracts();

  // 并行加载数据
  const [
    fxUSDBalance,
    poolBalance,
    poolInfo,
    markets,
  ] = await Promise.all([
    fxUSD.balanceOf(userAddress),
    pool.balanceOf(userAddress),
    poolManager.getPoolInfo(pool.target),
    fxUSD.getMarkets(),
  ]);

  return {
    fxUSDBalance,
    poolBalance,
    poolInfo,
    markets,
  };
}
```

---

## 常见最佳实践检查清单

- [ ] 使用滑点保护（0.5% - 1%）
- [ ] 添加 Gas 缓冲（20% - 50%）
- [ ] 验证所有用户输入
- [ ] 检查合约状态
- [ ] 监听事件以更新 UI
- [ ] 实现错误处理和重试
- [ ] 缓存频繁查询的数据
- [ ] 使用 Multicall 进行批量查询
- [ ] 监控交易状态
- [ ] 提供用户友好的错误消息

---

**需要更多帮助？** 查看 [代码示例](./CODE_EXAMPLES.md) 或 [错误处理](./ERROR_HANDLING.md)
