# WRMB 闪电贷开仓部署结果

## 部署信息

**部署时间**: 2024-12-25
**网络**: Sepolia Testnet
**部署者**: 0xE8055E0fAb02Ceb32D30DA3540Cf97BE1FBf244A

## 已部署合约

### 核心合约

| 合约名称 | 地址 | Etherscan |
|---------|------|-----------|
| WRMB Token | `0x96F784Ca9Eb514860c4C1592D92b86668DA41615` | [查看](https://sepolia.etherscan.io/address/0x96F784Ca9Eb514860c4C1592D92b86668DA41615) |
| WRMBFlashLoanRouter | `0x2eA251a0704A5df2e8f07f27a8EFcd2FA52C56b5` | [查看](https://sepolia.etherscan.io/address/0x2eA251a0704A5df2e8f07f27a8EFcd2FA52C56b5) |
| MockUniswapSwapTarget | `0x65C01c9B47416a4B8E17944E5aC48f98D8f0ca48` | [查看](https://sepolia.etherscan.io/address/0x65C01c9B47416a4B8E17944E5aC48f98D8f0ca48) |
| MockMorpho | `0x901d090218A091668738c2C6F51C87835279b020` | [查看](https://sepolia.etherscan.io/address/0x901d090218A091668738c2C6F51C87835279b020) |

### 现有合约

| 合约名称 | 地址 |
|---------|------|
| PoolManager | `0x751e5ba2FB508bba6c6D509fd93d610b92729F97` |
| FxUSD | `0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17` |
| WstETHPool | `0x5b15D8873a1D528B922D84Fde64941131eC54A10` |
| MockWstETH | `0x4709649873e9EE62B3330cFb35F35c1EB5051B08` |
| RevenuePool | `0x51f5Ef43B13e1c61c78Ee5D785C1749083B8916c` |

## 部署交易

### 合约部署

| 交易 | Hash | Gas |
|------|------|-----|
| WRMB Token | `0x4473aebd0c36e65191861621aa1de676cd7c25dd780ff3dba7eab0b388c6b23c` | 520,815 |
| MockMorpho | `0x601c4a1c0dd51e62b5c84768b3f109f6764d4b9b9bcb22c9e3afe52f628d221b` | 208,544 |
| MockUniswapSwapTarget | `0xae2474ddecf9fbf706e43012b441e84adf920f487bb4a1cab29243339706d85b` | 386,733 |
| WRMBFlashLoanRouter | `0x9bfcadc4e1a10287d4b69dc0800eb76e644667d9f0b9a0e37fed7feeb4870c94` | 2,106,335 |

### 配置交易

| 交易 | Hash | 描述 |
|------|------|------|
| Mint WRMB | `0x917d4a9cf4f07eadc92ad5e8e146f82ffda7447fd9feaab76e5bb60af3adb4d0` | 铸造 100,000 WRMB |
| Set Revenue Pool | `0xe509145008859f990a0913097b61bfc037aa202ca217e08b0f0722c61642b15f` | 设置收益池 |
| Approve Target | `0x6976b07e3dd6ce1a72a8f1fd8a2dc7331ebc346659c447cffc1fc1febf514f30` | 批准交换目标 |
| Mint to Morpho | `0x58d09a59766a3eb9df51d7385990141ef91f5d18653a58d78225b4486f05e726` | 铸造 wstETH 到 Morpho |
| Mint to SwapTarget | `0x7fd95638eaa98b759925c1f10c2b9a63736505b8e878cda56b80c283ae87ab24` | 铸造 wstETH 到 SwapTarget |

### 开仓交易

| 交易 | Hash | 描述 |
|------|------|------|
| Swap WRMB | `0xfd9ef77ec62edf08495e4f9ff553f226ff075e99f7403ee59893d59f0bb88022` | WRMB → wstETH |
| Approve wstETH | `0xbcec4fc4a79c3e21e93d6fd5f0d7cfa323a219ac9eb93f8a079dd3aa6d2602a7` | 授权 wstETH |
| Approve Router | `0xb119348e05b00e95cefcc0573f876b5c3f632e65a679ad7220f2758a22ffcf64` | 授权路由器 |
| Open Position | `0xcf711c62bac858765dc3317eecece290e96e1143635fdaa37f973c864664e033` | 闪电贷开仓 |

## 开仓结果

### 参数

| 参数 | 值 |
|------|-----|
| WRMB 输入 | 1,000 WRMB |
| 闪电贷数量 | 5 wstETH |
| 从 WRMB 获得的抵押品 | 1 wstETH |
| 总抵押品 | 6 wstETH |
| 铸造的 fxUSD | 9,000 fxUSD |
| 目标债务比率 | 50% |

### 结果

- ✅ 开仓成功
- ✅ 用户拥有 12 个仓位 NFT
- ✅ 所有合约已验证

## Gas 消耗

| 项目 | Gas | 成本 (ETH) |
|------|-----|------------|
| 总 Gas | 4,093,132 | 0.000256710183490468 |
| 平均 Gas 价格 | 0.0627172 gwei | - |

## 合约验证状态

| 合约 | 状态 |
|------|------|
| WRMB Token | ✅ 已验证 |
| WRMBFlashLoanRouter | ✅ 已验证 |
| MockUniswapSwapTarget | ✅ 已验证 |
| MockMorpho | ✅ 已验证 |

## 使用示例

### 1. 获取 WRMB

```solidity
// WRMB 代币地址
address wrmb = 0x96F784Ca9Eb514860c4C1592D92b86668DA41615;

// 铸造 WRMB（测试环境）
MockERC20(wrmb).mint(user, 1000 ether);
```

### 2. 通过 WRMB 开仓

```solidity
// 路由器地址
address router = 0x2eA251a0704A5df2e8f07f27a8EFcd2FA52C56b5;

// 授权 WRMB
IERC20(wrmb).approve(swapTarget, wrmbAmount);

// 交换 WRMB -> wstETH
uint256 collateral = MockUniswapSwapTarget(swapTarget).swapWRMBToCollateral(
    wrmbAmount,
    0,
    user
);

// 授权 wstETH
IERC20(wstETH).approve(router, collateral);

// 执行闪电贷开仓
WRMBFlashLoanRouter(router).openOrAddPositionFlashLoanV2(
    params,
    wstETHPool,
    0, // 新仓位
    flashLoanAmount,
    hookData
);
```

### 3. 查询仓位

```solidity
// 查询用户仓位数量
uint256 balance = IERC721(wstETHPool).balanceOf(user);

// 查询仓位详情
(uint256 collateral, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
```

## 相关链接

- [WRMB Token on Etherscan](https://sepolia.etherscan.io/address/0x96F784Ca9Eb514860c4C1592D92b86668DA41615)
- [WRMBFlashLoanRouter on Etherscan](https://sepolia.etherscan.io/address/0x2eA251a0704A5df2e8f07f27a8EFcd2FA52C56b5)
- [MockUniswapSwapTarget on Etherscan](https://sepolia.etherscan.io/address/0x65C01c9B47416a4B8E17944E5aC48f98D8f0ca48)
- [MockMorpho on Etherscan](https://sepolia.etherscan.io/address/0x901d090218A091668738c2C6F51C87835279b020)

## 文件位置

- 部署脚本: `script/OpenPositionWithWRMBFlashLoan.s.sol`
- 部署地址: `deployments/sepolia-latest.json`
- 交易记录: `broadcast/OpenPositionWithWRMBFlashLoan.s.sol/11155111/run-latest.json`

## 下一步

1. ✅ 部署完成
2. ✅ 合约验证
3. ✅ 开仓测试
4. [ ] 前端集成
5. [ ] 主网部署

---

**部署状态**: ✅ 成功

**最后更新**: 2024-12-25
