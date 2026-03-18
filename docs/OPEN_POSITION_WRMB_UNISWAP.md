# 使用 WRMB 通过 Uniswap 路由开仓功能

## 概述

本文档说明如何使用 WRMB（Wrapped RMB）代币通过 Uniswap 路由在 Sepolia 测试网上开仓。该功能支持通过 Uniswap 将 WRMB 兑换为 wstETH，然后使用闪电贷开仓。

## 功能特点

- ✅ **WRMB 代币支持**：支持使用 WRMB 作为开仓代币
- ✅ **Uniswap 路由**：通过 Uniswap 将 WRMB 兑换为 wstETH
- ✅ **闪电贷开仓**：使用闪电贷增加杠杆
- ✅ **Sepolia 支持**：完全支持 Sepolia 测试网

## 开仓流程

```
用户提供 WRMB 代币
    ↓
1. 通过 Uniswap 将 WRMB 兑换为 wstETH
    ↓
2. 从 Morpho 借入额外的 wstETH（闪电贷）
    ↓
3. 在回调函数中：
   - 使用 wstETH 作为抵押品开仓
   - 借出 fxUSD
   - 将 fxUSD 兑换为 wstETH 偿还闪电贷
    ↓
4. 偿还闪电贷（Morpho 自动扣除）
    ↓
5. 将多余的抵押品转入收益池
```

## 合约地址

### Sepolia 测试网

| 合约名称 | 地址 | 说明 |
|---------|------|------|
| PoolManager | `0x751e5ba2FB508bba6c6D509fd93d610b92729F97` | 池管理器 |
| WstETHPool | `0x5b15D8873a1D528B922D84Fde64941131eC54A10` | wstETH 资金池 |
| FxUSD | `0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17` | fxUSD 代币 |
| MockWstETH | `0x4709649873e9EE62B3330cFb35F35c1EB5051B08` | 模拟 wstETH 代币 |
| RevenuePool | `0x51f5Ef43B13e1c61c78Ee5D785C1749083B8916c` | 收益池 |
| Morpho Blue | `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb` | Morpho 闪电贷协议 |

## 使用方法

### 执行开仓脚本

```bash
# 设置环境变量
export PRIVATE_KEY=your_private_key

# 执行开仓脚本
forge script script/OpenPositionWithWRMBUniswap.s.sol:OpenPositionWithWRMBUniswap \
  --rpc-url sepolia \
  --broadcast \
  -vvv
```

脚本会自动：
1. 部署 WRMB MockToken
2. 部署 MockUniswapRouter（用于 WRMB -> wstETH 交换）
3. 部署 SwapTargetForOpen（用于 fxUSD -> wstETH 交换）
4. 部署 OpenPositionRouter
5. 配置所有必要的授权和余额
6. 执行开仓操作
7. 验证开仓结果

## 参数说明

### openOrAddPositionFlashLoanV2 参数

| 参数 | 类型 | 说明 |
|------|------|------|
| `params` | `ConvertInParams` | 输入代币转换参数（WRMB -> wstETH） |
| `pool` | `address` | 资金池地址 |
| `positionId` | `uint256` | 仓位 ID（0 表示新开仓） |
| `borrowAmount` | `uint256` | 闪电贷借入的抵押品数量 |
| `data` | `bytes` | 回调数据（编码的 miscData, fxUSDAmount, swapTarget, swapData） |

### ConvertInParams 结构

```solidity
struct ConvertInParams {
    address tokenIn;      // WRMB 代币地址
    uint256 amount;       // WRMB 数量
    address target;        // Uniswap 路由地址
    bytes data;           // Uniswap swapExactTokensForTokens 调用数据
    uint256 minOut;       // 最小输出 wstETH 数量
    bytes signature;      // 可选签名
}
```

### 回调数据格式

```solidity
bytes memory data = abi.encode(
    bytes32 miscData,      // 债务比率范围（minRatio << 60 | maxRatio）
    uint256 fxUSDAmount,   // 需要借出的 fxUSD 数量
    address swapTarget,    // 交换目标合约地址（fxUSD -> wstETH）
    bytes swapData         // 交换数据（通常编码期望返回的 wstETH 数量）
);
```

## WRMB 代币信息

- **名称**: Wrapped RMB
- **符号**: WRMB
- **小数位**: 18
- **交换比率**: 1 WRMB = 0.001 wstETH（测试环境）

## Uniswap 路由

### WRMB -> wstETH 路由

脚本使用 `MockUniswapRouter` 模拟 Uniswap 的交换功能：

```solidity
// 交换路径
address[] memory path = [wrmb, wstETH];

// 执行交换
uniswapRouter.swapExactTokensForTokens(
    wrmbAmount,      // 输入的 WRMB 数量
    minWstETHOut,    // 最小输出的 wstETH 数量
    path,            // 交换路径
    routerAddress,   // 接收者（Router）
    deadline         // 截止时间
);
```

## 闪电贷支持

### Morpho Blue 地址

- **主网**: `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`
- **Sepolia**: `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`（相同地址）

如果 Sepolia 上没有部署真实的 Morpho，脚本会自动部署 `MockMorpho` 作为替代。

## 计算示例

### 开仓计算

假设：
- WRMB 数量：10,000 WRMB
- 杠杆倍数：3x
- 目标债务比率：66.67%
- wstETH 价格：$3,000

计算过程：
1. WRMB -> wstETH: 10,000 WRMB × 0.001 = 10 wstETH
2. 总抵押品: 10 wstETH × 3 = 30 wstETH
3. 闪电贷金额: 30 - 10 = 20 wstETH
4. 总抵押品价值: 30 wstETH × $3,000 = $90,000
5. 债务金额: $90,000 × 66.67% = $60,000 fxUSD

## 注意事项

### 1. 交换滑点

在通过 Uniswap 交换时，可能存在价格滑点。建议设置合理的 `minOut` 参数。

### 2. 闪电贷费用

使用 Morpho 闪电贷需要支付费用，费用会在开仓过程中自动扣除。

### 3. 债务比率检查

开仓后，仓位的债务比率必须在 `[minDebtRatio, maxDebtRatio]` 范围内，否则交易会失败。

### 4. Gas 费用

开仓操作涉及多个步骤，Gas 消耗较高，建议设置足够的 Gas Limit。

## 故障排除

### 1. 开仓失败：交换数量不足

**错误**：`UniswapV2Router: INSUFFICIENT_OUTPUT_AMOUNT`

**原因**：WRMB 兑换为 wstETH 的数量不足

**解决**：
- 增加 `minOut` 的滑点容忍度
- 或调整交换比率

### 2. 开仓失败：债务比率超出范围

**错误**：`ErrorDebtRatioOutOfRange`

**原因**：开仓后债务比率不在允许范围内

**解决**：
- 调整 `fxUSDAmount`（借出的 fxUSD 数量）
- 或调整 `miscData` 中的债务比率范围

### 3. 开仓失败：未授权目标

**错误**：`ErrorTargetNotApproved`

**原因**：Uniswap 路由或交换目标未在 Router 中授权

**解决**：
- 确保脚本中已调用 `router.approveTarget()`

### 4. 闪电贷失败

**错误**：Morpho 相关错误

**原因**：Morpho 余额不足或地址不正确

**解决**：
- 检查 Morpho 地址是否正确
- 确保 Morpho 有足够的代币余额（如果是 MockMorpho）

## 相关合约

- `PositionOperateFlashLoanFacetV2.sol` - 闪电贷开仓功能的主要实现
- `MockUniswapRouter.sol` - 模拟 Uniswap 路由合约
- `SwapTargetForOpen.sol` - fxUSD -> wstETH 交换目标
- `MorphoFlashLoanFacetBase.sol` - Morpho 闪电贷基础功能

## 参考文档

- [Flash Open Position 文档](./FlashOpenPosition.md)
- [Close Position Sepolia 文档](./CLOSE_POSITION_SEPOLIA.md)
- [PoolManager 操作文档](./PoolManager.md)

