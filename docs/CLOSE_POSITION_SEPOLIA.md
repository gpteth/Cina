# Sepolia 链上平仓功能使用指南

## 概述

本文档说明如何在 Sepolia 测试网上使用平仓功能。平仓功能支持通过闪电贷（Flash Loan）方式关闭或部分关闭杠杆仓位。

## 功能特点

- ✅ **闪电贷平仓**：无需预先持有 fxUSD，通过闪电贷借入抵押品，兑换为 fxUSD 后偿还债务
- ✅ **完全平仓**：一次性关闭整个仓位，偿还所有债务并提取所有抵押品
- ✅ **部分平仓**：部分偿还债务并提取部分抵押品，保持仓位继续存在
- ✅ **自动兑换**：支持将提取的抵押品自动兑换为其他代币

## 平仓流程

### 1. 闪电贷平仓流程

```
用户调用 closeOrRemovePositionFlashLoanV2
    ↓
1. 从 Morpho 借入抵押品代币（闪电贷）
    ↓
2. 在回调函数中：
   - 将抵押品代币兑换为 fxUSD
   - 将仓位 NFT 转移到路由器
   - 调用 PoolManager.operate() 偿还债务并提取抵押品
   - 将仓位 NFT 转回用户
    ↓
3. 偿还闪电贷（Morpho 自动扣除）
    ↓
4. 将剩余的抵押品兑换为目标代币并转给用户
    ↓
5. 将多余的 fxUSD 转入收益池
```

### 2. 直接平仓流程

如果用户已经持有足够的 fxUSD，可以直接调用 `PoolManager.operate()` 进行平仓：

```solidity
// 完全平仓
PoolManager.operate(pool, positionId, type(int256).min, type(int256).min);

// 部分平仓
PoolManager.operate(pool, positionId, -int256(collateralAmount), -int256(debtAmount));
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

## 使用方法

### 方法 1：使用测试脚本（推荐）

使用 `ClosePositionSepolia.s.sol` 脚本执行平仓：

```bash
# 设置环境变量
export PRIVATE_KEY=your_private_key

# 执行平仓脚本
forge script script/ClosePositionSepolia.s.sol:ClosePositionSepolia \
  --rpc-url sepolia \
  --broadcast \
  -vvv
```

脚本会自动：
1. 检查用户是否有现有仓位
2. 部署必要的合约（Router、SwapTarget、MockMorpho 等）
3. 执行平仓操作
4. 验证平仓结果

### 方法 2：直接调用合约

如果已经有部署好的 Router 合约，可以直接调用：

```solidity
// 准备参数
LibRouter.ConvertOutParams memory params = LibRouter.ConvertOutParams({
    tokenOut: collateralToken,  // 输出代币地址
    converter: address(0),
    encodings: 0,
    routes: new uint256[](0),
    minOut: 0,
    signature: ""
});

// 准备回调数据
bytes memory callbackData = abi.encode(
    miscData,        // 债务比率范围数据
    fxUSDAmount,     // 需要偿还的 fxUSD 数量
    swapTarget,      // 交换目标合约地址
    swapData         // 交换数据
);

// 执行平仓
router.closeOrRemovePositionFlashLoanV2(
    params,
    poolAddress,
    positionId,
    amountOut,       // 要提取的抵押品数量
    borrowAmount,   // 闪电贷借入的抵押品数量
    callbackData
);
```

## 参数说明

### closeOrRemovePositionFlashLoanV2 参数

| 参数 | 类型 | 说明 |
|------|------|------|
| `params` | `ConvertOutParams` | 输出代币转换参数 |
| `pool` | `address` | 资金池地址 |
| `positionId` | `uint256` | 仓位 ID |
| `amountOut` | `uint256` | 要提取的抵押品数量 |
| `borrowAmount` | `uint256` | 闪电贷借入的抵押品数量 |
| `data` | `bytes` | 回调数据（编码的 miscData, fxUSDAmount, swapTarget, swapData） |

### 回调数据格式

```solidity
bytes memory data = abi.encode(
    bytes32 miscData,      // 债务比率范围（minRatio << 60 | maxRatio）
    uint256 fxUSDAmount,    // 需要偿还的 fxUSD 数量
    address swapTarget,     // 交换目标合约地址
    bytes swapData          // 交换数据（通常编码期望返回的 fxUSD 数量）
);
```

## 完全平仓 vs 部分平仓

### 完全平仓

当 `fxUSDAmount >= maxFxUSD`（仓位的最大债务）时，会执行完全平仓：

```solidity
IPoolManager(poolManager).operate(
    pool, 
    position, 
    type(int256).min,  // 提取所有抵押品
    type(int256).min   // 偿还所有债务
);
```

### 部分平仓

当 `fxUSDAmount < maxFxUSD` 时，执行部分平仓：

```solidity
IPoolManager(poolManager).operate(
    pool, 
    position, 
    -int256(amount),      // 提取部分抵押品
    -int256(fxUSDAmount)  // 偿还部分债务
);
```

平仓后会检查债务比率是否在允许范围内。

## 注意事项

### 1. 闪电贷费用

使用 Morpho 闪电贷需要支付费用，费用会在平仓过程中自动扣除。

### 2. 交换滑点

在将抵押品兑换为 fxUSD 时，可能存在价格滑点。建议设置合理的 `minOut` 参数。

### 3. 债务比率检查

部分平仓后，仓位的债务比率必须在 `[minDebtRatio, maxDebtRatio]` 范围内，否则交易会失败。

### 4. 仓位 NFT

平仓过程中，仓位 NFT 会临时转移到 Router 合约，平仓完成后会转回给用户。

### 5. Gas 费用

平仓操作涉及多个步骤，Gas 消耗较高，建议设置足够的 Gas Limit。

## 故障排除

### 1. 平仓失败：债务比率超出范围

**错误**：`ErrorDebtRatioOutOfRange`

**原因**：部分平仓后，债务比率不在允许范围内

**解决**：
- 调整平仓数量，确保平仓后债务比率在范围内
- 或执行完全平仓

### 2. 平仓失败：交换数量不足

**错误**：`ErrorInsufficientAmountSwapped`

**原因**：抵押品兑换为 fxUSD 的数量不足

**解决**：
- 增加 `borrowAmount`（借入更多抵押品）
- 或调整交换目标合约的汇率

### 3. 平仓失败：未授权目标

**错误**：`ErrorTargetNotApproved`

**原因**：交换目标合约未在 Router 中授权

**解决**：
- 调用 `RouterManagementFacet.approveTarget()` 授权交换目标

### 4. 找不到仓位

**错误**：`Position not found`

**原因**：用户没有仓位或仓位 ID 不正确

**解决**：
- 检查用户是否有仓位 NFT
- 使用正确的仓位 ID

## 示例代码

### 完整平仓示例

```solidity
// 1. 获取仓位信息
(uint256 coll, uint256 debt) = pool.getPosition(positionId);

// 2. 计算闪电贷金额（需要足够的抵押品兑换 fxUSD）
uint256 borrowAmount = (debt * 1e18) / (ethPrice * 1e18); // 简化计算

// 3. 准备参数
LibRouter.ConvertOutParams memory params = LibRouter.ConvertOutParams({
    tokenOut: collateralToken,
    converter: address(0),
    encodings: 0,
    routes: new uint256[](0),
    minOut: 0,
    signature: ""
});

// 4. 准备回调数据
bytes memory swapData = abi.encode(debt);
bytes memory callbackData = abi.encode(
    bytes32(uint256(1e18) << 60), // maxRatio
    debt,
    swapTarget,
    swapData
);

// 5. 执行平仓
router.closeOrRemovePositionFlashLoanV2(
    params,
    pool,
    positionId,
    coll,
    borrowAmount,
    callbackData
);
```

## 相关合约

- `PositionOperateFlashLoanFacetV2.sol` - 闪电贷平仓功能的主要实现
- `BasePool.sol` - 基础池子合约，包含 `operate()` 函数
- `PoolManager.sol` - 池管理器，协调平仓操作
- `MorphoFlashLoanFacetBase.sol` - Morpho 闪电贷基础功能

## 参考文档

- [Flash Open Position 文档](./FlashOpenPosition.md)
- [PoolManager 操作文档](./PoolManager.md)
- [Diamond Router 部署指南](../DEPLOY_DIAMOND.md)

