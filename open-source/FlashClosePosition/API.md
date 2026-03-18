# Flash Close Position - API 参考

完整的 API 文档，包含所有函数、事件和错误。

## 📋 目录

- [合约接口](#合约接口)
- [函数说明](#函数说明)
- [事件说明](#事件说明)
- [错误说明](#错误说明)

## 🔌 合约接口

### IFlashClosePosition

```solidity
interface IFlashClosePosition {
    function closePosition(
        address pool,
        uint256 positionId,
        uint256 borrowAmount,
        address swapTarget,
        uint256 minFxUSDOut
    ) external;

    function partiallyClosePosition(
        address pool,
        uint256 positionId,
        uint256 collateralToWithdraw,
        uint256 debtToRepay,
        uint256 borrowAmount,
        address swapTarget,
        uint256 minFxUSDOut
    ) external;
}
```

## 📖 函数说明

### closePosition

完全平仓函数，关闭整个仓位。

```solidity
function closePosition(
    address pool,
    uint256 positionId,
    uint256 borrowAmount,
    address swapTarget,
    uint256 minFxUSDOut
) external nonReentrant
```

**参数：**
- `pool` (address): 资金池地址
- `positionId` (uint256): 仓位 ID
- `borrowAmount` (uint256): 闪电贷借入的抵押品数量
- `swapTarget` (address): 交换目标合约地址
- `minFxUSDOut` (uint256): 最小 fxUSD 输出数量（滑点保护）

**要求：**
- 调用者必须是仓位 NFT 的所有者
- 仓位必须有抵押品或债务
- 必须预先批准合约转移仓位 NFT

**事件：**
- `PositionClosed`

### partiallyClosePosition

部分平仓函数，部分偿还债务并提取部分抵押品。

```solidity
function partiallyClosePosition(
    address pool,
    uint256 positionId,
    uint256 collateralToWithdraw,
    uint256 debtToRepay,
    uint256 borrowAmount,
    address swapTarget,
    uint256 minFxUSDOut
) external nonReentrant
```

**参数：**
- `pool` (address): 资金池地址
- `positionId` (uint256): 仓位 ID
- `collateralToWithdraw` (uint256): 要提取的抵押品数量
- `debtToRepay` (uint256): 要偿还的债务数量
- `borrowAmount` (uint256): 闪电贷借入的抵押品数量
- `swapTarget` (address): 交换目标合约地址
- `minFxUSDOut` (uint256): 最小 fxUSD 输出数量

**要求：**
- 调用者必须是仓位 NFT 的所有者
- `collateralToWithdraw` <= 当前抵押品
- `debtToRepay` <= 当前债务
- 必须预先批准合约转移仓位 NFT

**事件：**
- `PositionPartiallyClosed`

### onMorphoFlashLoan

Morpho 闪电贷回调函数（内部使用）。

```solidity
function onMorphoFlashLoan(
    uint256 assets,
    bytes calldata data
) external
```

**参数：**
- `assets` (uint256): 借入的资产数量
- `data` (bytes): 编码的回调数据

**要求：**
- 只能由 Morpho 合约调用

## 📢 事件说明

### PositionClosed

完全平仓时触发。

```solidity
event PositionClosed(
    address indexed pool,
    uint256 indexed positionId,
    address indexed user,
    uint256 collateralWithdrawn,
    uint256 debtRepaid,
    uint256 flashLoanAmount
);
```

**参数：**
- `pool`: 资金池地址（indexed）
- `positionId`: 仓位 ID（indexed）
- `user`: 用户地址（indexed）
- `collateralWithdrawn`: 提取的抵押品数量
- `debtRepaid`: 偿还的债务数量
- `flashLoanAmount`: 闪电贷金额

### PositionPartiallyClosed

部分平仓时触发。

```solidity
event PositionPartiallyClosed(
    address indexed pool,
    uint256 indexed positionId,
    address indexed user,
    uint256 collateralWithdrawn,
    uint256 debtRepaid,
    uint256 remainingCollateral,
    uint256 remainingDebt
);
```

**参数：**
- `pool`: 资金池地址（indexed）
- `positionId`: 仓位 ID（indexed）
- `user`: 用户地址（indexed）
- `collateralWithdrawn`: 提取的抵押品数量
- `debtRepaid`: 偿还的债务数量
- `remainingCollateral`: 剩余抵押品数量
- `remainingDebt`: 剩余债务数量

## ❌ 错误说明

### ErrorNotFromMorpho

当闪电贷回调不是来自 Morpho 合约时抛出。

```solidity
error ErrorNotFromMorpho();
```

### ErrorInsufficientSwapOutput

当交换输出的 fxUSD 数量不足时抛出。

```solidity
error ErrorInsufficientSwapOutput();
```

### ErrorInvalidPosition

当仓位无效时抛出。

```solidity
error ErrorInvalidPosition();
```

### ErrorInvalidAmount

当金额无效时抛出。

```solidity
error ErrorInvalidAmount();
```

### ErrorUnauthorized

当操作未授权时抛出。

```solidity
error ErrorUnauthorized();
```

## 🔧 辅助函数

### 计算闪电贷金额

```solidity
function calculateBorrowAmount(
    uint256 collateral,
    uint256 debt
) public pure returns (uint256) {
    // 假设 1 抵押品 = 3000 USD
    uint256 needed = (debt * 1e18) / (3000 * 1e18);
    return needed > collateral ? needed : collateral;
}
```

### 计算滑点保护

```solidity
function calculateMinFxUSDOut(
    uint256 debt,
    uint256 slippageBps // 基点，例如 100 = 1%
) public pure returns (uint256) {
    return debt * (10000 - slippageBps) / 10000;
}
```

## 📊 状态变量

### morpho

Morpho 闪电贷协议地址（immutable）。

```solidity
address public immutable morpho;
```

### poolManager

池管理器地址（immutable）。

```solidity
address public immutable poolManager;
```

### fxUSD

fxUSD 代币地址（immutable）。

```solidity
address public immutable fxUSD;
```

### revenuePool

收益池地址（可更新）。

```solidity
address public revenuePool;
```

## 🔐 安全特性

### 重入保护

所有公共函数都使用 `nonReentrant` 修饰符。

### 访问控制

- 只有仓位所有者可以平仓
- 只有 Morpho 可以调用回调函数

### 输入验证

所有输入参数都经过验证，防止无效操作。

## 📝 使用示例

详细的使用示例请参考 [EXAMPLES.md](./EXAMPLES.md)。


