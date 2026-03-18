# 快速开始指南

5 分钟快速上手 Flash Close Position 合约。

## 🚀 快速开始

### 1. 安装依赖

```bash
# 安装 Foundry（如果还没有）
curl -L https://foundry.paradigm.xyz | bash
foundryup

# 安装项目依赖
forge install OpenZeppelin/openzeppelin-contracts
```

### 2. 编译合约

```bash
forge build
```

### 3. 运行测试

```bash
forge test
```

### 4. 部署合约

```bash
# 设置环境变量
export PRIVATE_KEY=your_private_key
export MORPHO_ADDRESS=0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb
export POOL_MANAGER_ADDRESS=0x...
export FXUSD_ADDRESS=0x...
export REVENUE_POOL_ADDRESS=0x...
export NETWORK=sepolia

# 部署
forge script scripts/Deploy.s.sol:DeployFlashClosePosition \
  --rpc-url sepolia \
  --broadcast \
  -vvv
```

## 📝 基本使用

### 完全平仓

```solidity
// 1. 批准 NFT 转移
IERC721(pool).approve(flashCloseAddress, positionId);

// 2. 计算参数
(uint256 collateral, uint256 debt) = IPool(pool).getPosition(positionId);
uint256 borrowAmount = calculateBorrowAmount(collateral, debt);
uint256 minFxUSDOut = debt * 99 / 100; // 1% 滑点

// 3. 执行平仓
IFlashClosePosition(flashCloseAddress).closePosition(
    pool,
    positionId,
    borrowAmount,
    swapTarget,
    minFxUSDOut
);
```

### 部分平仓

```solidity
IFlashClosePosition(flashCloseAddress).partiallyClosePosition(
    pool,
    positionId,
    collateralToWithdraw,
    debtToRepay,
    borrowAmount,
    swapTarget,
    minFxUSDOut
);
```

## 🔗 相关文档

- [完整文档](./README.md)
- [API 参考](./API.md)
- [使用示例](./EXAMPLES.md)
- [安全文档](./SECURITY.md)

## 💡 下一步

1. 阅读 [README.md](./README.md) 了解完整功能
2. 查看 [EXAMPLES.md](./EXAMPLES.md) 学习更多用法
3. 参考 [API.md](./API.md) 了解所有接口
4. 阅读 [SECURITY.md](./SECURITY.md) 了解安全最佳实践


