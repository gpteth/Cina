# Flash Close Position - 闪电贷平仓合约

一个基于闪电贷（Flash Loan）的去中心化杠杆仓位平仓解决方案，支持完全平仓和部分平仓。

## 📋 目录

- [功能特点](#功能特点)
- [核心合约](#核心合约)
- [工作原理](#工作原理)
- [安装和使用](#安装和使用)
- [安全审计](#安全审计)
- [许可证](#许可证)

## ✨ 功能特点

- ✅ **闪电贷平仓**：无需预先持有 fxUSD，通过闪电贷借入抵押品，兑换为 fxUSD 后偿还债务
- ✅ **完全平仓**：一次性关闭整个仓位，偿还所有债务并提取所有抵押品
- ✅ **部分平仓**：部分偿还债务并提取部分抵押品，保持仓位继续存在
- ✅ **自动兑换**：支持将提取的抵押品自动兑换为其他代币
- ✅ **Gas 优化**：使用高效的闪电贷机制，最小化 Gas 消耗
- ✅ **安全可靠**：经过充分测试，包含重入保护和访问控制

## 📦 核心合约

### 1. PositionOperateFlashLoanFacetV2

主要的平仓功能合约，提供闪电贷平仓接口。

**核心函数：**
- `closeOrRemovePositionFlashLoanV2()` - 闪电贷平仓入口函数
- `onCloseOrRemovePositionFlashLoanV2()` - 闪电贷回调处理函数

### 2. ClosePositionRouter

用于 Sepolia 测试网的平仓路由器合约，集成了平仓和闪电贷回调功能。

### 3. SwapTargetForClose

交换目标合约，处理抵押品代币到 fxUSD 的交换。

## 🔧 工作原理

### 平仓流程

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

### 代码示例

```solidity
// 完全平仓
function closePosition(
    address pool,
    uint256 positionId,
    uint256 borrowAmount
) external {
    LibRouter.ConvertOutParams memory params = LibRouter.ConvertOutParams({
        tokenOut: collateralToken,
        converter: address(0),
        encodings: 0,
        routes: new uint256[](0),
        minOut: 0,
        signature: ""
    });
    
    bytes memory callbackData = abi.encode(
        miscData,
        fxUSDAmount,
        swapTarget,
        swapData
    );
    
    router.closeOrRemovePositionFlashLoanV2(
        params,
        pool,
        positionId,
        type(uint256).max, // 提取所有抵押品
        borrowAmount,
        callbackData
    );
}
```

## 🚀 安装和使用

### 安装依赖

```bash
npm install
# 或
yarn install
```

### 编译合约

```bash
forge build
```

### 运行测试

```bash
forge test
```

### 部署到测试网

```bash
forge script script/ClosePositionSepolia.s.sol:ClosePositionSepolia \
  --rpc-url sepolia \
  --broadcast \
  -vvv
```

## 🔒 安全审计

### 安全特性

1. **重入保护**：使用 `nonReentrant` 修饰符防止重入攻击
2. **访问控制**：使用 `onlyTopLevelCall` 和 `onlySelf` 修饰符
3. **溢出保护**：Solidity 0.8.26 自动检查整数溢出
4. **输入验证**：所有外部输入都经过验证

### 已知限制

- 需要预先批准路由器转移仓位 NFT
- 需要 SwapTarget 有足够的 fxUSD 余额（或通过其他方式获得）
- 受池容量限制，可能无法一次性完全平仓

## 📄 许可证

本项目采用 MIT 许可证。详见 [LICENSE](LICENSE) 文件。

## 🤝 贡献

欢迎提交 Issue 和 Pull Request！

## 📞 联系方式

如有问题或建议，请通过以下方式联系：
- GitHub Issues: [提交 Issue](https://github.com/your-repo/issues)
- Email: your-email@example.com

## 🙏 致谢

- [Morpho](https://morpho.org/) - 闪电贷协议
- [OpenZeppelin](https://openzeppelin.com/) - 安全合约库
- [Foundry](https://book.getfoundry.sh/) - 开发框架

---

**⚠️ 免责声明**：本合约仅供学习和研究使用。在生产环境使用前，请进行充分的安全审计和测试。


