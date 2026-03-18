# 平仓合约在 Etherscan 上开源代码指南

详细的步骤说明如何在 Sepolia Etherscan 上验证和开源平仓合约代码。

## 🎯 目标合约

需要验证的合约：
1. **ClosePositionRouter** - 平仓路由器合约
   - 地址: `0xfd3889ef43b38886a3e692eb21922d5c29c16f02`
2. **SwapTargetForClose** - 交换目标合约
   - 地址: `0x272b7ef1ebc0c700be243c75e939a90610f8074e`

## 📋 前置准备

### 1. 获取 Etherscan API Key

1. 访问 [Etherscan](https://etherscan.io/)
2. 注册/登录账户
3. 进入 [API Keys](https://etherscan.io/myapikey)
4. 创建新的 API Key
5. 复制 API Key

### 2. 设置环境变量

```bash
# 添加到 .env 文件
echo "ETHERSCAN_API_KEY=your_api_key_here" >> .env

# 或直接导出
export ETHERSCAN_API_KEY=your_api_key_here
```

### 3. 确认合约地址

```bash
# 查看部署的合约地址
cat deployments/sepolia-latest.json | jq

# 或从部署日志查看
cat broadcast/ClosePositionSepolia.s.sol/11155111/run-latest.json | \
  jq '.transactions[] | select(.contractName == "ClosePositionRouter" or .contractName == "SwapTargetForClose")'
```

## 🚀 验证步骤

### 方法 1: 使用验证脚本（推荐）

```bash
# 1. 确保脚本有执行权限
chmod +x scripts/VerifyClosePositionContracts.sh

# 2. 运行验证脚本
./scripts/VerifyClosePositionContracts.sh
```

脚本会自动：
- 读取合约地址
- 编码构造函数参数
- 执行验证
- 显示验证结果链接

### 方法 2: 手动验证

#### 验证 ClosePositionRouter

```bash
# 1. 准备构造函数参数
MORPHO="0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb"
POOL_MANAGER="0x751e5ba2FB508bba6c6D509fd93d610b92729F97"
WHITELIST="0x0000000000000000000000000000000000000000"
FXUSD="0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17"

# 2. 编码构造函数参数
CONSTRUCTOR_ARGS=$(cast abi-encode \
  "constructor(address,address,address,address)" \
  "$MORPHO" \
  "$POOL_MANAGER" \
  "$WHITELIST" \
  "$FXUSD" \
)

# 3. 验证合约
forge verify-contract \
  0xfd3889ef43b38886a3e692eb21922d5c29c16f02 \
  script/ClosePositionSepolia.s.sol:ClosePositionRouter \
  --chain sepolia \
  --constructor-args "$CONSTRUCTOR_ARGS" \
  --etherscan-api-key "$ETHERSCAN_API_KEY" \
  --watch
```

#### 验证 SwapTargetForClose

```bash
# 1. 准备构造函数参数
FXUSD="0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17"
MOCK_WSTETH="0x4709649873e9EE62B3330cFb35F35c1EB5051B08"

# 2. 编码构造函数参数
CONSTRUCTOR_ARGS=$(cast abi-encode \
  "constructor(address,address)" \
  "$FXUSD" \
  "$MOCK_WSTETH" \
)

# 3. 验证合约
forge verify-contract \
  0x272b7ef1ebc0c700be243c75e939a90610f8074e \
  script/ClosePositionSepolia.s.sol:SwapTargetForClose \
  --chain sepolia \
  --constructor-args "$CONSTRUCTOR_ARGS" \
  --etherscan-api-key "$ETHERSCAN_API_KEY" \
  --watch
```

## 🔍 验证配置

### 编译器设置

确保验证时使用的设置与部署时一致：

```toml
# foundry.toml
[profile.default]
solc = "0.8.26"
optimizer = true
optimizer_runs = 200
evm_version = "cancun"
```

### 验证命令参数

```bash
forge verify-contract \
  <CONTRACT_ADDRESS> \              # 合约地址
  <CONTRACT_PATH>:<CONTRACT_NAME> \ # 合约路径和名称
  --chain sepolia \                 # 网络
  --constructor-args <ARGS> \       # 构造函数参数（已编码）
  --etherscan-api-key <KEY> \       # API Key
  --watch                           # 等待验证完成
```

## 📝 完整验证命令示例

### ClosePositionRouter 完整命令

```bash
forge verify-contract \
  0xfd3889ef43b38886a3e692eb21922d5c29c16f02 \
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

### SwapTargetForClose 完整命令

```bash
forge verify-contract \
  0x272b7ef1ebc0c700be243c75e939a90610f8074e \
  script/ClosePositionSepolia.s.sol:SwapTargetForClose \
  --chain sepolia \
  --constructor-args $(cast abi-encode "constructor(address,address)" \
    "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17" \
    "0x4709649873e9EE62B3330cFb35F35c1EB5051B08" \
  ) \
  --etherscan-api-key $ETHERSCAN_API_KEY \
  --watch
```

## ⚠️ 常见问题解决

### 问题 1: 验证失败 - 合约路径不正确

**错误信息**：
```
Error: Contract source code not found
```

**解决方案**：
- 确保合约路径正确：`script/ClosePositionSepolia.s.sol:ClosePositionRouter`
- 检查合约是否在指定文件中
- 如果合约在多个文件中，使用完整路径

### 问题 2: 构造函数参数不匹配

**错误信息**：
```
Error: Constructor arguments mismatch
```

**解决方案**：
```bash
# 检查参数编码
cast abi-encode "constructor(address,address,address,address)" \
  "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb" \
  "0x751e5ba2FB508bba6c6D509fd93d610b92729F97" \
  "0x0000000000000000000000000000000000000000" \
  "0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17"

# 确保参数顺序和类型完全匹配
```

### 问题 3: 编译器版本不匹配

**错误信息**：
```
Error: Compiler version mismatch
```

**解决方案**：
```bash
# 检查部署时使用的编译器版本
forge build --sizes

# 使用相同的版本验证
forge verify-contract ... --compiler-version 0.8.26
```

### 问题 4: 优化器设置不匹配

**错误信息**：
```
Error: Optimization settings mismatch
```

**解决方案**：
```bash
# 检查 foundry.toml 中的优化器设置
# 确保验证时使用相同的设置
forge verify-contract ... --num-of-optimizations 200
```

### 问题 5: 依赖合约未验证

**错误信息**：
```
Error: Libraries not linked
```

**解决方案**：
如果合约依赖其他合约，需要先验证依赖合约，或使用 `--libraries` 参数：

```bash
forge verify-contract ... \
  --libraries LibRouter:0x... \
  --libraries EnumerableSet:0x...
```

## 🔗 验证后的操作

### 1. 检查验证状态

访问合约地址页面：
- ClosePositionRouter: https://sepolia.etherscan.io/address/0xfd3889ef43b38886a3e692eb21922d5c29c16f02#code
- SwapTargetForClose: https://sepolia.etherscan.io/address/0x272b7ef1ebc0c700be243c75e939a90610f8074e#code

如果验证成功，会显示：
- ✅ Contract Source Code Verified
- 完整的源代码
- 可以读取和写入合约

### 2. 添加合约信息

在 Etherscan 上可以编辑：
- Contract Name（合约名称）
- Compiler Version（编译器版本）
- License（许可证：MIT）
- Optimization Enabled（优化器启用：Yes，200 runs）

### 3. 使用验证后的合约

验证成功后：
- 可以在 Etherscan 上直接与合约交互
- 可以查看所有函数和事件
- 可以读取合约状态
- 可以提交交易

## 📊 验证状态检查

### 使用脚本检查

```bash
# 检查验证状态
curl "https://api-sepolia.etherscan.io/api?module=contract&action=getsourcecode&address=0xfd3889ef43b38886a3e692eb21922d5c29c16f02&apikey=$ETHERSCAN_API_KEY" | jq
```

### 手动检查

访问合约地址页面，查看 "Contract" 标签页：
- 如果显示源代码 = 验证成功 ✅
- 如果显示 "Contract source code not verified" = 需要验证

## 🎉 验证成功示例

验证成功后，Etherscan 页面会显示：

```
Contract
✅ Contract Source Code Verified (Similar Match)

Contract Name: ClosePositionRouter
Compiler Version: v0.8.26+commit.8a97fa7a
Optimization Enabled: Yes with 200 runs
License: MIT
```

## 📞 获取帮助

如果遇到问题：
1. 查看 [Etherscan 验证文档](https://docs.etherscan.io/getting-started/verifying-contracts-programmatically)
2. 查看 [Foundry 验证文档](https://book.getfoundry.sh/reference/forge/forge-verify-contract)
3. 检查合约部署日志
4. 提交 Issue 到项目仓库

---

**提示**：验证成功后，合约代码将在 Etherscan 上完全开源，任何人都可以查看、审计和使用代码！


