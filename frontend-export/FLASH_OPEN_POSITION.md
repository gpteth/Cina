# 闪电开仓功能前端对接文档

## 概述

闪电开仓（Flash Open Position）功能允许用户通过闪电贷（Flash Loan）的方式，使用任意代币作为抵押品来开仓或增加仓位抵押品，而无需预先持有抵押品代币。

## 功能特点

- ✅ 支持使用任意代币作为抵押品（通过代币转换）
- ✅ 无需预先持有抵押品代币
- ✅ 单笔交易完成开仓操作
- ✅ 支持新开仓和增加现有仓位抵押品

## 合约地址

### Sepolia 测试网

| 合约名称 | 地址 | 说明 |
|---------|------|------|
| Diamond Router | `待部署后更新` | 主路由合约，包含所有功能 |
| PoolManager | `0xC2349e20Ed3b49BBd7157a8DB4Ab52f1E5E6F7D7` | 池管理器 |
| WstETHPool | `0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae` | wstETH 资金池 |
| FxUSD | `0x5BbCD7179c35a3c32e106D40f6626BAC1aBDFf1A` | fxUSD 代币 |

## 前置准备

### 1. 安装依赖

```bash
npm install ethers@6
# 或
yarn add ethers@6
```

### 2. 导入合约接口

```typescript
import { ethers } from 'ethers';

// Diamond Router ABI（需要包含以下函数）
const DIAMOND_ROUTER_ABI = [
  "function openOrAddPositionFlashLoanV2((address,uint256,address,bytes,uint256,bytes),address,uint256,uint256,bytes) external payable",
  "function closeOrRemovePositionFlashLoanV2((address,uint256,address,bytes,uint256,bytes),address,uint256,uint256,uint256,bytes) external",
  // ... 其他函数
];
```

### 3. 初始化合约实例

```typescript
import { ethers } from 'ethers';

const DIAMOND_ROUTER_ADDRESS = '0x...'; // 部署后的地址
const provider = new ethers.JsonRpcProvider('https://sepolia.gateway.tenderly.co');
const signer = new ethers.Wallet(PRIVATE_KEY, provider); // 或使用浏览器钱包

const router = new ethers.Contract(
  DIAMOND_ROUTER_ADDRESS,
  DIAMOND_ROUTER_ABI,
  signer
);
```

## 核心函数

### `openOrAddPositionFlashLoanV2`

使用闪电贷开新仓位或增加现有仓位的抵押品。

#### 函数签名

```solidity
function openOrAddPositionFlashLoanV2(
    ConvertInParams memory params,  // 代币转换参数
    address pool,                    // 资金池地址
    uint256 positionId,             // 仓位ID（0表示新开仓）
    uint256 borrowAmount,           // 闪电贷借入的抵押品数量
    bytes calldata data             // 回调数据
) external payable
```

#### 参数说明

**`params` (ConvertInParams)**: 代币转换参数结构
```typescript
interface ConvertInParams {
  tokenIn: string;      // 输入的代币地址（用户持有的代币）
  amount: bigint;       // 输入代币数量
  target: string;       // 交换目标合约地址（必须是已批准的目标）
  data: string;         // 传递给交换目标的调用数据
  minOut: bigint;       // 最小输出代币数量
  signature: string;    // 可选签名数据
}
```

**`pool`**: 资金池地址（例如 wstETHPool）

**`positionId`**: 
- `0`: 创建新仓位
- `> 0`: 增加现有仓位的抵押品（需要先授权 NFT 转移）

**`borrowAmount`**: 通过闪电贷借入的抵押品代币数量（以抵押品代币的精度为单位）

**`data`**: 回调数据，编码格式：
```typescript
// 编码结构
const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(
  ['bytes32', 'uint256', 'address', 'bytes'],
  [
    miscData,        // bytes32: 债务比率限制（minDebtRatio | maxDebtRatio）
    fxUSDAmount,     // uint256: 要铸造的 fxUSD 数量
    swapTarget,      // address: fxUSD -> 抵押品的交换目标
    swapData         // bytes: 交换数据
  ]
);
```

#### `miscData` 编码说明

`miscData` 是一个 `bytes32`，包含债务比率限制：

```typescript
// miscData 编码格式
// 前 60 bits: minDebtRatio (最小债务比率，18位精度)
// 后 60 bits: maxDebtRatio (最大债务比率，18位精度)

function encodeMiscData(minDebtRatio: bigint, maxDebtRatio: bigint): string {
  // 确保比率在有效范围内（0 到 1e18）
  const min = minDebtRatio & ((1n << 60n) - 1n);
  const max = maxDebtRatio & ((1n << 60n) - 1n);
  const miscData = (max << 60n) | min;
  return '0x' + miscData.toString(16).padStart(64, '0');
}

// 示例：允许 50% - 85% 的债务比率
const miscData = encodeMiscData(
  ethers.parseUnits('0.5', 18),   // 50%
  ethers.parseUnits('0.85', 18)   // 85%
);
```

## 完整示例

### 示例 1: 使用 USDC 开新仓位

```typescript
import { ethers } from 'ethers';

async function flashOpenPositionWithUSDC() {
  const router = getRouterContract(); // 获取路由合约实例
  const userAddress = await signer.getAddress();
  
  // 1. 准备参数
  const pool = '0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae'; // wstETHPool
  const positionId = 0; // 新开仓
  const collateralToken = '0x583e7ceCE9cD65c3d99E1689Fb9Ab1A26d7E0f68'; // MockWstETH
  const usdcToken = '0x5c41C1ecFF1886aae39B02a7002BD944EA4BfC70'; // MockUSDC
  
  // 2. 用户提供的初始抵押品（USDC）
  const initialCollateral = ethers.parseUnits('1000', 6); // 1000 USDC
  
  // 3. 闪电贷借入的抵押品数量
  const borrowCollateral = ethers.parseEther('5'); // 5 wstETH
  
  // 4. 要铸造的 fxUSD 数量
  // 假设 ETH 价格 $3000，5 ETH = 15000 fxUSD
  // 为了保持合理的债务比率（例如 66%），我们铸造 20000 fxUSD
  const fxUSDToMint = ethers.parseEther('20000');
  
  // 5. 构建代币转换参数
  const swapTarget = '0x...'; // 交换目标地址（必须是已批准的目标）
  const swapData = '0x'; // 交换调用数据
  
  const convertInParams = {
    tokenIn: usdcToken,
    amount: initialCollateral,
    target: swapTarget,
    data: swapData,
    minOut: 0n,
    signature: '0x'
  };
  
  // 6. 构建回调数据
  const miscData = encodeMiscData(
    ethers.parseUnits('0.5', 18),   // 最小债务比率 50%
    ethers.parseUnits('0.85', 18)   // 最大债务比率 85%
  );
  
  const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(
    ['bytes32', 'uint256', 'address', 'bytes'],
    [
      miscData,
      fxUSDToMint,
      swapTarget, // fxUSD -> wstETH 的交换目标
      ethers.AbiCoder.defaultAbiCoder().encode(['uint256'], [borrowCollateral]) // 需要返回的 wstETH 数量
    ]
  );
  
  // 7. 授权 USDC 给 Router
  const usdc = new ethers.Contract(
    usdcToken,
    ['function approve(address spender, uint256 amount) returns (bool)'],
    signer
  );
  await usdc.approve(router.target, initialCollateral);
  
  // 8. 执行闪电开仓
  try {
    const tx = await router.openOrAddPositionFlashLoanV2(
      convertInParams,
      pool,
      positionId,
      borrowCollateral,
      callbackData,
      { value: 0 } // 如果使用 ETH，需要设置 value
    );
    
    console.log('Transaction hash:', tx.hash);
    const receipt = await tx.wait();
    console.log('Transaction confirmed:', receipt.hash);
    
    // 9. 查询新创建的仓位
    const poolContract = new ethers.Contract(
      pool,
      ['function balanceOf(address owner) view returns (uint256)'],
      provider
    );
    const positionBalance = await poolContract.balanceOf(userAddress);
    console.log('Position NFT balance:', positionBalance.toString());
    
  } catch (error) {
    console.error('Flash open failed:', error);
    throw error;
  }
}
```

### 示例 2: 增加现有仓位的抵押品

```typescript
async function addCollateralToPosition(positionId: bigint) {
  const router = getRouterContract();
  const pool = '0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae';
  
  // 1. 授权仓位 NFT 给 Router
  const poolContract = new ethers.Contract(
    pool,
    [
      'function approve(address to, uint256 tokenId)',
      'function getApproved(uint256 tokenId) view returns (address)'
    ],
    signer
  );
  
  await poolContract.approve(router.target, positionId);
  
  // 2. 准备参数（与示例1类似）
  const convertInParams = { /* ... */ };
  const borrowCollateral = ethers.parseEther('3'); // 3 wstETH
  const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(/* ... */);
  
  // 3. 执行（使用现有的 positionId）
  const tx = await router.openOrAddPositionFlashLoanV2(
    convertInParams,
    pool,
    positionId, // 使用现有仓位ID
    borrowCollateral,
    callbackData
  );
  
  await tx.wait();
  console.log('Collateral added successfully');
}
```

## 事件监听

### `OpenOrAdd` 事件

```typescript
// 监听开仓事件
router.on('OpenOrAdd', (pool, position, recipient, colls, debts, borrows, event) => {
  console.log('Position opened/added:');
  console.log('  Pool:', pool);
  console.log('  Position ID:', position.toString());
  console.log('  Recipient:', recipient);
  console.log('  Collateral:', ethers.formatEther(colls));
  console.log('  Debt (fxUSD):', ethers.formatEther(debts));
  console.log('  Borrowed:', ethers.formatEther(borrows));
});
```

## 错误处理

### 常见错误

1. **`ErrorTargetNotApproved`**: 交换目标未批准
   - 解决：确保 `swapTarget` 已通过 `approveTarget` 批准

2. **`ErrorDebtRatioOutOfRange`**: 债务比率超出范围
   - 解决：调整 `fxUSDToMint` 或 `miscData` 中的比率限制

3. **`ErrorInsufficientAmountSwapped`**: 交换数量不足
   - 解决：检查交换逻辑，确保返回足够的代币

4. **`ErrorNotFromSelf`**: 非合约自身调用
   - 解决：这是内部错误，通常表示回调函数调用有问题

### 错误处理示例

```typescript
import { getUserFriendlyError } from './utils/UTILITIES';

async function safeFlashOpen(params: any) {
  try {
    const tx = await router.openOrAddPositionFlashLoanV2(...params);
    await tx.wait();
    return { success: true, tx };
  } catch (error: any) {
    const friendlyError = getUserFriendlyError(error);
    console.error('Flash open error:', friendlyError);
    
    // 根据错误类型处理
    if (error.message?.includes('ErrorTargetNotApproved')) {
      throw new Error('交换目标未批准，请联系管理员');
    } else if (error.message?.includes('ErrorDebtRatioOutOfRange')) {
      throw new Error('债务比率超出允许范围，请调整参数');
    }
    
    throw error;
  }
}
```

## 重要注意事项

### 1. 交换目标批准

在执行闪电开仓前，必须确保交换目标合约已通过 `approveTarget` 批准：

```typescript
// 只有合约所有者可以执行
// 通常由管理员在部署后配置
router.approveTarget(swapTargetAddress, swapTargetAddress);
```

### 2. 代币精度

注意不同代币的精度：
- USDC: 6 位小数
- wstETH: 18 位小数
- fxUSD: 18 位小数

```typescript
// 正确使用 parseUnits
const usdcAmount = ethers.parseUnits('1000', 6);  // USDC
const wstETHAmount = ethers.parseEther('5');      // wstETH (18 decimals)
const fxUSDAmount = ethers.parseEther('20000');   // fxUSD (18 decimals)
```

### 3. Gas 费用

闪电开仓涉及多个操作，Gas 消耗较高：
- 代币转换
- 闪电贷
- 开仓操作
- 代币交换

建议设置较高的 Gas Limit（例如 500,000）。

### 4. 债务比率计算

债务比率 = 债务 / (抵押品价值)

```typescript
function calculateDebtRatio(
  debt: bigint,           // fxUSD 债务（18 decimals）
  collateral: bigint,      // 抵押品数量（18 decimals）
  collateralPrice: bigint  // 抵押品价格（18 decimals）
): bigint {
  const collateralValue = (collateral * collateralPrice) / ethers.parseEther('1');
  return (debt * ethers.parseEther('1')) / collateralValue;
}
```

### 5. 价格影响

大额交易可能影响代币价格，建议：
- 使用 `minOut` 参数设置最小输出
- 监控滑点
- 考虑分批执行

## 测试建议

1. **小额度测试**: 先用小额度测试完整流程
2. **事件监听**: 监听所有相关事件以确认执行结果
3. **余额检查**: 执行前后检查相关代币余额
4. **错误处理**: 实现完善的错误处理和用户提示

## 相关资源

- [完整集成指南](./INTEGRATION_GUIDE.md)
- [合约地址列表](./CONTRACTS.md)
- [错误处理指南](./ERROR_HANDLING.md)
- [最佳实践](./BEST_PRACTICES.md)

## 支持

如有问题，请参考：
- 代码示例: [CODE_EXAMPLES.md](./CODE_EXAMPLES.md)
- 工作流程: [WORKFLOWS.md](./WORKFLOWS.md)

