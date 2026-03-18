# 快速开始指南

## 5 分钟快速上手

### 1. 环境准备

```bash
# 克隆项目
git clone https://github.com/your-repo/fx-protocol.git
cd fx-protocol

# 安装依赖
npm install
# 或
yarn install

# 安装 Foundry（如果未安装）
curl -L https://foundry.paradigm.xyz | bash
foundryup
```

### 2. 配置环境

```bash
# 复制环境文件
cp .env.example .env

# 编辑 .env 文件
# 设置以下变量：
# PRIVATE_KEY=your_private_key
# SEPOLIA_RPC_URL=https://sepolia.infura.io/v3/your_key
```

### 3. 编译合约

```bash
# 编译所有合约
forge build

# 检查编译结果
forge build --sizes
```

### 4. 运行测试

```bash
# 运行所有测试
forge test

# 运行特定测试
forge test --match-path "*WRMB*"

# 显示详细输出
forge test -vv
```

### 5. 部署到 Sepolia

```bash
# 部署脚本
forge script script/OpenPositionWithWRMBFlashLoan.s.sol:OpenPositionWithWRMBFlashLoan \
  --rpc-url sepolia \
  --broadcast

# 验证合约
forge verify-contract <ADDRESS> <CONTRACT_NAME> \
  --rpc-url sepolia
```

## 核心概念

### WRMB 代币
- **全名**: Wrapped RMB
- **精度**: 18 位小数
- **用途**: 作为开仓的输入代币

### 开仓流程
```
WRMB → Uniswap → wstETH → 闪电贷 → 开仓 → 借 fxUSD → 还款
```

### 关键参数

| 参数 | 说明 | 示例 |
|------|------|------|
| `wrmbAmount` | WRMB 输入数量 | 1000 ether |
| `flashLoanAmount` | 闪电贷数量 | 5 ether |
| `targetDebtRatio` | 目标债务比率 | 500000000000000000 (50%) |
| `swapFee` | Uniswap 费率 | 3000 (0.3%) |

## 常见操作

### 查看部署地址

```bash
# 查看 Sepolia 部署
cat deployments/sepolia-latest.json | jq .

# 查看特定地址
cat deployments/sepolia-latest.json | jq .WRMBFlashLoanRouter
```

### 查询仓位信息

```bash
# 使用 Etherscan 或 Web3.js
const position = await pool.getPosition(positionId);
console.log("Collateral:", position.collateral);
console.log("Debt:", position.debt);
```

### 监控闪电贷

```bash
# 查看 Morpho 流动性
const balance = await token.balanceOf(MORPHO_ADDRESS);
console.log("Available liquidity:", balance);
```

## 故障排除

### 问题 1: 编译失败

**错误信息**:
```
Error: Compiler version not found
```

**解决方案**:
```bash
# 安装正确的 Solidity 版本
forge install

# 或手动指定版本
forge build --solc 0.8.26
```

### 问题 2: 部署失败

**错误信息**:
```
Error: Insufficient funds
```

**解决方案**:
```bash
# 确保账户有足够的 Sepolia ETH
# 从 Sepolia 水龙头获取：https://sepoliafaucet.com

# 检查账户余额
cast balance <YOUR_ADDRESS> --rpc-url sepolia
```

### 问题 3: 交换失败

**错误信息**:
```
Error: Insufficient output amount
```

**解决方案**:
```bash
# 增加 minCollateralOut 容差
# 或检查 Uniswap 流动性
```

### 问题 4: 闪电贷失败

**错误信息**:
```
Error: Flash loan failed
```

**解决方案**:
```bash
# 检查 Morpho 流动性
# 尝试使用 Balancer 或 Aave
# 减少借入数量
```

## 开发工作流

### 1. 本地开发

```bash
# 启动本地节点
anvil

# 在另一个终端部署
forge script script/OpenPositionWithWRMBFlashLoan.s.sol \
  --rpc-url http://localhost:8545 \
  --broadcast
```

### 2. 测试网开发

```bash
# 部署到 Sepolia
forge script script/OpenPositionWithWRMBFlashLoan.s.sol \
  --rpc-url sepolia \
  --broadcast

# 验证部署
forge verify-contract <ADDRESS> <CONTRACT_NAME> \
  --rpc-url sepolia
```

### 3. 主网部署

```bash
# 部署到主网（谨慎！）
forge script script/OpenPositionWithWRMBFlashLoan.s.sol \
  --rpc-url mainnet \
  --broadcast \
  --verify
```

## 代码示例

### 使用 Web3.js 开仓

```javascript
const Web3 = require('web3');
const web3 = new Web3('https://sepolia.infura.io/v3/YOUR_KEY');

const routerABI = require('./abi/WRMBFlashLoanRouter.json');
const router = new web3.eth.Contract(routerABI, ROUTER_ADDRESS);

// 开仓
const tx = await router.methods.openPositionWithWRMBFlashLoan(
    web3.utils.toWei('1000', 'ether'),  // wrmbAmount
    POOL_ADDRESS,                        // pool
    0,                                   // positionId
    web3.utils.toWei('5', 'ether'),     // flashLoanAmount
    0,                                   // minCollateralOut
    web3.utils.toWei('0.5', 'ether'),   // targetDebtRatio
    3000                                 // swapFee
).send({ from: YOUR_ADDRESS });

console.log('Transaction hash:', tx.transactionHash);
```

### 使用 Ethers.js 查询仓位

```javascript
const ethers = require('ethers');

const provider = new ethers.providers.JsonRpcProvider(
    'https://sepolia.infura.io/v3/YOUR_KEY'
);

const poolABI = require('./abi/AaveFundingPool.json');
const pool = new ethers.Contract(POOL_ADDRESS, poolABI, provider);

// 查询仓位
const [collateral, debt] = await pool.getPosition(positionId);
console.log('Collateral:', ethers.utils.formatEther(collateral));
console.log('Debt:', ethers.utils.formatEther(debt));
```

## 性能优化

### 1. 减少 Gas 消耗

```solidity
// 使用批量操作
function batchOpenPositions(
    OpenPositionParams[] calldata params
) external {
    for (uint i = 0; i < params.length; i++) {
        openPositionWithWRMBFlashLoan(params[i]);
    }
}
```

### 2. 缓存数据

```solidity
// 缓存价格数据
mapping(address => uint256) priceCache;
mapping(address => uint256) lastUpdate;

function getPrice(address token) internal returns (uint256) {
    if (block.timestamp - lastUpdate[token] < 1 hours) {
        return priceCache[token];
    }
    // 更新价格
}
```

### 3. 优化交换路由

```solidity
// 选择最优路由
function findBestRoute(
    address tokenIn,
    address tokenOut,
    uint256 amount
) internal view returns (bytes memory path) {
    // 比较不同路由的输出
    // 返回最优路由
}
```

## 监控和告警

### 1. 事件监听

```javascript
// 监听开仓事件
router.on('WRMBOpenPosition', (pool, positionId, recipient, event) => {
    console.log('Position opened:', positionId);
    console.log('Recipient:', recipient);
});

// 监听交换事件
router.on('TokenSwapped', (tokenIn, tokenOut, amountIn, amountOut, event) => {
    console.log('Swap executed:', amountIn, tokenIn, '->', amountOut, tokenOut);
});
```

### 2. 错误处理

```javascript
try {
    const tx = await router.methods.openPositionWithWRMBFlashLoan(...).send();
    console.log('Success:', tx.transactionHash);
} catch (error) {
    console.error('Error:', error.message);
    // 发送告警
    sendAlert(error);
}
```

## 下一步

- [ ] 阅读 [WRMB 闪电贷集成指南](./WRMB_FLASH_LOAN_INTEGRATION.md)
- [ ] 查看 [开源合约说明](./OPEN_SOURCE_CONTRACTS.md)
- [ ] 运行完整测试套件
- [ ] 部署到主网
- [ ] 集成到前端应用

## 获取帮助

- 📖 [完整文档](./README.md)
- 🐛 [报告 Bug](https://github.com/your-repo/issues)
- 💬 [讨论](https://github.com/your-repo/discussions)
- 📧 [联系我们](mailto:support@example.com)

## 许可证

MIT License - 详见 [LICENSE](../LICENSE)
