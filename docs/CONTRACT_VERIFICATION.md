# 合约开源验证指南

## 概述

本文档说明如何在 Etherscan/Sepolia Etherscan 上验证和开源合约代码。

## 前置条件

1. 已部署合约到目标网络
2. 拥有 Etherscan API Key
3. 安装 Foundry 工具链

## 获取 Etherscan API Key

1. 访问 https://etherscan.io/register 注册账号
2. 登录后访问 https://etherscan.io/myapikey
3. 创建新的 API Key

## 环境配置

在 `.env` 文件中添加：

```bash
ETHERSCAN_API_KEY=your_api_key_here
SEPOLIA_RPC_URL=https://sepolia.infura.io/v3/your_infura_key
```

## 验证命令

### 1. 验证单个合约

```bash
# 基本格式
forge verify-contract <CONTRACT_ADDRESS> <CONTRACT_NAME> \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY

# 示例：验证 UniswapV3SwapRouter
forge verify-contract 0x... contracts/periphery/swap/UniswapV3SwapRouter.sol:UniswapV3SwapRouter \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --constructor-args $(cast abi-encode "constructor(address,address,address)" \
    "0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E" \
    "0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14" \
    "0xf073A475a9BAB7e82b4B45587703D03b7EF82984")
```

### 2. 验证带构造函数参数的合约

```bash
# SepoliaFlashLoanProvider（无构造函数参数）
forge verify-contract 0x... contracts/periphery/flashloan/SepoliaFlashLoanProvider.sol:SepoliaFlashLoanProvider \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY

# WRMBPositionOperateFacet（有构造函数参数）
forge verify-contract 0x... contracts/periphery/facets/WRMBPositionOperateFacet.sol:WRMBPositionOperateFacet \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --constructor-args $(cast abi-encode "constructor(address,address,address,address,address,address)" \
    "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb" \
    "0x751e5ba2FB508bba6c6D509fd93d610b92729F97" \
    "0x0000000000000000000000000000000000000000" \
    "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17" \
    "0xf073A475a9BAB7e82b4B45587703D03b7EF82984" \
    "0x...")
```

### 3. 部署时自动验证

```bash
# 使用 --verify 标志在部署时自动验证
forge script script/DeployWRMBRouter.s.sol:DeployWRMBRouter \
  --rpc-url sepolia \
  --broadcast \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  -vvv
```

## 批量验证脚本

创建 `script/VerifyContracts.s.sol`：

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";

contract VerifyContracts is Script {
    function run() external {
        // 从部署文件加载地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        // 输出验证命令
        console.log("=== Contract Verification Commands ===\n");
        
        // UniswapV3SwapRouter
        address uniswapRouter = vm.parseJsonAddress(json, ".UniswapV3SwapRouter");
        console.log("# UniswapV3SwapRouter");
        console.log(string.concat(
            "forge verify-contract ", vm.toString(uniswapRouter),
            " contracts/periphery/swap/UniswapV3SwapRouter.sol:UniswapV3SwapRouter",
            " --chain sepolia --etherscan-api-key $ETHERSCAN_API_KEY"
        ));
        
        // SepoliaFlashLoanProvider
        address flashLoanProvider = vm.parseJsonAddress(json, ".SepoliaFlashLoanProvider");
        console.log("\n# SepoliaFlashLoanProvider");
        console.log(string.concat(
            "forge verify-contract ", vm.toString(flashLoanProvider),
            " contracts/periphery/flashloan/SepoliaFlashLoanProvider.sol:SepoliaFlashLoanProvider",
            " --chain sepolia --etherscan-api-key $ETHERSCAN_API_KEY"
        ));
        
        // WRMBRouter
        address wrmbRouter = vm.parseJsonAddress(json, ".WRMBRouter");
        console.log("\n# WRMBRouter");
        console.log(string.concat(
            "forge verify-contract ", vm.toString(wrmbRouter),
            " script/DeployWRMBRouter.s.sol:WRMBRouter",
            " --chain sepolia --etherscan-api-key $ETHERSCAN_API_KEY"
        ));
    }
}
```

运行脚本生成验证命令：

```bash
forge script script/VerifyContracts.s.sol -vvv
```

## 验证状态检查

```bash
# 检查验证状态
forge verify-check <GUID> --chain sepolia --etherscan-api-key $ETHERSCAN_API_KEY
```

## 常见问题

### 1. 编译器版本不匹配

确保 `foundry.toml` 中的编译器版本与部署时一致：

```toml
[profile.default]
solc_version = "0.8.26"
optimizer = true
optimizer_runs = 200
```

### 2. 库链接问题

如果合约使用了外部库，需要提供库地址：

```bash
forge verify-contract 0x... ContractName \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --libraries contracts/libraries/LibRouter.sol:LibRouter:0x...
```

### 3. 代理合约验证

对于代理合约，需要分别验证代理和实现：

```bash
# 验证代理合约
forge verify-contract 0x... TransparentUpgradeableProxy \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY

# 验证实现合约
forge verify-contract 0x... ImplementationContract \
  --chain sepolia \
  --etherscan-api-key $ETHERSCAN_API_KEY
```

## 已验证合约列表

| 合约名称 | 地址 | 验证状态 |
|---------|------|----------|
| PoolManager | 0x751e5ba2FB508bba6c6D509fd93d610b92729F97 | ✅ |
| FxUSD | 0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17 | ✅ |
| WstETHPool | 0x5b15D8873a1D528B922D84Fde64941131eC54A10 | ✅ |
| WRMB | 0xf073A475a9BAB7e82b4B45587703D03b7EF82984 | ✅ |
| UniswapV3SwapRouter | 待部署 | ⏳ |
| SepoliaFlashLoanProvider | 待部署 | ⏳ |
| WRMBRouter | 待部署 | ⏳ |

## Etherscan 链接

- Sepolia Etherscan: https://sepolia.etherscan.io/
- 主网 Etherscan: https://etherscan.io/

## 开源许可

所有合约代码采用 MIT 许可证开源。
