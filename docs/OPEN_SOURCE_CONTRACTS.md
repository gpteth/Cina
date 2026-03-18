# 开源合约说明

## 项目概述

本项目提供了一套完整的 DeFi 协议合约，支持通过 WRMB 代币进行杠杆开仓和平仓操作。核心功能包括：

- **WRMB 代币支持**: 使用 WRMB 作为输入代币进行开仓
- **Uniswap V3 集成**: 通过 Uniswap V3 进行代币交换
- **Morpho Blue 闪电贷**: 支持无息闪电贷进行杠杆操作
- **多来源闪电贷**: 支持 Morpho、Balancer、Aave 多个闪电贷来源
- **Diamond 代理模式**: 使用 Diamond 模式实现可升级合约

## 核心合约

### 1. WRMBFlashLoanRouter

**文件**: `script/OpenPositionWithWRMBFlashLoan.s.sol`

**功能**:
- 通过 WRMB 进行开仓
- 集成 Uniswap V3 交换
- 支持 Morpho Blue 闪电贷
- 自动债务计算和仓位管理

**关键方法**:
```solidity
function openPositionWithWRMBFlashLoan(
    uint256 wrmbAmount,
    address pool,
    uint256 positionId,
    uint256 flashLoanAmount,
    uint256 minCollateralOut,
    uint256 targetDebtRatio,
    uint24 swapFee
) external
```

**特点**:
- 支持新仓位创建和现有仓位增加
- 灵活的债务比率配置
- 自动滑点保护

### 2. UniswapV3SwapRouter

**文件**: `contracts/periphery/swap/UniswapV3SwapRouter.sol`

**功能**:
- 封装 Uniswap V3 SwapRouter
- 支持单跳和多跳交换
- WRMB 特定交换接口

**关键方法**:
```solidity
// 单跳交换
function swapExactInputSingle(
    address tokenIn,
    address tokenOut,
    uint24 fee,
    uint256 amountIn,
    uint256 amountOutMinimum,
    address recipient
) external returns (uint256 amountOut)

// WRMB 到抵押品
function swapWRMBToCollateral(
    address collateralToken,
    uint256 wrmbAmount,
    uint256 minCollateralOut,
    address recipient
) external returns (uint256 collateralAmount)

// 抵押品到 WRMB
function swapCollateralToWRMB(
    address collateralToken,
    uint256 collateralAmount,
    uint256 minWRMBOut,
    address recipient
) external returns (uint256 wrmbAmount)
```

**特点**:
- 支持自定义费率
- 多跳路由支持
- 事件日志完整

### 3. SepoliaFlashLoanProvider

**文件**: `contracts/periphery/flashloan/SepoliaFlashLoanProvider.sol`

**功能**:
- 多来源闪电贷支持
- 自动来源选择
- 流动性查询

**支持的来源**:
1. **Morpho Blue** - 免费，优先级最高
2. **Balancer** - 免费，优先级中等
3. **Aave V3** - 0.05% 费用，优先级最低

**关键方法**:
```solidity
// 自动选择最优来源
function flashLoan(
    address token,
    uint256 amount,
    bytes calldata data
) external

// 指定来源
function flashLoanFrom(
    FlashLoanSource source,
    address token,
    uint256 amount,
    bytes calldata data
) external

// 查询可用流动性
function getAvailableLiquidity(address token) external view returns (
    uint256 morpho,
    uint256 balancer,
    uint256 aave
)
```

**特点**:
- 自动故障转移
- 费用优化
- 流动性监控

### 4. WRMBPositionOperateFacet

**文件**: `contracts/periphery/facets/WRMBPositionOperateFacet.sol`

**功能**:
- WRMB 仓位操作
- 开仓和平仓
- 闪电贷回调处理

**关键方法**:
```solidity
// 使用 WRMB 开仓
function openPositionWithWRMB(
    WRMBOpenParams calldata params
) external nonReentrant onlyTopLevelCall

// 平仓并转换为 WRMB
function closePositionToWRMB(
    WRMBCloseParams calldata params
) external nonReentrant onlyTopLevelCall
```

**特点**:
- Diamond 模式集成
- 重入保护
- 完整的事件日志

## 部署架构

```
┌─────────────────────────────────────────┐
│     用户交互层                          │
│  (OpenPositionWithWRMBFlashLoan.s.sol)  │
└────────────────┬────────────────────────┘
                 │
┌────────────────▼────────────────────────┐
│     路由层                              │
│  (WRMBFlashLoanRouter)                  │
├─────────────────────────────────────────┤
│ - 开仓/平仓逻辑                         │
│ - 闪电贷集成                           │
│ - 仓位管理                             │
└────────────────┬────────────────────────┘
                 │
    ┌────────────┼────────────┐
    │            │            │
┌───▼──┐  ┌─────▼──┐  ┌──────▼──┐
│Uniswap│  │Morpho  │  │PoolMgr  │
│Router │  │ Blue   │  │          │
└───────┘  └────────┘  └──────────┘
```

## 数据流

### 开仓流程

```
1. 用户提供 WRMB
   ↓
2. UniswapV3SwapRouter: WRMB → wstETH
   ↓
3. SepoliaFlashLoanProvider: 闪电贷 wstETH
   ↓
4. PoolManager: 开仓 (wstETH → 仓位)
   ↓
5. 借出 fxUSD
   ↓
6. UniswapV3SwapRouter: fxUSD → WRMB → wstETH
   ↓
7. 偿还闪电贷
   ↓
8. 完成
```

### 平仓流程

```
1. 用户提供仓位 NFT
   ↓
2. SepoliaFlashLoanProvider: 闪电贷 wstETH
   ↓
3. UniswapV3SwapRouter: wstETH → WRMB → fxUSD
   ↓
4. PoolManager: 平仓 (仓位 → wstETH)
   ↓
5. 还债 fxUSD
   ↓
6. UniswapV3SwapRouter: 剩余 wstETH → WRMB
   ↓
7. 偿还闪电贷
   ↓
8. 返还 WRMB 给用户
```

## 安全特性

### 1. 重入保护
```solidity
modifier nonReentrant {
    require(_status != ENTERED, "ReentrancyGuard: reentrant call");
    _status = ENTERED;
    _;
    _status = NOT_ENTERED;
}
```

### 2. 访问控制
```solidity
modifier onlyTopLevelCall {
    require(_flashLoanContext == 0, "Only top-level calls allowed");
    _;
}

modifier onlySelf {
    require(msg.sender == address(this), "Only self");
    _;
}
```

### 3. 滑点保护
```solidity
require(amountOut >= amountOutMinimum, "Insufficient output amount");
require(totalWRMBOut >= minWRMBOut, "Insufficient WRMB output");
```

### 4. 债务比率验证
```solidity
require(debtRatio >= minDebtRatio && debtRatio <= maxDebtRatio, 
    "Debt ratio out of range");
```

## 测试覆盖

### 单元测试
- WRMB 代币转账
- Uniswap 交换
- 闪电贷执行
- 仓位创建

### 集成测试
- 完整开仓流程
- 完整平仓流程
- 多来源闪电贷
- 错误处理

### 压力测试
- 大额交换
- 多仓位操作
- 流动性不足
- 价格波动

## 部署指南

### 前置条件
```bash
# 安装依赖
npm install
# 或
yarn install

# 配置环境变量
cp .env.example .env
# 编辑 .env 文件，设置 PRIVATE_KEY 和 RPC_URL
```

### 部署步骤

```bash
# 1. 编译合约
forge build

# 2. 运行测试
forge test

# 3. 部署到 Sepolia
forge script script/OpenPositionWithWRMBFlashLoan.s.sol:OpenPositionWithWRMBFlashLoan \
  --rpc-url sepolia \
  --broadcast \
  --verify

# 4. 验证部署
forge verify-contract <CONTRACT_ADDRESS> <CONTRACT_NAME> \
  --rpc-url sepolia \
  --constructor-args <ENCODED_ARGS>
```

## 配置参数

### Sepolia 网络配置

```solidity
// Morpho Blue
address constant MORPHO_SEPOLIA = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;

// Uniswap V3 Router
address constant UNISWAP_V3_ROUTER_SEPOLIA = 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E;

// WETH
address constant WETH_SEPOLIA = 0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14;

// Aave V3 Pool
address constant AAVE_V3_POOL = 0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951;

// Balancer Vault
address constant BALANCER_VAULT = 0xBA12222222228d8Ba445958a75a0704d566BF2C8;
```

## 事件监控

### 关键事件

```solidity
// 开仓事件
event WRMBOpenPosition(
    address indexed pool,
    uint256 indexed positionId,
    address indexed recipient,
    uint256 wrmbAmount,
    uint256 collateralAmount,
    uint256 debtAmount,
    uint256 flashLoanAmount
);

// 交换事件
event TokenSwapped(
    address indexed tokenIn,
    address indexed tokenOut,
    uint256 amountIn,
    uint256 amountOut,
    address indexed recipient
);

// 闪电贷事件
event FlashLoanExecuted(
    address indexed borrower,
    address indexed token,
    uint256 amount,
    uint256 fee,
    FlashLoanSource source
);
```

## 故障恢复

### 闪电贷失败恢复
```solidity
// 自动尝试备用来源
if (morphoFailed) {
    tryBalancer();
}
if (balancerFailed) {
    tryAave();
}
```

### 交换失败恢复
```solidity
// 检查流动性
if (insufficientLiquidity) {
    revert("Insufficient liquidity");
}
// 调整滑点
if (slippageExceeded) {
    revert("Slippage exceeded");
}
```

## 性能指标

### Gas 消耗
- 开仓: ~500k - 800k gas
- 平仓: ~600k - 900k gas
- 闪电贷: ~100k - 200k gas

### 交易成本
- Sepolia 测试网: 极低（测试用）
- 主网估算: 根据 gas 价格变化

## 许可证

MIT License

## 贡献指南

欢迎提交 Issue 和 Pull Request！

### 提交流程
1. Fork 项目
2. 创建特性分支 (`git checkout -b feature/AmazingFeature`)
3. 提交更改 (`git commit -m 'Add some AmazingFeature'`)
4. 推送到分支 (`git push origin feature/AmazingFeature`)
5. 开启 Pull Request

## 联系方式

- GitHub Issues: [项目 Issues](https://github.com/your-repo/issues)
- Email: support@example.com
- Discord: [社区链接](https://discord.gg/your-server)

## 更新日志

### v1.0.0 (2024-12-25)
- 初始版本发布
- WRMB 开仓支持
- Uniswap V3 集成
- Morpho Blue 闪电贷
- 多来源闪电贷支持

## 致谢

感谢以下项目的支持：
- Uniswap V3
- Morpho Blue
- Aave V3
- Balancer
- OpenZeppelin
