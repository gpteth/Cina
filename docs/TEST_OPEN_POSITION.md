# 开仓交易测试指南

本文档说明如何使用提供的代币地址进行开仓交易测试。

## 测试代币地址

```
WRMB:   0x795751385C9aB8F832fdA7f69A83e3804eE1d7F3
USDT:   0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737
CINA:   0xAD87E2353a23fefC6156aA9FC1d1C4258e00E193
WBTC:   0x29f2d40b0605204364af54ec677bd022da425d03
wstETH: 0x4709649873e9ee62b3330cfb35f35c1eb5051b08
```

## 前置条件

1. 确保 Sepolia 测试网已部署相关合约
2. 设置环境变量 `PRIVATE_KEY`
3. 确保账户有足够的测试代币

## 测试脚本

### 1. 普通开仓测试 (`TestOpenPositionWithTokens.s.sol`)

使用已有代币直接开仓，无需闪电贷。

**运行命令：**
```bash
forge script script/TestOpenPositionWithTokens.s.sol \
  --rpc-url $SEPOLIA_RPC_URL \
  --broadcast \
  -vvv
```

**测试流程：**
1. 打印各代币余额
2. 使用 WSTETH 开仓（1 WSTETH 抵押，借 1800 FxUSD）
3. 查询仓位信息
4. 打印最终余额

### 2. 闪电贷开仓测试 (`TestFlashOpenWithTokens.s.sol`)

使用闪电贷进行杠杆开仓。

**运行命令：**
```bash
forge script script/TestFlashOpenWithTokens.s.sol \
  --rpc-url $SEPOLIA_RPC_URL \
  --broadcast \
  -vvv
```

**测试流程：**
1. 部署 MockMorpho 和 SimpleFlashRouter
2. 部署 MockSwapTarget
3. 设置授权
4. 执行闪电开仓：
   - 初始抵押品：1 个单位
   - 闪电贷借入：5 个单位
   - 铸造 FxUSD：10000 个单位
5. 查询仓位信息

## 开仓额度限制说明

开仓有池级额度限制，在 `PoolManager.sol` 中实现：

### 1. 抵押品容量限制
- `collateralCapacity` - 最大允许的抵押品数量
- 当存入抵押品时检查：`balance > capacity` 则回滚

### 2. 债务容量限制
- `debtCapacity` - 最大允许的债务数量
- 当借款时检查：`balance > capacity` 则回滚

### 3. 空头借款容量限制
- `shortBorrowCapacityRatio` - 空头借款容量比率
- 用于限制空头池的借款额度

**查看池容量：**
```solidity
function getPoolInfo(address pool) external view returns (
    uint256 collateralCapacity,
    uint256 collateralBalance,
    uint256 rawCollateral,
    uint256 debtCapacity,
    uint256 debtBalance
)
```

**更新池容量（仅管理员）：**
```solidity
function updatePoolCapacity(
    address pool,
    uint96 collateralCapacity,
    uint96 debtCapacity
) external onlyRole(DEFAULT_ADMIN_ROLE)
```

## 开仓参数说明

### 普通开仓
```solidity
operate(
    pool,           // 池地址
    positionId,     // 0 表示新仓位
    collateralAmount, // 抵押品数量（正数）
    debtAmount,     // 借款数量（正数）
    useStable       // 是否使用稳定币还款
)
```

### 闪电贷开仓
```solidity
openOrAddPositionFlashLoanV2(
    convertParams,  // 转换参数
    pool,           // 池地址
    positionId,     // 0 表示新仓位
    borrowAmount,   // 闪电贷借款数量
    callbackData    // 回调数据
)
```

## 常见问题

### Q1: 开仓失败，提示 "ErrorBorrowPaused"
**A:** 借款功能已暂停，需要管理员解除暂停。

### Q2: 开仓失败，提示 "ErrorDebtExceedCapacity"
**A:** 超过池的债务容量限制，需要增加容量或等待其他人还款。

### Q3: 开仓失败，提示 "ErrorCollateralExceedCapacity"
**A:** 超过池的抵押品容量限制。

### Q4: 开仓失败，提示 "ErrorDebtRatioTooLarge"
**A:** 债务比率超过最大值，需要增加抵押品或减少借款。

### Q5: 开仓失败，提示 "ErrorDebtRatioTooSmall"
**A:** 债务比率低于最小值，需要减少抵押品或增加借款。

## 部署新的池子

如果要测试 WBTC 或 CINA，需要先部署对应的池子：

```bash
# 部署 WBTC 池
forge script script/DeployWBTCPool.s.sol \
  --rpc-url $SEPOLIA_RPC_URL \
  --broadcast \
  -vvv
```

或创建新的部署脚本：
```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockPriceOracle.sol";

contract DeployTokenPool is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        vm.startBroadcast(deployerPrivateKey);

        // 部署价格预言机
        MockPriceOracle oracle = new MockPriceOracle(
            50000e18,  // 价格
            45000e18, // 最低价格
            55000e18  // 最高价格
        );

        // 部署池子
        AaveFundingPool pool = new AaveFundingPool(
            poolManager,
            configuration
        );

        // 初始化池子
        pool.initialize(
            deployer,
            "Token Pool",
            "TOKEN",
            tokenAddress,
            address(oracle)
        );

        vm.stopBroadcast();
    }
}
```

## 安全注意事项

1. ⚠️ **仅在测试网上运行**
2. ⚠️ **确保 PRIVATE_KEY 安全**
3. ⚠️ **先验证小额交易**
4. ⚠️ **检查池容量是否充足**
5. ⚠️ **确认借款功能已启用**

## 参考文档

- `contracts/core/PoolManager.sol` - 池管理器
- `contracts/core/pool/BasePool.sol` - 基础池
- `contracts/periphery/facets/PositionOperateFacet.sol` - 仓位操作
- `contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol` - 闪电贷仓位操作
