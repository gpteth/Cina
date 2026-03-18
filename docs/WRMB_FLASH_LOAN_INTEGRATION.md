# WRMB 闪电贷集成指南

## 概述

本文档描述了如何使用 WRMB 代币通过 Uniswap V3 路由和 Morpho Blue 闪电贷进行杠杆开仓。

## 架构

### 核心组件

1. **WRMBFlashLoanRouter** - 主路由合约
   - 继承 `PositionOperateFlashLoanFacetV2` 和 `MorphoFlashLoanCallbackFacet`
   - 支持 WRMB 输入和 Uniswap 交换
   - 集成 Morpho Blue 闪电贷

2. **UniswapV3SwapRouter** - 交换适配器
   - 封装 Uniswap V3 SwapRouter
   - 支持 WRMB ↔ 抵押品交换
   - 支持多跳路由

3. **SepoliaFlashLoanProvider** - 闪电贷提供者
   - 支持多个闪电贷来源（Morpho、Balancer、Aave）
   - 自动选择最优来源
   - 免费或低费用

## 开仓流程

```
用户 WRMB
    ↓
[1] Uniswap 交换 (WRMB → wstETH)
    ↓
用户抵押品 + 闪电贷
    ↓
[2] 开仓 (抵押品 → 仓位)
    ↓
借出 fxUSD
    ↓
[3] Uniswap 交换 (fxUSD → WRMB → wstETH)
    ↓
[4] 偿还闪电贷
    ↓
完成
```

## 使用示例

### 部署

```bash
# 部署脚本
forge script script/OpenPositionWithWRMBFlashLoan.s.sol:OpenPositionWithWRMBFlashLoan \
  --rpc-url sepolia \
  --broadcast \
  --verify
```

### 参数说明

```solidity
function openPositionWithWRMBFlashLoan(
    uint256 wrmbAmount,           // WRMB 输入数量
    address pool,                 // 池子地址
    uint256 positionId,           // 仓位 ID（0 = 新开仓）
    uint256 flashLoanAmount,      // 闪电贷数量
    uint256 minCollateralOut,     // 最小抵押品输出
    uint256 targetDebtRatio,      // 目标债务比率（1e18 = 100%）
    uint24 swapFee                // Uniswap 费率（3000 = 0.3%）
) external
```

### 示例调用

```solidity
// 使用 1000 WRMB 开仓，5 倍杠杆
WRMBFlashLoanRouter router = WRMBFlashLoanRouter(payable(routerAddress));

IERC20(wrmb).approve(routerAddress, 1000 ether);

router.openPositionWithWRMBFlashLoan(
    1000 ether,              // 1000 WRMB
    wstETHPool,              // wstETH 池
    0,                       // 新仓位
    5 ether,                 // 5 wstETH 闪电贷
    0,                       // 无最小输出限制
    500000000000000000,      // 50% 债务比率
    3000                     // 0.3% Uniswap 费率
);
```

## 合约接口

### WRMBFlashLoanRouter

```solidity
// 主要函数
function openPositionWithWRMBFlashLoan(
    uint256 wrmbAmount,
    address pool,
    uint256 positionId,
    uint256 flashLoanAmount,
    uint256 minCollateralOut,
    uint256 targetDebtRatio,
    uint24 swapFee
) external;

// 配置函数
function approveTarget(address target, address spender) external;
function setRevenuePool(address _revenuePool) external;

// 回调函数（内部）
function onWRMBOpenPositionCallback(bytes calldata data) external;
```

### UniswapV3SwapRouter

```solidity
// 单跳交换
function swapExactInputSingle(
    address tokenIn,
    address tokenOut,
    uint24 fee,
    uint256 amountIn,
    uint256 amountOutMinimum,
    address recipient
) external returns (uint256 amountOut);

// WRMB 特定交换
function swapWRMBToCollateral(
    address collateralToken,
    uint256 wrmbAmount,
    uint256 minCollateralOut,
    address recipient
) external returns (uint256 collateralAmount);

function swapCollateralToWRMB(
    address collateralToken,
    uint256 collateralAmount,
    uint256 minWRMBOut,
    address recipient
) external returns (uint256 wrmbAmount);
```

### SepoliaFlashLoanProvider

```solidity
// 执行闪电贷
function flashLoan(
    address token,
    uint256 amount,
    bytes calldata data
) external;

// 指定来源的闪电贷
function flashLoanFrom(
    FlashLoanSource source,
    address token,
    uint256 amount,
    bytes calldata data
) external;

// 查询可用流动性
function maxFlashLoan(address token) external view returns (uint256);
function getAvailableLiquidity(address token) external view returns (
    uint256 morpho,
    uint256 balancer,
    uint256 aave
);
```

## 闪电贷来源

### Morpho Blue
- **费用**: 免费
- **地址 (Sepolia)**: `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`
- **优先级**: 最高（免费）

### Balancer
- **费用**: 免费
- **地址 (Sepolia)**: `0xBA12222222228d8Ba445958a75a0704d566BF2C8`
- **优先级**: 中等

### Aave V3
- **费用**: 0.05%
- **地址 (Sepolia)**: `0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951`
- **优先级**: 最低（有费用）

## 安全考虑

### 1. 债务比率限制
- 最小债务比率: 0%
- 最大债务比率: 100%
- 推荐范围: 40% - 80%

### 2. 滑点保护
- 设置合理的 `minCollateralOut` 防止滑点
- 使用 `minWRMBOut` 保护平仓收益

### 3. 闪电贷风险
- 确保有足够的 fxUSD 用于还款
- 监控 Morpho 流动性
- 备用 Balancer 或 Aave 来源

### 4. 价格预言机
- 使用可靠的价格预言机
- 定期更新价格数据
- 实现价格上限/下限检查

## 部署检查清单

- [ ] 部署 WRMB 代币
- [ ] 部署 UniswapV3SwapRouter
- [ ] 部署 WRMBFlashLoanRouter
- [ ] 配置 Morpho 流动性
- [ ] 配置 Uniswap 流动性
- [ ] 设置收益池地址
- [ ] 批准交换目标
- [ ] 验证仓位创建
- [ ] 测试平仓流程
- [ ] 审计合约代码

## 故障排除

### 问题: 闪电贷失败
**解决方案**:
1. 检查 Morpho 流动性
2. 尝试使用 Balancer 或 Aave
3. 减少借入数量

### 问题: Uniswap 交换失败
**解决方案**:
1. 检查流动性池
2. 增加 `minCollateralOut` 容差
3. 检查代币对是否存在

### 问题: 仓位创建失败
**解决方案**:
1. 检查债务比率范围
2. 验证抵押品数量
3. 检查池容量限制

## 性能优化

### 1. 批量操作
```solidity
// 支持批量开仓
function batchOpenPositions(
    OpenPositionParams[] calldata params
) external;
```

### 2. 缓存价格
```solidity
// 缓存价格数据减少 oracle 调用
mapping(address => uint256) priceCache;
```

### 3. 流动性管理
```solidity
// 预留流动性用于闪电贷
uint256 reservedLiquidity;
```

## 事件日志

```solidity
event WRMBOpenPosition(
    address indexed pool,
    uint256 indexed positionId,
    address indexed recipient,
    uint256 wrmbAmount,
    uint256 collateralAmount,
    uint256 debtAmount,
    uint256 flashLoanAmount
);

event TokenSwapped(
    address indexed tokenIn,
    address indexed tokenOut,
    uint256 amountIn,
    uint256 amountOut,
    address indexed recipient
);

event FlashLoanExecuted(
    address indexed borrower,
    address indexed token,
    uint256 amount,
    uint256 fee,
    FlashLoanSource source
);
```

## 相关文件

- `contracts/periphery/facets/WRMBPositionOperateFacet.sol` - WRMB 仓位操作
- `contracts/periphery/swap/UniswapV3SwapRouter.sol` - Uniswap 交换适配器
- `contracts/periphery/flashloan/SepoliaFlashLoanProvider.sol` - 闪电贷提供者
- `script/OpenPositionWithWRMBFlashLoan.s.sol` - 部署脚本

## 许可证

MIT License

## 联系方式

如有问题或建议，请提交 Issue 或 Pull Request。
