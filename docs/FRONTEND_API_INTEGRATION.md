# 前端工程师对接文档

## 概述

本文档描述了 Fx Protocol 的前端对接接口，包括使用 WRMB 通过 Uniswap 路由进行开仓/平仓的完整流程。

## 网络配置

### Sepolia 测试网

```typescript
const SEPOLIA_CONFIG = {
  chainId: 11155111,
  rpcUrl: "https://sepolia.infura.io/v3/YOUR_API_KEY",
  contracts: {
    // 从 deployments/sepolia-latest.json 加载
  }
};
```

### 合约地址（Sepolia）

```json
{
  "PoolManager": "0x751e5ba2FB508bba6c6D509fd93d610b92729F97",
  "FxUSD": "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17",
  "WstETHPool": "0x5b15D8873a1D528B922D84Fde64941131eC54A10",
  "MockWstETH": "0x4709649873e9EE62B3330cFb35F35c1EB5051B08",
  "WRMB": "0xf073A475a9BAB7e82b4B45587703D03b7EF82984",
  "WRMBRouter": "待部署",
  "UniswapV3SwapRouter": "待部署",
  "SepoliaFlashLoanProvider": "待部署"
}
```

---

## 核心接口

### 1. WRMB 开仓接口

#### 1.1 使用 WRMB 通过 Uniswap 开仓

**合约**: `PositionOperateFlashLoanFacetV2` / `WRMBRouter`

**函数签名**:
```solidity
function openOrAddPositionFlashLoanV2(
    ConvertInParams memory params,
    address pool,
    uint256 positionId,
    uint256 borrowAmount,
    bytes calldata data
) external payable
```

**参数说明**:

| 参数 | 类型 | 说明 |
|------|------|------|
| `params` | `ConvertInParams` | 代币转换参数 |
| `pool` | `address` | 资金池地址（如 WstETHPool） |
| `positionId` | `uint256` | 仓位 ID，0 表示新开仓 |
| `borrowAmount` | `uint256` | 闪电贷借入的抵押品数量 |
| `data` | `bytes` | 回调数据（包含债务比率、交换参数等） |

**ConvertInParams 结构**:
```solidity
struct ConvertInParams {
    address tokenIn;      // 输入代币地址（WRMB）
    uint256 amount;       // 输入数量
    address target;       // 交换目标合约（Uniswap Router）
    bytes data;           // 交换调用数据
    uint256 minOut;       // 最小输出数量
    bytes signature;      // 可选签名数据
}
```

**回调数据编码**:
```solidity
bytes memory callbackData = abi.encode(
    bytes32 miscData,      // 债务比率范围：minDebtRatio (60 bits) | maxDebtRatio (60 bits)
    uint256 fxUSDAmount,   // 要借入的 fxUSD 数量
    address swapTarget,    // fxUSD -> 抵押品的交换目标
    bytes swapData         // 交换调用数据
);
```

#### 1.2 TypeScript 调用示例

```typescript
import { ethers } from 'ethers';

interface OpenPositionParams {
  wrmbAmount: bigint;           // WRMB 输入数量
  leverage: number;             // 杠杆倍数 (1-10)
  targetDebtRatio: bigint;      // 目标债务比率 (50% = 500000000000000000n)
  slippageTolerance: number;    // 滑点容忍度 (0.5% = 0.005)
}

async function openPositionWithWRMB(
  signer: ethers.Signer,
  params: OpenPositionParams
): Promise<ethers.TransactionResponse> {
  const router = new ethers.Contract(WRMB_ROUTER_ADDRESS, WRMB_ROUTER_ABI, signer);
  const uniswapRouter = new ethers.Contract(UNISWAP_ROUTER_ADDRESS, UNISWAP_ROUTER_ABI, signer);

  // 1. 计算预期输出
  const expectedWstETH = await estimateWRMBToWstETH(params.wrmbAmount);
  const minWstETHOut = expectedWstETH * BigInt(Math.floor((1 - params.slippageTolerance) * 10000)) / 10000n;

  // 2. 计算闪电贷数量
  const flashLoanAmount = expectedWstETH * BigInt(params.leverage - 1);
  const totalCollateral = expectedWstETH + flashLoanAmount;

  // 3. 计算债务数量
  const collateralPrice = await getCollateralPrice();
  const fxUSDAmount = (totalCollateral * collateralPrice * params.targetDebtRatio) / (10n ** 36n);

  // 4. 准备 Uniswap 交换数据
  const swapPath = ethers.solidityPacked(
    ['address', 'uint24', 'address', 'uint24', 'address'],
    [WRMB_ADDRESS, 3000, WETH_ADDRESS, 3000, WSTETH_ADDRESS]
  );

  const uniswapData = uniswapRouter.interface.encodeFunctionData('exactInput', [{
    path: swapPath,
    recipient: WRMB_ROUTER_ADDRESS,
    deadline: Math.floor(Date.now() / 1000) + 3600,
    amountIn: params.wrmbAmount,
    amountOutMinimum: minWstETHOut
  }]);

  // 5. 准备 ConvertInParams
  const convertInParams = {
    tokenIn: WRMB_ADDRESS,
    amount: params.wrmbAmount,
    target: UNISWAP_ROUTER_ADDRESS,
    data: uniswapData,
    minOut: minWstETHOut,
    signature: '0x'
  };

  // 6. 准备回调数据
  const miscData = encodeMiscData(0n, params.targetDebtRatio * 105n / 100n); // 允许 5% 误差
  const swapTargetData = encodeSwapData(flashLoanAmount);
  
  const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(
    ['bytes32', 'uint256', 'address', 'bytes'],
    [miscData, fxUSDAmount, SWAP_TARGET_ADDRESS, swapTargetData]
  );

  // 7. 授权 WRMB
  const wrmb = new ethers.Contract(WRMB_ADDRESS, ERC20_ABI, signer);
  await wrmb.approve(WRMB_ROUTER_ADDRESS, params.wrmbAmount);

  // 8. 执行开仓
  return router.openOrAddPositionFlashLoanV2(
    convertInParams,
    WSTETH_POOL_ADDRESS,
    0, // 新仓位
    flashLoanAmount,
    callbackData
  );
}

// 辅助函数：编码 miscData
function encodeMiscData(minDebtRatio: bigint, maxDebtRatio: bigint): string {
  // minDebtRatio 占低 60 位，maxDebtRatio 占接下来的 60 位
  const encoded = (maxDebtRatio << 60n) | minDebtRatio;
  return ethers.zeroPadValue(ethers.toBeHex(encoded), 32);
}
```

---

### 2. WRMB 平仓接口

#### 2.1 平仓并转换为 WRMB

**函数签名**:
```solidity
function closeOrRemovePositionFlashLoanV2(
    ConvertOutParams memory params,
    address pool,
    uint256 positionId,
    uint256 amountOut,
    uint256 borrowAmount,
    bytes calldata data
) external
```

**参数说明**:

| 参数 | 类型 | 说明 |
|------|------|------|
| `params` | `ConvertOutParams` | 输出代币转换参数 |
| `pool` | `address` | 资金池地址 |
| `positionId` | `uint256` | 仓位 ID |
| `amountOut` | `uint256` | 要提取的抵押品数量 |
| `borrowAmount` | `uint256` | 闪电贷借入数量 |
| `data` | `bytes` | 回调数据 |

**ConvertOutParams 结构**:
```solidity
struct ConvertOutParams {
    address tokenOut;     // 输出代币地址（WRMB）
    address converter;    // 转换器合约地址
    uint256 encodings;    // MultiPathConverter 编码
    uint256[] routes;     // 转换路由
    uint256 minOut;       // 最小输出数量
    bytes signature;      // 可选签名数据
}
```

#### 2.2 TypeScript 调用示例

```typescript
interface ClosePositionParams {
  positionId: bigint;           // 仓位 ID
  collateralToWithdraw: bigint; // 要提取的抵押品数量（type(uint256).max 表示全部）
  debtToRepay: bigint;          // 要偿还的债务（type(uint256).max 表示全部）
  slippageTolerance: number;    // 滑点容忍度
}

async function closePositionToWRMB(
  signer: ethers.Signer,
  params: ClosePositionParams
): Promise<ethers.TransactionResponse> {
  const router = new ethers.Contract(WRMB_ROUTER_ADDRESS, WRMB_ROUTER_ABI, signer);
  const pool = new ethers.Contract(WSTETH_POOL_ADDRESS, POOL_ABI, signer);

  // 1. 获取仓位信息
  const [collateral, debt] = await pool.getPosition(params.positionId);
  
  const collateralToWithdraw = params.collateralToWithdraw === ethers.MaxUint256 
    ? collateral 
    : params.collateralToWithdraw;
  
  const debtToRepay = params.debtToRepay === ethers.MaxUint256 
    ? debt 
    : params.debtToRepay;

  // 2. 计算闪电贷数量（需要足够的抵押品来兑换 fxUSD 还债）
  const flashLoanAmount = await calculateFlashLoanForClose(debtToRepay);

  // 3. 计算预期 WRMB 输出
  const expectedWRMB = await estimateWstETHToWRMB(collateralToWithdraw - flashLoanAmount);
  const minWRMBOut = expectedWRMB * BigInt(Math.floor((1 - params.slippageTolerance) * 10000)) / 10000n;

  // 4. 准备 ConvertOutParams（抵押品 -> WRMB）
  const convertOutParams = {
    tokenOut: WRMB_ADDRESS,
    converter: MULTI_PATH_CONVERTER_ADDRESS,
    encodings: encodeMultiPathRoutes(),
    routes: getWstETHToWRMBRoutes(),
    minOut: minWRMBOut,
    signature: '0x'
  };

  // 5. 准备回调数据
  const miscData = encodeMiscData(0n, ethers.MaxUint256);
  const swapData = encodeSwapData(flashLoanAmount);
  
  const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(
    ['bytes32', 'uint256', 'address', 'bytes'],
    [miscData, debtToRepay, SWAP_TARGET_ADDRESS, swapData]
  );

  // 6. 授权仓位 NFT
  await pool.approve(WRMB_ROUTER_ADDRESS, params.positionId);

  // 7. 执行平仓
  return router.closeOrRemovePositionFlashLoanV2(
    convertOutParams,
    WSTETH_POOL_ADDRESS,
    params.positionId,
    collateralToWithdraw,
    flashLoanAmount,
    callbackData
  );
}
```

---

### 3. 查询接口

#### 3.1 获取仓位信息

```typescript
interface PositionInfo {
  positionId: bigint;
  collateral: bigint;      // 抵押品数量
  debt: bigint;            // 债务数量
  debtRatio: bigint;       // 当前债务比率
  liquidationPrice: bigint; // 清算价格
  healthFactor: bigint;    // 健康因子
}

async function getPositionInfo(
  provider: ethers.Provider,
  pool: string,
  positionId: bigint
): Promise<PositionInfo> {
  const poolContract = new ethers.Contract(pool, POOL_ABI, provider);
  
  const [collateral, debt] = await poolContract.getPosition(positionId);
  const debtRatio = await poolContract.getPositionDebtRatio(positionId);
  const collateralPrice = await poolContract.getCollateralPrice();
  
  // 计算清算价格
  const liquidationRatio = await poolContract.getLiquidationRatio();
  const liquidationPrice = (debt * 10n ** 18n) / (collateral * liquidationRatio / 10n ** 18n);
  
  // 计算健康因子
  const healthFactor = (collateral * collateralPrice * liquidationRatio) / (debt * 10n ** 36n);

  return {
    positionId,
    collateral,
    debt,
    debtRatio,
    liquidationPrice,
    healthFactor
  };
}
```

#### 3.2 获取池子信息

```typescript
interface PoolInfo {
  collateralToken: string;
  collateralPrice: bigint;
  totalCollateral: bigint;
  totalDebt: bigint;
  utilizationRate: bigint;
  borrowRate: bigint;
  collateralCapacity: bigint;
  debtCapacity: bigint;
}

async function getPoolInfo(
  provider: ethers.Provider,
  pool: string
): Promise<PoolInfo> {
  const poolContract = new ethers.Contract(pool, POOL_ABI, provider);
  const poolManager = new ethers.Contract(POOL_MANAGER_ADDRESS, POOL_MANAGER_ABI, provider);

  const collateralToken = await poolContract.collateralToken();
  const collateralPrice = await poolContract.getCollateralPrice();
  const [totalCollateral, totalDebt] = await poolContract.getTotalPosition();
  
  const config = await poolManager.getPoolConfig(pool);

  return {
    collateralToken,
    collateralPrice,
    totalCollateral,
    totalDebt,
    utilizationRate: totalDebt * 10n ** 18n / config.debtCapacity,
    borrowRate: await poolContract.getBorrowRate(),
    collateralCapacity: config.collateralCapacity,
    debtCapacity: config.debtCapacity
  };
}
```

#### 3.3 获取用户仓位列表

```typescript
async function getUserPositions(
  provider: ethers.Provider,
  pool: string,
  user: string
): Promise<bigint[]> {
  const poolContract = new ethers.Contract(pool, POOL_ABI, provider);
  
  // Pool 合约是 ERC721，获取用户持有的 NFT
  const balance = await poolContract.balanceOf(user);
  const positions: bigint[] = [];
  
  for (let i = 0n; i < balance; i++) {
    const tokenId = await poolContract.tokenOfOwnerByIndex(user, i);
    positions.push(tokenId);
  }
  
  return positions;
}
```

---

### 4. 价格预估接口

#### 4.1 WRMB -> 抵押品预估

```typescript
async function estimateWRMBToCollateral(
  provider: ethers.Provider,
  wrmbAmount: bigint,
  collateralToken: string
): Promise<{
  expectedOutput: bigint;
  priceImpact: bigint;
  route: string[];
}> {
  const quoter = new ethers.Contract(UNISWAP_QUOTER_ADDRESS, QUOTER_ABI, provider);
  
  // WRMB -> WETH -> collateralToken 路径
  const path = ethers.solidityPacked(
    ['address', 'uint24', 'address', 'uint24', 'address'],
    [WRMB_ADDRESS, 3000, WETH_ADDRESS, 3000, collateralToken]
  );

  const expectedOutput = await quoter.quoteExactInput.staticCall(path, wrmbAmount);
  
  // 计算价格影响
  const spotPrice = await getSpotPrice(WRMB_ADDRESS, collateralToken);
  const executionPrice = (wrmbAmount * 10n ** 18n) / expectedOutput;
  const priceImpact = ((executionPrice - spotPrice) * 10000n) / spotPrice;

  return {
    expectedOutput,
    priceImpact,
    route: [WRMB_ADDRESS, WETH_ADDRESS, collateralToken]
  };
}
```

#### 4.2 开仓预估

```typescript
interface OpenPositionEstimate {
  totalCollateral: bigint;      // 总抵押品
  expectedDebt: bigint;         // 预期债务
  expectedDebtRatio: bigint;    // 预期债务比率
  flashLoanAmount: bigint;      // 闪电贷数量
  flashLoanFee: bigint;         // 闪电贷费用
  estimatedGas: bigint;         // 预估 Gas
}

async function estimateOpenPosition(
  provider: ethers.Provider,
  wrmbAmount: bigint,
  leverage: number,
  targetDebtRatio: bigint
): Promise<OpenPositionEstimate> {
  // 1. 预估 WRMB -> 抵押品
  const { expectedOutput: collateralFromWRMB } = await estimateWRMBToCollateral(
    provider, wrmbAmount, WSTETH_ADDRESS
  );

  // 2. 计算闪电贷数量
  const flashLoanAmount = collateralFromWRMB * BigInt(leverage - 1);
  const totalCollateral = collateralFromWRMB + flashLoanAmount;

  // 3. 计算债务
  const collateralPrice = await getCollateralPrice(provider);
  const expectedDebt = (totalCollateral * collateralPrice * targetDebtRatio) / (10n ** 36n);

  // 4. 获取闪电贷费用
  const flashLoanProvider = new ethers.Contract(
    FLASH_LOAN_PROVIDER_ADDRESS, 
    FLASH_LOAN_PROVIDER_ABI, 
    provider
  );
  const feeRate = await flashLoanProvider.flashLoanFeeRate();
  const flashLoanFee = (flashLoanAmount * feeRate) / 10000n;

  // 5. 预估 Gas
  const estimatedGas = 500000n; // 基础估算，实际应该通过 estimateGas 获取

  return {
    totalCollateral,
    expectedDebt,
    expectedDebtRatio: targetDebtRatio,
    flashLoanAmount,
    flashLoanFee,
    estimatedGas
  };
}
```

---

### 5. 事件监听

#### 5.1 开仓事件

```typescript
// 事件签名
event OpenOrAdd(
    address indexed pool,
    uint256 indexed position,
    address indexed recipient,
    uint256 colls,
    uint256 debts,
    uint256 borrows
);

// 监听示例
function listenOpenPositionEvents(
  provider: ethers.Provider,
  callback: (event: OpenPositionEvent) => void
) {
  const router = new ethers.Contract(WRMB_ROUTER_ADDRESS, WRMB_ROUTER_ABI, provider);
  
  router.on('OpenOrAdd', (pool, position, recipient, colls, debts, borrows, event) => {
    callback({
      pool,
      positionId: position,
      recipient,
      collateral: colls,
      debt: debts,
      flashLoanAmount: borrows,
      transactionHash: event.log.transactionHash,
      blockNumber: event.log.blockNumber
    });
  });
}
```

#### 5.2 平仓事件

```typescript
// 事件签名
event CloseOrRemove(
    address indexed pool,
    uint256 indexed position,
    address indexed recipient,
    uint256 colls,
    uint256 debts,
    uint256 borrows
);

// 监听示例
function listenClosePositionEvents(
  provider: ethers.Provider,
  callback: (event: ClosePositionEvent) => void
) {
  const router = new ethers.Contract(WRMB_ROUTER_ADDRESS, WRMB_ROUTER_ABI, provider);
  
  router.on('CloseOrRemove', (pool, position, recipient, colls, debts, borrows, event) => {
    callback({
      pool,
      positionId: position,
      recipient,
      collateralWithdrawn: colls,
      debtRepaid: debts,
      flashLoanAmount: borrows,
      transactionHash: event.log.transactionHash,
      blockNumber: event.log.blockNumber
    });
  });
}
```

---

## 错误处理

### 常见错误码

| 错误 | 说明 | 解决方案 |
|------|------|----------|
| `ErrorInsufficientAmountSwapped` | 兑换输出不足 | 增加滑点容忍度或减少交易量 |
| `ErrorDebtRatioOutOfRange` | 债务比率超出范围 | 调整目标债务比率 |
| `ErrorTargetNotApproved` | 交换目标未批准 | 联系管理员添加目标 |
| `ErrorInsufficientOutput` | 输出代币不足 | 检查流动性或调整参数 |
| `ErrorNotFromSelf` | 非法回调调用 | 内部错误，检查交易构造 |
| `ReentrancyGuardReentrantCall` | 重入攻击 | 检查调用顺序 |

### 错误处理示例

```typescript
async function safeOpenPosition(params: OpenPositionParams) {
  try {
    const tx = await openPositionWithWRMB(signer, params);
    const receipt = await tx.wait();
    return { success: true, receipt };
  } catch (error: any) {
    // 解析错误
    if (error.reason?.includes('ErrorInsufficientAmountSwapped')) {
      return { 
        success: false, 
        error: 'INSUFFICIENT_SWAP_OUTPUT',
        message: '兑换输出不足，请增加滑点容忍度'
      };
    }
    if (error.reason?.includes('ErrorDebtRatioOutOfRange')) {
      return {
        success: false,
        error: 'DEBT_RATIO_OUT_OF_RANGE',
        message: '债务比率超出允许范围'
      };
    }
    // 其他错误
    return {
      success: false,
      error: 'UNKNOWN_ERROR',
      message: error.message
    };
  }
}
```

---

## ABI 文件

### 主要合约 ABI

ABI 文件位于 `artifacts-foundry/` 目录：

- `PositionOperateFlashLoanFacetV2.sol/PositionOperateFlashLoanFacetV2.json`
- `WRMBPositionOperateFacet.sol/WRMBPositionOperateFacet.json`
- `UniswapV3SwapRouter.sol/UniswapV3SwapRouter.json`
- `SepoliaFlashLoanProvider.sol/SepoliaFlashLoanProvider.json`

### 导出 ABI

```bash
# 编译合约
forge build

# ABI 文件位置
ls artifacts-foundry/PositionOperateFlashLoanFacetV2.sol/
```

---

## 测试网水龙头

### Sepolia ETH
- https://sepoliafaucet.com/
- https://www.alchemy.com/faucets/ethereum-sepolia

### 测试代币铸造

```typescript
// 铸造测试 WRMB
const wrmb = new ethers.Contract(WRMB_ADDRESS, MOCK_ERC20_ABI, signer);
await wrmb.mint(userAddress, ethers.parseEther('10000'));

// 铸造测试 wstETH
const wstETH = new ethers.Contract(WSTETH_ADDRESS, MOCK_ERC20_ABI, signer);
await wstETH.mint(userAddress, ethers.parseEther('10'));
```

---

## 联系方式

如有问题，请联系开发团队或在 GitHub 提交 Issue。
