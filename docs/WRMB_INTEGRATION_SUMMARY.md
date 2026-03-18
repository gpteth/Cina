# WRMB 集成总结文档

## 概述

本次更新实现了以下功能：

1. **闪兑走 Uniswap 路由增加 WRMB 作为开仓、平仓**
2. **闪电贷模块增加支持 Sepolia**
3. **链上合约代码开源**
4. **生成前端工程师对接需要用到接口参数需求文档**

## 新增合约

### 1. UniswapV3SwapRouter
**路径**: `contracts/periphery/swap/UniswapV3SwapRouter.sol`

Uniswap V3 路由适配器，支持 WRMB 和其他代币的兑换。

**主要功能**:
- `swapExactInputSingle()` - 单跳兑换
- `swapExactInput()` - 多跳兑换
- `swapWRMBToCollateral()` - WRMB 兑换为抵押品（开仓用）
- `swapCollateralToWRMB()` - 抵押品兑换为 WRMB（平仓用）

### 2. SepoliaFlashLoanProvider
**路径**: `contracts/periphery/flashloan/SepoliaFlashLoanProvider.sol`

Sepolia 测试网闪电贷提供者，支持多种闪电贷来源。

**支持的闪电贷来源**:
- Morpho Blue（免费）
- Balancer（免费）
- Aave V3（0.05% 费用）

**主要功能**:
- `flashLoan()` - 自动选择最优来源的闪电贷
- `flashLoanFrom()` - 指定来源的闪电贷
- `maxFlashLoan()` - 获取最大可借数量
- `getAvailableLiquidity()` - 获取各来源的可用流动性

### 3. WRMBPositionOperateFacet
**路径**: `contracts/periphery/facets/WRMBPositionOperateFacet.sol`

WRMB 仓位操作门面合约，支持使用 WRMB 通过 Uniswap 路由进行开仓和平仓。

**主要功能**:
- `openPositionWithWRMB()` - 使用 WRMB 开仓
- `closePositionToWRMB()` - 平仓并转换为 WRMB

## 部署脚本

### DeployWRMBRouter
**路径**: `script/DeployWRMBRouter.s.sol`

部署 WRMB 路由器和相关合约到 Sepolia。

**部署命令**:
```bash
forge script script/DeployWRMBRouter.s.sol:DeployWRMBRouter \
  --rpc-url sepolia \
  --broadcast \
  --verify \
  -vvv
```

## 前端对接文档

### 1. API 集成文档
**路径**: `docs/FRONTEND_API_INTEGRATION.md`

包含：
- 网络配置
- 合约地址
- 开仓/平仓接口详细说明
- TypeScript 调用示例
- 查询接口
- 价格预估接口
- 事件监听
- 错误处理

### 2. TypeScript SDK
**路径**: `frontend-export/sdk/`

- `types.ts` - 类型定义
- `FxProtocolSDK.ts` - SDK 主类
- `index.ts` - 导出文件

### 3. 使用示例
**路径**: `frontend-export/examples/usage.ts`

包含开仓、平仓、查询、事件监听的完整示例。

## 合约验证文档

**路径**: `docs/CONTRACT_VERIFICATION.md`

包含：
- Etherscan API Key 获取
- 验证命令
- 批量验证脚本
- 常见问题解决

## 关键接口参数

### 开仓接口 (openOrAddPositionFlashLoanV2)

```typescript
interface OpenPositionParams {
  // ConvertInParams
  tokenIn: string;      // WRMB 地址
  amount: bigint;       // WRMB 数量
  target: string;       // Uniswap Router 地址
  data: bytes;          // Uniswap 调用数据
  minOut: bigint;       // 最小抵押品输出
  
  // 其他参数
  pool: string;         // 资金池地址
  positionId: bigint;   // 仓位 ID（0 = 新开仓）
  borrowAmount: bigint; // 闪电贷数量
  
  // 回调数据
  miscData: bytes32;    // 债务比率范围
  fxUSDAmount: bigint;  // 借入的 fxUSD 数量
  swapTarget: string;   // fxUSD -> 抵押品交换目标
  swapData: bytes;      // 交换调用数据
}
```

### 平仓接口 (closeOrRemovePositionFlashLoanV2)

```typescript
interface ClosePositionParams {
  // ConvertOutParams
  tokenOut: string;     // WRMB 地址
  converter: string;    // 转换器地址
  encodings: bigint;    // 路由编码
  routes: bigint[];     // 路由数组
  minOut: bigint;       // 最小 WRMB 输出
  
  // 其他参数
  pool: string;         // 资金池地址
  positionId: bigint;   // 仓位 ID
  amountOut: bigint;    // 提取的抵押品数量
  borrowAmount: bigint; // 闪电贷数量
  
  // 回调数据
  miscData: bytes32;    // 债务比率范围
  fxUSDAmount: bigint;  // 偿还的 fxUSD 数量
  swapTarget: string;   // 抵押品 -> fxUSD 交换目标
  swapData: bytes;      // 交换调用数据
}
```

## Sepolia 测试网地址

| 合约 | 地址 |
|------|------|
| PoolManager | 0x751e5ba2FB508bba6c6D509fd93d610b92729F97 |
| FxUSD | 0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17 |
| WstETHPool | 0x5b15D8873a1D528B922D84Fde64941131eC54A10 |
| MockWstETH | 0x4709649873e9EE62B3330cFb35F35c1EB5051B08 |
| WRMB | 0xf073A475a9BAB7e82b4B45587703D03b7EF82984 |
| Uniswap V3 Router | 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E |
| Morpho Blue | 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb |

## 开仓流程图

```
用户 WRMB
    │
    ▼
┌─────────────────┐
│ Uniswap V3      │  WRMB -> wstETH
│ SwapRouter      │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ Morpho Blue     │  借入额外 wstETH
│ Flash Loan      │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ PoolManager     │  存入 wstETH，借出 fxUSD
│ operate()       │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ Uniswap V3      │  fxUSD -> wstETH
│ SwapRouter      │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ Morpho Blue     │  偿还闪电贷
│ Repay           │
└─────────────────┘
```

## 平仓流程图

```
用户仓位 NFT
    │
    ▼
┌─────────────────┐
│ Morpho Blue     │  借入 wstETH
│ Flash Loan      │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ Uniswap V3      │  wstETH -> fxUSD
│ SwapRouter      │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ PoolManager     │  还债，取出 wstETH
│ operate()       │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ Morpho Blue     │  偿还闪电贷
│ Repay           │
└────────┬────────┘
         │
         ▼
┌─────────────────┐
│ Uniswap V3      │  剩余 wstETH -> WRMB
│ SwapRouter      │
└────────┬────────┘
         │
         ▼
    用户收到 WRMB
```

## 下一步

1. 部署新合约到 Sepolia
2. 在 Etherscan 上验证合约
3. 更新前端集成
4. 进行端到端测试
