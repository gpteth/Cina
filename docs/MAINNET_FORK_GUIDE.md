# ETH 主网 Fork 使用指南

## 📋 目录

- [简介](#简介)
- [前置要求](#前置要求)
- [快速开始](#快速开始)
- [配置说明](#配置说明)
- [使用示例](#使用示例)
- [常见问题](#常见问题)

## 简介

本指南介绍如何使用 Foundry 的 Anvil 工具 fork ETH 主网，用于本地开发和测试。

Fork 主网的优势：
- ✅ 访问真实的主网合约和数据
- ✅ 测试与主网协议的集成（Aave、Uniswap 等）
- ✅ 无需消耗真实 ETH
- ✅ 可以模拟任意账户和余额
- ✅ 快速的区块确认时间

## 前置要求

1. **安装 Foundry**
   ```bash
   curl -L https://foundry.paradigm.xyz | bash
   foundryup
   ```

2. **获取主网 RPC URL**
   
   你需要一个 ETH 主网的 RPC 端点。推荐使用：
   
   - **Alchemy** (推荐)
     - 注册: https://www.alchemy.com/
     - 创建 App，选择 Ethereum Mainnet
     - 复制 HTTPS URL
   
   - **Infura**
     - 注册: https://infura.io/
     - 创建项目，选择 Ethereum Mainnet
     - 复制 HTTPS URL
   
   - **QuickNode**
     - 注册: https://www.quicknode.com/
     - 创建端点，选择 Ethereum Mainnet
     - 复制 HTTPS URL

3. **配置环境变量**
   
   在 `.env` 文件中添加：
   ```bash
   MAINNET_RPC_URL=https://eth-mainnet.g.alchemy.com/v2/YOUR_API_KEY
   ```

## 快速开始

### 1. 启动 Fork

```bash
# 使用默认配置启动
./fork-mainnet.sh
```

启动后你会看到：
```
🚀 启动 ETH 主网 Fork...
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📡 RPC URL: https://eth-mainnet.g.alchemy.com/v2/...
🔗 Chain ID: 1
🌐 本地端口: 8545
⏱️  区块时间: 1s
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

💡 提示:
  - Fork RPC: http://127.0.0.1:8545
  - 按 Ctrl+C 停止 fork
```

### 2. 测试 Fork

在新的终端窗口中运行：

```bash
# 测试 fork 是否正常工作
forge script script/TestMainnetFork.s.sol \
    --fork-url http://127.0.0.1:8545 \
    -vvv
```

### 3. 停止 Fork

在运行 fork 的终端按 `Ctrl+C`

## 配置说明

### 环境变量

在 `.env` 文件中可以配置以下变量：

```bash
# 主网 RPC URL（必需）
MAINNET_RPC_URL=https://eth-mainnet.g.alchemy.com/v2/YOUR_API_KEY

# Fork 端口（可选，默认 8545）
FORK_PORT=8545

# Chain ID（可选，默认 1）
FORK_CHAIN_ID=1

# 区块时间（可选，默认 1 秒）
FORK_BLOCK_TIME=1
```

### Anvil 参数说明

- `--fork-url`: 主网 RPC URL
- `--port`: 本地监听端口
- `--chain-id`: 链 ID（1 = 主网）
- `--block-time`: 区块生成时间（秒）
- `--accounts`: 生成的测试账户数量
- `--balance`: 每个账户的初始余额（ETH）

## 使用示例

### 示例 1: 与 Aave V3 交互

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "./ForkBase.s.sol";

contract TestAaveV3 is ForkBase {
    function run() external {
        // 使用 Binance 热钱包作为测试账户
        vm.startPrank(BINANCE_HOT_WALLET);
        
        // 与 Aave V3 交互
        // ...
        
        vm.stopPrank();
    }
}
```

运行：
```bash
forge script script/TestAaveV3.s.sol \
    --fork-url http://127.0.0.1:8545 \
    --broadcast \
    -vvv
```

### 示例 2: 测试 Uniswap V3 交易

```solidity
contract TestUniswapV3 is ForkBase {
    function run() external {
        vm.startPrank(BINANCE_HOT_WALLET);
        
        // 批准 USDC
        IERC20(USDC).approve(UNISWAP_V3_ROUTER, type(uint256).max);
        
        // 执行交易
        // ...
        
        vm.stopPrank();
    }
}
```

### 示例 3: 模拟特定区块

```bash
# Fork 特定区块
anvil \
    --fork-url $MAINNET_RPC_URL \
    --fork-block-number 18000000
```

### 示例 4: 模拟任意账户

```solidity
contract TestImpersonate is ForkBase {
    function run() external {
        address whale = 0x...; // 某个大户地址
        
        // 模拟该账户
        vm.startPrank(whale);
        
        // 使用该账户的余额进行操作
        // ...
        
        vm.stopPrank();
    }
}
```

## 常见问题

### Q1: Fork 启动失败

**错误**: `Error: Failed to get latest block number`

**解决方案**:
1. 检查 `MAINNET_RPC_URL` 是否正确
2. 确认 RPC 服务商的 API key 有效
3. 检查网络连接

### Q2: RPC 请求过多

**错误**: `Rate limit exceeded`

**解决方案**:
1. 使用付费的 RPC 服务（Alchemy Pro、Infura Growth）
2. Fork 特定区块而不是最新区块
3. 使用本地归档节点

### Q3: 内存不足

**错误**: `Out of memory`

**解决方案**:
1. Fork 特定区块而不是最新区块
2. 减少 `--accounts` 数量
3. 增加系统内存

### Q4: 如何 fork 特定区块？

```bash
# 方法 1: 在启动时指定
anvil \
    --fork-url $MAINNET_RPC_URL \
    --fork-block-number 18000000

# 方法 2: 在脚本中指定
forge script script/Test.s.sol \
    --fork-url $MAINNET_RPC_URL \
    --fork-block-number 18000000
```

### Q5: 如何重置 fork 状态？

```bash
# 停止当前 fork (Ctrl+C)
# 重新启动
./fork-mainnet.sh
```

### Q6: 如何查看 fork 的区块号？

```bash
# 使用 cast
cast block-number --rpc-url http://127.0.0.1:8545

# 或在脚本中
console.log("Block Number:", block.number);
```

## 主网常用地址

### 代币地址

| 代币 | 地址 |
|------|------|
| WETH | `0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2` |
| USDC | `0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48` |
| USDT | `0xdAC17F958D2ee523a2206206994597C13D831ec7` |
| DAI | `0x6B175474E89094C44Da98b954EedeAC495271d0F` |
| WBTC | `0x2260FAC5E5542a773Aa44fBCfeDf7C193bc2C599` |

### DeFi 协议地址

| 协议 | 组件 | 地址 |
|------|------|------|
| Aave V3 | Pool | `0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2` |
| Aave V3 | Oracle | `0x54586bE62E3c3580375aE3723C145253060Ca0C2` |
| Uniswap V3 | Router | `0xE592427A0AEce92De3Edee1F18E0157C05861564` |
| Uniswap V3 | Factory | `0x1F98431c8aD98523631AE4a59f267346ea31F984` |

### Chainlink 价格预言机

| 交易对 | 地址 |
|--------|------|
| ETH/USD | `0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419` |
| BTC/USD | `0xF4030086522a5bEEa4988F8cA5B36dbC97BeE88c` |
| USDC/USD | `0x8fFfFfd4AfB6115b954Bd326cbe7B4BA576818f6` |

## 高级用法

### 1. 使用 Tenderly Fork

Tenderly 提供了更强大的 fork 功能：

```bash
# 安装 Tenderly CLI
brew tap tenderly/tenderly
brew install tenderly

# 登录
tenderly login

# 创建 fork
tenderly fork create mainnet

# 使用 fork
forge script script/Test.s.sol \
    --fork-url https://rpc.tenderly.co/fork/YOUR_FORK_ID
```

### 2. 持久化 Fork 状态

```bash
# 启动时指定状态目录
anvil \
    --fork-url $MAINNET_RPC_URL \
    --state ./fork-state
```

### 3. 调试交易

```bash
# 使用 cast 调试
cast run TRANSACTION_HASH \
    --rpc-url http://127.0.0.1:8545 \
    --debug
```

## 最佳实践

1. **使用环境变量管理配置**
   - 不要在代码中硬编码 RPC URL
   - 使用 `.env` 文件管理敏感信息

2. **Fork 特定区块进行测试**
   - 确保测试的可重复性
   - 避免主网状态变化影响测试

3. **合理使用 RPC 配额**
   - 使用本地缓存
   - Fork 特定区块而不是最新区块
   - 考虑使用付费 RPC 服务

4. **清理测试环境**
   - 测试完成后停止 fork
   - 定期清理缓存文件

## 相关资源

- [Foundry Book - Forking](https://book.getfoundry.sh/forge/fork-testing)
- [Anvil Documentation](https://book.getfoundry.sh/reference/anvil/)
- [Alchemy Documentation](https://docs.alchemy.com/)
- [Tenderly Documentation](https://docs.tenderly.co/)

## 支持

如有问题，请查看：
- [Foundry GitHub Issues](https://github.com/foundry-rs/foundry/issues)
- [Foundry Telegram](https://t.me/foundry_rs)
