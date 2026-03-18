# Fx Protocol 错误处理和故障排除指南

本指南帮助开发者理解和处理 Fx Protocol 中的常见错误。

## 目录

- [合约错误](#合约错误)
- [交易错误](#交易错误)
- [验证错误](#验证错误)
- [网络错误](#网络错误)
- [调试技巧](#调试技巧)

---

## 合约错误

### ErrorExceedMintCap

**错误信息**: `ErrorExceedMintCap`

**原因**: 尝试 Mint 的 FxUSD 数量超过了该抵押品的 Mint 上限。

**解决方案**:
```typescript
// 检查 Mint 上限
const market = await fxUSD.markets(baseToken);
console.log('Mint 上限:', ethers.formatUnits(market.mintCap, 18));

// 减少 Mint 数量
const maxMintable = market.mintCap - market.managed;
if (amountToMint > maxMintable) {
  console.error('超过 Mint 上限，最大可 Mint:', ethers.formatUnits(maxMintable, 18));
}
```

### ErrorInsufficientOutput

**错误信息**: `ErrorInsufficientOutput`

**原因**: 交易输出少于指定的最小值（滑点过大）。

**解决方案**:
```typescript
// 增加滑点容限
const minOutput = calculateMinOutput(expectedOutput, 2.0); // 增加到 2%

// 或者重新获取价格
const newExpectedOutput = await getUpdatedPrice();
const newMinOutput = calculateMinOutput(newExpectedOutput, 0.5);
```

### ErrorUnderCollateral

**错误信息**: `ErrorUnderCollateral`

**原因**: 抵押品不足，无法支持当前的债务。

**解决方案**:
```typescript
import { isValidCollateralRatio } from './UTILITIES';

// 检查抵押品比率
const collateralValue = parseAmount('150', 18);
const debtValue = parseAmount('100', 18);
const minRatio = 150n; // 150%

if (!isValidCollateralRatio(collateralValue, debtValue, minRatio)) {
  console.error('抵押品不足');
  
  // 增加抵押品
  const additionalCollateral = (debtValue * minRatio) / 100n - collateralValue;
  console.log('需要增加抵押品:', ethers.formatUnits(additionalCollateral, 18));
}
```

### ErrorInsufficientLiquidity

**错误信息**: `ErrorInsufficientLiquidity`

**原因**: 池中没有足够的流动性来完成操作。

**解决方案**:
```typescript
// 检查池的流动性
const poolInfo = await poolManager.getPoolInfo(poolAddress);
console.log('可用抵押品:', ethers.formatUnits(poolInfo.collateralBalance, 18));

// 减少操作数量或等待更多流动性
if (operationAmount > poolInfo.collateralBalance) {
  console.error('流动性不足，请减少操作数量');
}
```

### ErrorMarketInStabilityMode

**错误信息**: `ErrorMarketInStabilityMode`

**原因**: 市场处于稳定模式，不允许新的 Mint 操作。

**解决方案**:
```typescript
// 检查市场状态
const isUnderCollateral = await fxUSD.isUnderCollateral();
if (isUnderCollateral) {
  console.error('市场处于稳定模式，暂时无法 Mint');
  // 等待市场恢复正常
}
```

---

## 交易错误

### 交易失败

**错误信息**: `execution reverted`

**原因**: 交易在执行时失败。

**调试步骤**:
```typescript
try {
  const tx = await contract.method(...args);
  await tx.wait();
} catch (error) {
  // 获取详细的错误信息
  if (error.data) {
    console.error('错误数据:', error.data);
  }
  
  // 尝试使用 call 来获取更多信息
  try {
    await contract.method.staticCall(...args);
  } catch (staticError) {
    console.error('静态调用错误:', staticError.reason);
  }
}
```

### 交易超时

**错误信息**: `timeout`

**原因**: 交易等待时间过长。

**解决方案**:
```typescript
// 增加等待时间
const receipt = await tx.wait(2); // 等待 2 个区块确认

// 或者检查交易状态
const txStatus = await provider.getTransaction(txHash);
if (txStatus === null) {
  console.log('交易已确认');
} else {
  console.log('交易仍在待处理');
}
```

### Gas 不足

**错误信息**: `out of gas`

**原因**: 设置的 Gas 限制不足。

**解决方案**:
```typescript
// 增加 Gas 限制
const gasEstimate = await contract.method.estimateGas(...args);
const gasWithBuffer = gasEstimate * 150n / 100n; // 增加 50% 缓冲

const tx = await contract.method(...args, {
  gasLimit: gasWithBuffer
});
```

---

## 验证错误

### 地址无效

**错误信息**: `invalid address`

**原因**: 提供的地址格式不正确。

**验证函数**:
```typescript
import { isValidAddress } from './UTILITIES';

if (!isValidAddress(userAddress)) {
  console.error('地址无效:', userAddress);
  throw new Error('请提供有效的以太坊地址');
}
```

### 金额无效

**错误信息**: `invalid amount`

**原因**: 提供的金额为负数或零。

**验证函数**:
```typescript
import { isValidAmount } from './UTILITIES';

if (!isValidAmount(amount)) {
  console.error('金额无效:', amount);
  throw new Error('金额必须为正数');
}
```

### 余额不足

**错误信息**: `insufficient balance`

**原因**: 账户余额不足以支付交易。

**检查函数**:
```typescript
import { hasSufficientBalance } from './UTILITIES';

const balance = await token.balanceOf(userAddress);
const requiredAmount = parseAmount('100', 18);
const gasBuffer = parseAmount('0.1', 18); // 0.1 ETH 用于 gas

if (!hasSufficientBalance(balance, requiredAmount, gasBuffer)) {
  console.error('余额不足');
  console.log('需要:', ethers.formatUnits(requiredAmount + gasBuffer, 18));
  console.log('拥有:', ethers.formatUnits(balance, 18));
}
```

### 批准不足

**错误信息**: `insufficient allowance`

**原因**: 未批准足够的代币供合约使用。

**解决方案**:
```typescript
// 检查批准额度
const allowance = await token.allowance(userAddress, spenderAddress);
const requiredAmount = parseAmount('100', 18);

if (allowance < requiredAmount) {
  console.log('批准额度不足，需要重新批准');
  
  // 重新批准
  const approveTx = await token.approve(spenderAddress, requiredAmount);
  await approveTx.wait();
  console.log('批准成功');
}
```

---

## 网络错误

### RPC 连接失败

**错误信息**: `network error` 或 `connection refused`

**原因**: 无法连接到 RPC 端点。

**解决方案**:
```typescript
// 检查 RPC URL
const rpcUrl = process.env.VITE_SEPOLIA_RPC_URL;
console.log('RPC URL:', rpcUrl);

// 尝试连接
try {
  const provider = new ethers.JsonRpcProvider(rpcUrl);
  const blockNumber = await provider.getBlockNumber();
  console.log('✓ RPC 连接成功，当前区块:', blockNumber);
} catch (error) {
  console.error('❌ RPC 连接失败:', error.message);
  
  // 尝试备用 RPC
  const backupRpc = 'https://sepolia.gateway.tenderly.co';
  const backupProvider = new ethers.JsonRpcProvider(backupRpc);
  const blockNumber = await backupProvider.getBlockNumber();
  console.log('✓ 使用备用 RPC，当前区块:', blockNumber);
}
```

### 网络不匹配

**错误信息**: `network mismatch` 或 `wrong chain`

**原因**: 连接的网络与预期网络不匹配。

**解决方案**:
```typescript
// 检查网络
const network = await provider.getNetwork();
console.log('当前网络:', network.name, '(Chain ID:', network.chainId, ')');

const expectedChainId = 11155111; // Sepolia
if (network.chainId !== expectedChainId) {
  console.error('网络不匹配！');
  console.log('期望:', expectedChainId);
  console.log('实际:', network.chainId);
  
  // 提示用户切换网络
  if (window.ethereum) {
    try {
      await window.ethereum.request({
        method: 'wallet_switchEthereumChain',
        params: [{ chainId: '0x' + expectedChainId.toString(16) }],
      });
    } catch (error) {
      console.error('切换网络失败:', error);
    }
  }
}
```

### 交易被拒绝

**错误信息**: `user rejected transaction`

**原因**: 用户在钱包中拒绝了交易。

**处理方式**:
```typescript
try {
  const tx = await contract.method(...args);
  await tx.wait();
} catch (error) {
  if (error.code === 'ACTION_REJECTED') {
    console.log('用户拒绝了交易');
    // 显示友好的消息给用户
  } else {
    console.error('其他错误:', error);
  }
}
```

---

## 调试技巧

### 1. 使用区块浏览器

```typescript
// 生成 Sepolia 区块浏览器链接
function getExplorerLink(txHash: string): string {
  return `https://sepolia.etherscan.io/tx/${txHash}`;
}

// 使用示例
const receipt = await tx.wait();
console.log('查看交易:', getExplorerLink(receipt.hash));
```

### 2. 启用详细日志

```typescript
// 监听所有事件
contract.on('*', (event) => {
  console.log('事件:', event);
});

// 监听特定事件
contract.on('Transfer', (from, to, value) => {
  console.log('Transfer 事件:', { from, to, value: value.toString() });
});
```

### 3. 使用静态调用进行测试

```typescript
// 在不实际执行的情况下测试交易
try {
  const result = await contract.method.staticCall(...args);
  console.log('静态调用成功，结果:', result);
} catch (error) {
  console.error('静态调用失败:', error.reason);
}
```

### 4. 检查合约状态

```typescript
// 获取合约的重要状态
async function debugContractState() {
  const { fxUSD, poolManager } = getContracts();
  
  console.log('=== FxUSD 状态 ===');
  console.log('总供应量:', ethers.formatUnits(await fxUSD.totalSupply(), 18));
  console.log('是否抵押不足:', await fxUSD.isUnderCollateral());
  
  console.log('\n=== PoolManager 状态 ===');
  console.log('是否暂停:', await poolManager.paused());
  
  // 获取特定池的信息
  const poolInfo = await poolManager.getPoolInfo(poolAddress);
  console.log('池信息:', poolInfo);
}
```

### 5. 使用 try-catch 和日志

```typescript
async function executeWithLogging(operation: () => Promise<any>) {
  try {
    console.log('开始操作...');
    const result = await operation();
    console.log('✓ 操作成功:', result);
    return result;
  } catch (error) {
    console.error('❌ 操作失败');
    console.error('错误类型:', error.code);
    console.error('错误信息:', error.message);
    console.error('完整错误:', error);
    throw error;
  }
}
```

---

## 常见问题解答

### Q: 如何知道交易是否成功？

A: 检查交易收据的 `status` 字段：
```typescript
const receipt = await tx.wait();
if (receipt.status === 1) {
  console.log('✓ 交易成功');
} else {
  console.log('❌ 交易失败');
}
```

### Q: 如何获取更详细的错误信息？

A: 使用 `getUserFriendlyError` 函数：
```typescript
import { getUserFriendlyError } from './UTILITIES';

try {
  // 执行操作
} catch (error) {
  const friendlyError = getUserFriendlyError(error);
  console.error(friendlyError);
}
```

### Q: 如何处理 Pending 交易？

A: 使用 `getTransaction` 检查状态：
```typescript
const tx = await provider.getTransaction(txHash);
if (tx === null) {
  console.log('交易已确认');
} else if (tx.blockNumber === null) {
  console.log('交易仍在 Pending');
} else {
  console.log('交易已包含在区块中');
}
```

### Q: 如何重新提交失败的交易？

A: 使用更高的 Gas 价格重新提交：
```typescript
const newGasPrice = (await provider.getGasPrice()) * 120n / 100n; // 增加 20%

const newTx = await contract.method(...args, {
  gasPrice: newGasPrice,
  nonce: originalTx.nonce // 使用相同的 nonce
});
```

---

**需要更多帮助？** 查看 [最佳实践](./BEST_PRACTICES.md) 或 [代码示例](./CODE_EXAMPLES.md)
