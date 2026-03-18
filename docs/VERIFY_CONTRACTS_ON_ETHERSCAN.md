# 在区块链浏览器上开源合约代码

本指南说明如何在 Etherscan、Blockscout 等区块链浏览器上验证和开源合约代码。

## 📋 目录

- [准备工作](#准备工作)
- [获取 API Key](#获取-api-key)
- [验证方法](#验证方法)
- [常见问题](#常见问题)
- [验证脚本](#验证脚本)

## 🔧 准备工作

### 1. 安装必要工具

确保已安装：
- Foundry (forge, cast)
- jq (用于解析 JSON)

```bash
# 检查 Foundry
forge --version

# 检查 jq
jq --version
```

### 2. 获取合约地址

从部署日志或部署文件中获取合约地址：

```bash
# 查看部署文件
cat deployments/sepolia-latest.json

# 或查看部署日志
cat broadcast/ClosePositionSepolia.s.sol/11155111/run-latest.json | jq
```

## 🔑 获取 API Key

### Etherscan API Key

1. 访问 [Etherscan](https://etherscan.io/)
2. 注册/登录账户
3. 进入 [API Keys](https://etherscan.io/myapikey)
4. 创建新的 API Key
5. 复制 API Key

### 设置环境变量

```bash
# 添加到 .env 文件
echo "ETHERSCAN_API_KEY=your_api_key_here" >> .env

# 或直接导出
export ETHERSCAN_API_KEY=your_api_key_here
```

## 🚀 验证方法

### 方法 1: 使用 Forge 自动验证（推荐）

#### 在部署时自动验证

```bash
forge script script/ClosePositionSepolia.s.sol:ClosePositionSepolia \
  --rpc-url sepolia \
  --broadcast \
  --verify \
  --etherscan-api-key $ETHERSCAN_API_KEY
```

#### 部署后验证

```bash
# 验证 ClosePositionRouter
forge verify-contract \
  <CONTRACT_ADDRESS> \
  script/ClosePositionSepolia.s.sol:ClosePositionRouter \
  --chain sepolia \
  --constructor-args $(cast abi-encode "constructor(address,address,address,address)" \
    "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb" \
    "0x751e5ba2FB508bba6c6D509fd93d610b92729F97" \
    "0x0000000000000000000000000000000000000000" \
    "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17" \
  ) \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --watch
```

### 方法 2: 使用验证脚本

```bash
# 给脚本添加执行权限
chmod +x scripts/VerifyClosePositionContracts.sh

# 运行验证脚本
./scripts/VerifyClosePositionContracts.sh
```

### 方法 3: 手动在 Etherscan 上验证

1. **访问合约地址页面**
   ```
   https://sepolia.etherscan.io/address/<CONTRACT_ADDRESS>#code
   ```

2. **点击 "Verify and Publish"**

3. **选择验证方式**
   - Standard JSON Input (推荐)
   - Flattened Source Code
   - Vyper Contract

4. **填写信息**
   - Compiler Type: Solidity (Single file) 或 Solidity (Standard JSON Input)
   - Compiler Version: 0.8.26
   - License: MIT
   - Optimization: Yes (200 runs)

5. **上传源代码**
   - 如果选择 Standard JSON Input，需要上传编译后的 JSON
   - 如果选择 Flattened，需要上传 flattened 合约代码

## 📝 详细步骤

### 步骤 1: 准备合约地址

从部署日志中获取合约地址：

```bash
# 查看最近的部署
cat broadcast/ClosePositionSepolia.s.sol/11155111/run-latest.json | \
  jq '.transactions[] | select(.contractName == "ClosePositionRouter") | .contractAddress'

# 或从部署文件读取
jq -r '.ClosePositionRouter' deployments/sepolia-latest.json
```

### 步骤 2: 准备构造函数参数

```bash
# 编码构造函数参数
cast abi-encode \
  "constructor(address,address,address,address)" \
  "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb" \  # Morpho
  "0x751e5ba2FB508bba6c6D509fd93d610b92729F97" \  # PoolManager
  "0x0000000000000000000000000000000000000000" \  # Whitelist (address(0))
  "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17"     # FxUSD
```

### 步骤 3: 执行验证

```bash
forge verify-contract \
  0x<CONTRACT_ADDRESS> \
  script/ClosePositionSepolia.s.sol:ClosePositionRouter \
  --chain sepolia \
  --constructor-args <ENCODED_ARGS> \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --watch
```

### 步骤 4: 验证 SwapTargetForClose

```bash
# 编码构造函数参数
cast abi-encode \
  "constructor(address,address)" \
  "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17" \  # FxUSD
  "0x4709649873e9EE62B3330cFb35F35c1EB5051B08"    # MockWstETH

# 验证
forge verify-contract \
  0x<SWAP_TARGET_ADDRESS> \
  script/ClosePositionSepolia.s.sol:SwapTargetForClose \
  --chain sepolia \
  --constructor-args <ENCODED_ARGS> \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --watch
```

## 🔍 验证核心合约（PositionOperateFlashLoanFacetV2）

如果要验证核心平仓功能合约：

```bash
# 注意：这个合约是 Diamond Facet，可能需要特殊处理
forge verify-contract \
  <FACET_ADDRESS> \
  contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol:PositionOperateFlashLoanFacetV2 \
  --chain sepolia \
  --constructor-args $(cast abi-encode "constructor(address,address,address,address)" \
    "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb" \
    "0x751e5ba2FB508bba6c6D509fd93d610b92729F97" \
    "0x0000000000000000000000000000000000000000" \
    "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17" \
  ) \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --watch
```

## 📦 准备 Flattened 合约代码（如果需要）

如果自动验证失败，可以手动准备 flattened 代码：

```bash
# 使用 forge flatten（如果支持）
forge flatten script/ClosePositionSepolia.s.sol > ClosePositionRouter_flattened.sol

# 或使用 solc-flattener
npm install -g solc-flattener
solc-flattener contracts/FlashClosePosition.sol > FlashClosePosition_flattened.sol
```

然后在 Etherscan 上选择 "Flattened Source Code" 方式验证。

## ⚠️ 常见问题

### 1. 验证失败：Constructor arguments mismatch

**原因**：构造函数参数编码不正确

**解决**：
```bash
# 检查参数编码
cast abi-encode "constructor(address,address,address,address)" \
  "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb" \
  "0x751e5ba2FB508bba6c6D509fd93d610b92729F97" \
  "0x0000000000000000000000000000000000000000" \
  "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17"

# 确保参数顺序和类型正确
```

### 2. 验证失败：Compiler version mismatch

**原因**：编译器版本不匹配

**解决**：
```bash
# 检查编译时使用的版本
forge build --sizes

# 使用相同的编译器版本验证
forge verify-contract ... --compiler-version 0.8.26
```

### 3. 验证失败：Optimization settings mismatch

**原因**：优化器设置不匹配

**解决**：
```bash
# 检查 foundry.toml 中的优化器设置
cat foundry.toml | grep optimizer

# 确保验证时使用相同的设置
forge verify-contract ... --num-of-optimizations 200
```

### 4. 验证失败：Libraries not linked

**原因**：合约使用了库，但库未验证

**解决**：
```bash
# 先验证库合约
forge verify-contract <LIBRARY_ADDRESS> <LIBRARY_CONTRACT> ...

# 然后验证主合约，指定库地址
forge verify-contract <CONTRACT_ADDRESS> <CONTRACT> \
  --libraries <LIBRARY_NAME>:<LIBRARY_ADDRESS> \
  ...
```

### 5. 验证超时

**原因**：网络问题或 API 限制

**解决**：
```bash
# 使用 --watch 参数等待验证完成
forge verify-contract ... --watch

# 或稍后手动检查
# 访问 https://sepolia.etherscan.io/address/<ADDRESS>#code
```

## 🔗 验证后的操作

### 1. 检查验证状态

访问合约地址页面，查看 "Contract" 标签页：
```
https://sepolia.etherscan.io/address/<CONTRACT_ADDRESS>#code
```

如果验证成功，会显示：
- ✅ Contract Source Code Verified
- 完整的源代码
- 可以读取和写入合约

### 2. 添加合约说明

在 Etherscan 上可以添加：
- Contract Name（合约名称）
- Compiler Version（编译器版本）
- License（许可证）
- Optimization Enabled（优化器启用）

### 3. 添加 ABI

验证后，Etherscan 会自动生成 ABI，可以直接使用。

## 📚 不同网络的验证

### Sepolia 测试网

```bash
forge verify-contract ... --chain sepolia
```

### 主网

```bash
forge verify-contract ... --chain mainnet
```

### 其他网络

```bash
# Arbitrum
forge verify-contract ... --chain arbitrum

# Optimism
forge verify-contract ... --chain optimism

# Polygon
forge verify-contract ... --chain polygon
```

## 🛠️ 验证脚本示例

查看 `scripts/VerifyClosePositionContracts.sh` 获取完整的验证脚本。

## 📞 获取帮助

如果遇到问题：
1. 检查 [Etherscan 文档](https://docs.etherscan.io/)
2. 查看 [Foundry 验证文档](https://book.getfoundry.sh/reference/forge/forge-verify-contract)
3. 提交 Issue 到项目仓库

---

**提示**：验证成功后，合约代码将在区块链浏览器上完全开源，任何人都可以查看和审计代码。


