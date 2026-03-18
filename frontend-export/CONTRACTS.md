# Fx Protocol Sepolia Deployment Docs

**Date**: 2025-12-01
**Network**: Sepolia (Chain ID: 11155111)

## Summary

| Contract Name | Address | Description |
|Data Type|Address|Description|
|---|---|---|
| EmptyContract | `0x91e4c6a9DBc015C1b4372D5d403DF0310d636C56` | - |
| FxUSD | [0x5BbCD7179c35a3c32e106D40f6626BAC1aBDFf1A](https://sepolia.etherscan.io/address/0x5BbCD7179c35a3c32e106D40f6626BAC1aBDFf1A) | FxUSD 代币合约 (Stablecoin)，也是系统的核心入口之一，处理 Mint/Burn (Regeneracy logic)。 |
| FxUSDBasePool | [0x5832C9C2c5C620049c769320F634E8E62EBD7dfd](https://sepolia.etherscan.io/address/0x5832C9C2c5C620049c769320F634E8E62EBD7dfd) | Pool 的基类合约/代理，包含基础的抵押借贷逻辑。 |
| MockETHOracle | `0x607cdA08e557e70d32581fe8977c78D7Dc42E9da` | - |
| MockUSDC | [0x5c41C1ecFF1886aae39B02a7002BD944EA4BfC70](https://sepolia.etherscan.io/address/0x5c41C1ecFF1886aae39B02a7002BD944EA4BfC70) | 测试用 USDC 代币。 |
| MockUSDCOracle | `0xa7b40bc205E3373d75B852dc61699F284e38dAbf` | - |
| MockWstETH | [0x583e7ceCE9cD65c3d99E1689Fb9Ab1A26d7E0f68](https://sepolia.etherscan.io/address/0x583e7ceCE9cD65c3d99E1689Fb9Ab1A26d7E0f68) | 测试用 wstETH 代币。 |
| PegKeeper | [0x24A59Ca0817Eac33DE625e1d238DEc1e1476Bf8C](https://sepolia.etherscan.io/address/0x24A59Ca0817Eac33DE625e1d238DEc1e1476Bf8C) | 锚定保持器，用于维持 FxUSD 价格锚定。 |
| PoolManager | [0xC2349e20Ed3b49BBd7157a8DB4Ab52f1E5E6F7D7](https://sepolia.etherscan.io/address/0xC2349e20Ed3b49BBd7157a8DB4Ab52f1E5E6F7D7) | 核心管理合约，负责管理所有的 Pool，注册 Pool，以及全局参数配置。 |
| ProxyAdmin | [0xad0AcF66b006075A76a26D8BF1D10CBd332D4Ffd](https://sepolia.etherscan.io/address/0xad0AcF66b006075A76a26D8BF1D10CBd332D4Ffd) | - |
| ReservePool | [0xdAf9c30cdF80061346214eE720fF89C150e1F581](https://sepolia.etherscan.io/address/0xdAf9c30cdF80061346214eE720fF89C150e1F581) | 储备池，存储系统收益和储备金。 |
| RevenuePool | [0x3d1C8e5f3274daED178d31A8F7fF377343650bCB](https://sepolia.etherscan.io/address/0x3d1C8e5f3274daED178d31A8F7fF377343650bCB) | 收入池，收集系统产生的费用。 |
| WstETHPool | [0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae](https://sepolia.etherscan.io/address/0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae) | 具体的 Pool 实例 (wstETH 抵押品)，使用 AaveFundingPool 逻辑。 |
| WstETHPriceOracle | [0xAB51e1841a6f49222Ec13412076F53b0a4Eb2529](https://sepolia.etherscan.io/address/0xAB51e1841a6f49222Ec13412076F53b0a4Eb2529) | 预言机适配器 (Mock for Testnet)，提供 wstETH 价格。 |


## Contract Details

### FxUSD
- **Address**: `0x5BbCD7179c35a3c32e106D40f6626BAC1aBDFf1A`
- **Source**: core/FxUSDRegeneracy.sol/FxUSDRegeneracy.json

#### ✍️ Write Functions
- `approve(address spender, uint256 amount)`
- `autoRedeem(uint256 _amountIn, address _receiver, uint256[] _minOuts)`
- `burn(address from, uint256 amount)`
- `buyback(uint256 amountIn, address receiver, bytes data)`
- `decreaseAllowance(address spender, uint256 subtractedValue)`
- `earn(address , uint256 , address )`
- `grantRole(bytes32 role, address account)`
- `increaseAllowance(address spender, uint256 addedValue)`
- `initialize(string _name, string _symbol)`
- `initializeV2()`
- `mint(address , uint256 , address , uint256 )`
- `mint(address to, uint256 amount)`
- `mintAndEarn(address , uint256 , address , uint256 )`
- `onRebalanceWithStable(uint256 amountStableToken, uint256 amountFxUSD)`
- `permit(address owner, address spender, uint256 value, uint256 deadline, uint8 v, bytes32 r, bytes32 s)`
- `redeem(address _baseToken, uint256 _amountIn, address _receiver, uint256 _minOut)`
- `redeemFrom(address _pool, uint256 _amountIn, address _receiver, uint256 _minOut)`
- `renounceRole(bytes32 role, address account)`
- `revokeRole(bytes32 role, address account)`
- `transfer(address to, uint256 amount)`
- `transferFrom(address from, address to, uint256 amount)`
- `unwrap(address _baseToken, uint256 _amount, address _receiver)`
- `wrap(address _baseToken, uint256 _amount, address _receiver)`
- `wrapFrom(address _pool, uint256 _amount, address _receiver)`

#### 🔍 View Functions
- `DEFAULT_ADMIN_ROLE() -> (bytes32 )`
- `DOMAIN_SEPARATOR() -> (bytes32 )`
- `MIGRATOR_ROLE() -> (bytes32 )`
- `allowance(address owner, address spender) -> (uint256 )`
- `balanceOf(address account) -> (uint256 )`
- `decimals() -> (uint8 )`
- `eip712Domain() -> (bytes1 fields, string name, string version, uint256 chainId, address verifyingContract, bytes32 salt, uint256[] extensions)`
- `getMarkets() -> (address[] _tokens)`
- `getRebalancePools() -> (address[] _pools)`
- `getRoleAdmin(bytes32 role) -> (bytes32 )`
- `hasRole(bytes32 role, address account) -> (bool )`
- `isUnderCollateral() -> (bool )`
- `legacyTotalSupply() -> (uint256 )`
- `markets(address ) -> (address fToken, address treasury, address market, uint256 mintCap, uint256 managed)`
- `name() -> (string )`
- `nav() -> (uint256 _nav)`
- `nonces(address owner) -> (uint256 )`
- `pegKeeper() -> (address )`
- `poolManager() -> (address )`
- `stableReserve() -> (uint96 owned, uint96 managed, uint8 decimals)`
- `stableToken() -> (address )`
- `supportsInterface(bytes4 interfaceId) -> (bool )`
- `symbol() -> (string )`
- `totalSupply() -> (uint256 )`

#### 📡 Events
- `event AddMarket(address indexed baseToken, uint256 mintCap)`
- `event AddRebalancePool(address indexed baseToken, address indexed pool)`
- `event Approval(address indexed owner, address indexed spender, uint256 value)`
- `event Buyback(uint256 amountStable, uint256 amountFxUSD, uint256 bonusFxUSD)`
- `event EIP712DomainChanged()`
- `event Initialized(uint8 version)`
- `event RebalanceWithStable(uint256 amountStable, uint256 amountFxUSD)`
- `event RemoveRebalancePool(address indexed baseToken, address indexed pool)`
- `event RoleAdminChanged(bytes32 indexed role, bytes32 indexed previousAdminRole, bytes32 indexed newAdminRole)`
- `event RoleGranted(bytes32 indexed role, address indexed account, address indexed sender)`
- `event RoleRevoked(bytes32 indexed role, address indexed account, address indexed sender)`
- `event Transfer(address indexed from, address indexed to, uint256 value)`
- `event Unwrap(address indexed baseToken, address indexed owner, address indexed receiver, uint256 amount)`
- `event UpdateMintCap(address indexed baseToken, uint256 oldCap, uint256 newCap)`
- `event Wrap(address indexed baseToken, address indexed owner, address indexed receiver, uint256 amount)`

---

### FxUSDBasePool
- **Address**: `0x5832C9C2c5C620049c769320F634E8E62EBD7dfd`
- **Source**: core/FxUSDBasePool.sol/FxUSDBasePool.json

#### ✍️ Write Functions
- `alloc(address asset, address strategy, uint96 capacity)`
- `approve(address spender, uint256 value)`
- `arbitrage(address srcToken, uint256 amountIn, address receiver, bytes data)`
- `deposit(address receiver, address tokenIn, uint256 amountTokenToDeposit, uint256 minSharesOut)`
- `grantRole(bytes32 role, address account)`
- `initialize(address admin, string _name, string _symbol, uint256 _stableDepegPrice, uint256 _redeemCoolDownPeriod)`
- `instantRedeem(address receiver, uint256 amountSharesToRedeem)`
- `instantRedeemNoFee(address receiver, uint256 amountSharesToRedeem)`
- `kill(address asset)`
- `liquidate(address pool, address tokenIn, uint256 maxAmount, uint256 minCollOut)`
- `manage(address asset, uint256 amount)`
- `permit(address owner, address spender, uint256 value, uint256 deadline, uint8 v, bytes32 r, bytes32 s)`
- `rebalance(address pool, address tokenIn, uint256 maxAmount, uint256 minCollOut)`
- `rebalance(address pool, int16 tickId, address tokenIn, uint256 maxAmount, uint256 minCollOut)`
- `redeem(address receiver, uint256 amountSharesToRedeem)`
- `renounceRole(bytes32 role, address callerConfirmation)`
- `requestRedeem(uint256 shares)`
- `revokeRole(bytes32 role, address account)`
- `transfer(address to, uint256 value)`
- `transferFrom(address from, address to, uint256 value)`
- `updateInstantRedeemFeeRatio(uint256 newRatio)`
- `updateRedeemCoolDownPeriod(uint256 newPeriod)`
- `updateStableDepegPrice(uint256 newPrice)`

#### 🔍 View Functions
- `ASSET_MANAGER_ROLE() -> (bytes32 )`
- `DEFAULT_ADMIN_ROLE() -> (bytes32 )`
- `DOMAIN_SEPARATOR() -> (bytes32 )`
- `NO_INSTANT_REDEEM_FEE_ROLE() -> (bytes32 )`
- `allocations(address ) -> (address strategy, uint96 capacity)`
- `allowance(address owner, address spender) -> (uint256 )`
- `balanceOf(address account) -> (uint256 )`
- `decimals() -> (uint8 )`
- `eip712Domain() -> (bytes1 fields, string name, string version, uint256 chainId, address verifyingContract, bytes32 salt, uint256[] extensions)`
- `fxUSDPriceOracle() -> (address )`
- `getRoleAdmin(bytes32 role) -> (bytes32 )`
- `getStableTokenPrice() -> (uint256 )`
- `getStableTokenPriceWithScale() -> (uint256 )`
- `hasRole(bytes32 role, address account) -> (bool )`
- `instantRedeemFeeRatio() -> (uint256 )`
- `name() -> (string )`
- `nav() -> (uint256 )`
- `nonces(address owner) -> (uint256 )`
- `pegKeeper() -> (address )`
- `poolManager() -> (address )`
- `previewDeposit(address tokenIn, uint256 amountTokenToDeposit) -> (uint256 amountSharesOut)`
- `previewRedeem(uint256 amountSharesToRedeem) -> (uint256 amountYieldOut, uint256 amountStableOut)`
- `redeemCoolDownPeriod() -> (uint256 )`
- `redeemRequests(address ) -> (uint128 amount, uint128 unlockAt)`
- `stableDepegPrice() -> (uint256 )`
- `stableToken() -> (address )`
- `supportsInterface(bytes4 interfaceId) -> (bool )`
- `symbol() -> (string )`
- `totalStableToken() -> (uint256 )`
- `totalSupply() -> (uint256 )`
- `totalYieldToken() -> (uint256 )`
- `yieldToken() -> (address )`

#### 📡 Events
- `event Approval(address indexed owner, address indexed spender, uint256 value)`
- `event Arbitrage(address indexed caller, address indexed tokenIn, uint256 amountIn, uint256 amountOut, uint256 bonusOut)`
- `event Deposit(address indexed caller, address indexed receiver, address indexed tokenIn, uint256 amountDeposited, uint256 amountSharesOut)`
- `event EIP712DomainChanged()`
- `event Initialized(uint64 version)`
- `event InstantRedeem(address indexed caller, address indexed receiver, uint256 amountSharesToRedeem, uint256 amountYieldTokenOut, uint256 amountStableTokenOut)`
- `event Rebalance(address indexed caller, address indexed tokenIn, uint256 amountTokenIn, uint256 amountCollateral, uint256 amountYieldToken, uint256 amountStableToken)`
- `event Redeem(address indexed caller, address indexed receiver, uint256 amountSharesToRedeem, uint256 amountYieldTokenOut, uint256 amountStableTokenOut)`
- `event RequestRedeem(address indexed caller, uint256 shares, uint256 unlockAt)`
- `event RoleAdminChanged(bytes32 indexed role, bytes32 indexed previousAdminRole, bytes32 indexed newAdminRole)`
- `event RoleGranted(bytes32 indexed role, address indexed account, address indexed sender)`
- `event RoleRevoked(bytes32 indexed role, address indexed account, address indexed sender)`
- `event Transfer(address indexed from, address indexed to, uint256 value)`
- `event UpdateInstantRedeemFeeRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateRedeemCoolDownPeriod(uint256 oldPeriod, uint256 newPeriod)`
- `event UpdateStableDepegPrice(uint256 oldPrice, uint256 newPrice)`

---

### MockUSDC
- **Address**: `0x5c41C1ecFF1886aae39B02a7002BD944EA4BfC70`
- **Source**: mocks/MockERC20.sol/MockERC20.json

#### ✍️ Write Functions
- `approve(address spender, uint256 value)`
- `mint(address _recipient, uint256 _amount)`
- `transfer(address to, uint256 value)`
- `transferFrom(address from, address to, uint256 value)`

#### 🔍 View Functions
- `allowance(address owner, address spender) -> (uint256 )`
- `balanceOf(address account) -> (uint256 )`
- `decimals() -> (uint8 )`
- `name() -> (string )`
- `symbol() -> (string )`
- `totalSupply() -> (uint256 )`

#### 📡 Events
- `event Approval(address indexed owner, address indexed spender, uint256 value)`
- `event Transfer(address indexed from, address indexed to, uint256 value)`

---

### MockWstETH
- **Address**: `0x583e7ceCE9cD65c3d99E1689Fb9Ab1A26d7E0f68`
- **Source**: mocks/MockERC20.sol/MockERC20.json

#### ✍️ Write Functions
- `approve(address spender, uint256 value)`
- `mint(address _recipient, uint256 _amount)`
- `transfer(address to, uint256 value)`
- `transferFrom(address from, address to, uint256 value)`

#### 🔍 View Functions
- `allowance(address owner, address spender) -> (uint256 )`
- `balanceOf(address account) -> (uint256 )`
- `decimals() -> (uint8 )`
- `name() -> (string )`
- `symbol() -> (string )`
- `totalSupply() -> (uint256 )`

#### 📡 Events
- `event Approval(address indexed owner, address indexed spender, uint256 value)`
- `event Transfer(address indexed from, address indexed to, uint256 value)`

---

### PegKeeper
- **Address**: `0x24A59Ca0817Eac33DE625e1d238DEc1e1476Bf8C`
- **Source**: core/PegKeeper.sol/PegKeeper.json

#### ✍️ Write Functions
- `buyback(uint256 amountIn, bytes data)`
- `grantRole(bytes32 role, address account)`
- `initialize(address admin, address _converter, address _curvePool)`
- `onSwap(address srcToken, address targetToken, uint256 amountIn, bytes data)`
- `renounceRole(bytes32 role, address callerConfirmation)`
- `revokeRole(bytes32 role, address account)`
- `stabilize(address srcToken, uint256 amountIn, bytes data)`
- `updateConverter(address newConverter)`
- `updateCurvePool(address newPool)`
- `updatePriceThreshold(uint256 newThreshold)`

#### 🔍 View Functions
- `BUYBACK_ROLE() -> (bytes32 )`
- `DEFAULT_ADMIN_ROLE() -> (bytes32 )`
- `STABILIZE_ROLE() -> (bytes32 )`
- `converter() -> (address )`
- `curvePool() -> (address )`
- `fxBASE() -> (address )`
- `fxUSD() -> (address )`
- `getFxUSDPrice() -> (uint256 )`
- `getRoleAdmin(bytes32 role) -> (bytes32 )`
- `hasRole(bytes32 role, address account) -> (bool )`
- `isBorrowAllowed() -> (bool )`
- `isFundingEnabled() -> (bool )`
- `isRedeemAllowed() -> (bool )`
- `priceThreshold() -> (uint256 )`
- `stable() -> (address )`
- `supportsInterface(bytes4 interfaceId) -> (bool )`

#### 📡 Events
- `event Initialized(uint64 version)`
- `event RoleAdminChanged(bytes32 indexed role, bytes32 indexed previousAdminRole, bytes32 indexed newAdminRole)`
- `event RoleGranted(bytes32 indexed role, address indexed account, address indexed sender)`
- `event RoleRevoked(bytes32 indexed role, address indexed account, address indexed sender)`
- `event UpdateConverter(address indexed oldConverter, address indexed newConverter)`
- `event UpdateCurvePool(address indexed oldPool, address indexed newPool)`
- `event UpdatePriceThreshold(uint256 oldThreshold, uint256 newThreshold)`

---

### PoolManager
- **Address**: `0xC2349e20Ed3b49BBd7157a8DB4Ab52f1E5E6F7D7`
- **Source**: core/PoolManager.sol/PoolManager.json

#### ✍️ Write Functions
- `alloc(address asset, address strategy, uint96 capacity)`
- `borrow(address longPool, address shortPool, uint256 amount)`
- `grantRole(bytes32 role, address account)`
- `harvest(address pool)`
- `initialize(address admin, uint256 _expenseRatio, uint256 _harvesterRatio, uint256 _flashLoanFeeRatio, address _treasury, address _revenuePool, address _reservePool)`
- `kill(address asset)`
- `liquidate(address pool, address receiver, uint256 maxFxUSD, uint256 maxStable)`
- `manage(address asset, uint256 amount)`
- `operate(address pool, uint256 positionId, int256 newColl, int256 newDebt)`
- `operate(address pool, uint256 positionId, int256 newColl, int256 newDebt, bool useStable)`
- `rebalance(address pool, address receiver, int16 tick, uint256 maxFxUSD, uint256 maxStable)`
- `rebalance(address pool, address receiver, uint256 maxFxUSD, uint256 maxStable)`
- `redeem(address pool, uint256 debts, uint256 minColls)`
- `redeemForSettle(address pool, uint256 debts)`
- `reduceDebt(address pool, uint256 amount)`
- `registerPool(address pool, uint96 collateralCapacity, uint96 debtCapacity)`
- `renounceRole(bytes32 role, address callerConfirmation)`
- `repay(address longPool, address shortPool, uint256 amount)`
- `repayByCreditNote(address longPool, address shortPool, uint256 amount)`
- `revokeRole(bytes32 role, address account)`
- `setPause(bool status)`
- `settleShortPool(address longPool, address shortPool, uint256 shortfall)`
- `updateCloseRevenuePool(address _newPool)`
- `updateExpenseRatio(uint32 newRewardsRatio, uint32 newFundingRatio, uint32 newLiquidationRatio)`
- `updateFlashLoanFeeRatio(uint32 newRatio)`
- `updateHarvesterRatio(uint32 newRatio)`
- `updateMiscRevenuePool(address _newPool)`
- `updateOpenRevenuePool(address _newPool)`
- `updatePoolCapacity(address pool, uint96 collateralCapacity, uint96 debtCapacity)`
- `updateRateProvider(address token, address provider)`
- `updateRedeemFeeRatio(uint32 newRatio)`
- `updateReservePool(address _newReservePool)`
- `updateShortBorrowCapacityRatio(address longPool, uint256 newRatio)`
- `updateThreshold(uint256 newThreshold)`
- `updateTreasury(address _newTreasury)`
- `withdrawAccumulatedPoolFee(address[] pools)`

#### 🔍 View Functions
- `ASSET_MANAGER_ROLE() -> (bytes32 )`
- `DEBT_REDUCER_ROLE() -> (bytes32 )`
- `DEFAULT_ADMIN_ROLE() -> (bytes32 )`
- `EMERGENCY_ROLE() -> (bytes32 )`
- `HARVESTER_ROLE() -> (bytes32 )`
- `accumulatedPoolCloseFees(address ) -> (uint256 )`
- `accumulatedPoolMiscFees(address ) -> (uint256 )`
- `accumulatedPoolOpenFees(address ) -> (uint256 )`
- `allocations(address ) -> (address strategy, uint96 capacity)`
- `closeRevenuePool() -> (address )`
- `configuration() -> (address )`
- `counterparty() -> (address )`
- `fxBASE() -> (address )`
- `fxUSD() -> (address )`
- `getFlashLoanFeeRatio() -> (uint256 )`
- `getFundingExpenseRatio() -> (uint256 )`
- `getHarvesterRatio() -> (uint256 )`
- `getLiquidationExpenseRatio() -> (uint256 )`
- `getPoolInfo(address pool) -> (uint256 collateralCapacity, uint256 collateralBalance, uint256 rawCollateral, uint256 debtCapacity, uint256 debtBalance)`
- `getRedeemFeeRatio() -> (uint256 )`
- `getRewardsExpenseRatio() -> (uint256 )`
- `getRoleAdmin(bytes32 role) -> (bytes32 )`
- `getTokenScalingFactor(address token) -> (uint256 )`
- `hasRole(bytes32 role, address account) -> (bool )`
- `miscRevenuePool() -> (address )`
- `openRevenuePool() -> (address )`
- `paused() -> (bool )`
- `permissionedLiquidationThreshold() -> (uint256 )`
- `reservePool() -> (address )`
- `rewardSplitter(address ) -> (address )`
- `shortBorrowCapacityRatio(address ) -> (uint256 )`
- `supportsInterface(bytes4 interfaceId) -> (bool )`
- `tokenRates(address ) -> (uint96 scalar, address rateProvider)`
- `treasury() -> (address )`
- `whitelist() -> (address )`

#### 📡 Events
- `event Harvest(address indexed caller, address indexed pool, uint256 amountRewards, uint256 amountFunding, uint256 performanceFee, uint256 harvestBounty)`
- `event Initialized(uint64 version)`
- `event Liquidate(address indexed pool, uint256 colls, uint256 fxUSDDebts, uint256 stableDebts)`
- `event Operate(address indexed pool, uint256 indexed position, int256 deltaColls, int256 deltaDebts, uint256 protocolFees)`
- `event Paused(address account)`
- `event Rebalance(address indexed pool, uint256 colls, uint256 fxUSDDebts, uint256 stableDebts)`
- `event RebalanceTick(address indexed pool, int16 indexed tick, uint256 colls, uint256 fxUSDDebts, uint256 stableDebts)`
- `event Redeem(address indexed pool, uint256 colls, uint256 debts, uint256 protocolFees)`
- `event RedeemForSettle(address indexed pool, uint256 colls, uint256 debts)`
- `event ReduceDebt(address indexed pool, uint256 amount)`
- `event RegisterPool(address indexed pool)`
- `event RoleAdminChanged(bytes32 indexed role, bytes32 indexed previousAdminRole, bytes32 indexed newAdminRole)`
- `event RoleGranted(bytes32 indexed role, address indexed account, address indexed sender)`
- `event RoleRevoked(bytes32 indexed role, address indexed account, address indexed sender)`
- `event Unpaused(address account)`
- `event UpdateCloseRevenuePool(address indexed oldPool, address indexed newPool)`
- `event UpdateFlashLoanFeeRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateFundingExpenseRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateHarvesterRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateLiquidationExpenseRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateMiscRevenuePool(address indexed oldPool, address indexed newPool)`
- `event UpdateOpenRevenuePool(address indexed oldPool, address indexed newPool)`
- `event UpdatePermissionedLiquidationThreshold(uint256 oldThreshold, uint256 newThreshold)`
- `event UpdatePoolCapacity(address indexed pool, uint256 collateralCapacity, uint256 debtCapacity)`
- `event UpdateRedeemFeeRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateReservePool(address indexed oldReservePool, address indexed newReservePool)`
- `event UpdateRewardSplitter(address indexed pool, address indexed oldSplitter, address indexed newSplitter)`
- `event UpdateRewardsExpenseRatio(uint256 oldRatio, uint256 newRatio)`
- `event UpdateShortBorrowCapacityRatio(address indexed longPool, uint256 oldRatio, uint256 newRatio)`
- `event UpdateTokenRate(address indexed token, uint256 scalar, address provider)`
- `event UpdateTreasury(address indexed oldTreasury, address indexed newTreasury)`

---

### ProxyAdmin
- **Address**: `0xad0AcF66b006075A76a26D8BF1D10CBd332D4Ffd`
- **Source**: helpers/ProxyAdmin.sol/ProxyAdmin.json

#### ✍️ Write Functions
- `renounceOwnership()`
- `transferOwnership(address newOwner)`
- `upgradeAndCall(address proxy, address implementation, bytes data)`

#### 🔍 View Functions
- `UPGRADE_INTERFACE_VERSION() -> (string )`
- `owner() -> (address )`

#### 📡 Events
- `event OwnershipTransferred(address indexed previousOwner, address indexed newOwner)`

---

### ReservePool
- **Address**: `0xdAf9c30cdF80061346214eE720fF89C150e1F581`
- **Source**: core/ReservePool.sol/ReservePool.json

#### ✍️ Write Functions
- `grantRole(bytes32 role, address account)`
- `renounceRole(bytes32 role, address callerConfirmation)`
- `requestBonus(address _token, address _recipient, uint256 _bonus)`
- `revokeRole(bytes32 role, address account)`
- `withdrawFund(address _token, uint256 amount, address _recipient)`

#### 🔍 View Functions
- `DEFAULT_ADMIN_ROLE() -> (bytes32 )`
- `POOL_MANAGER_ROLE() -> (bytes32 )`
- `getBalance(address token) -> (uint256 )`
- `getRoleAdmin(bytes32 role) -> (bytes32 )`
- `hasRole(bytes32 role, address account) -> (bool )`
- `supportsInterface(bytes4 interfaceId) -> (bool )`

#### 📡 Events
- `event RequestBonus(address indexed token, address indexed receiver, uint256 bonus)`
- `event RoleAdminChanged(bytes32 indexed role, bytes32 indexed previousAdminRole, bytes32 indexed newAdminRole)`
- `event RoleGranted(bytes32 indexed role, address indexed account, address indexed sender)`
- `event RoleRevoked(bytes32 indexed role, address indexed account, address indexed sender)`

---

### RevenuePool
- **Address**: `0x3d1C8e5f3274daED178d31A8F7fF377343650bCB`
- **Source**: helpers/RevenuePool.sol/RevenuePool.json

#### ✍️ Write Functions
- `addRewardToken(address _token, address _burner, uint32 _stakerRatio, uint32 _treasuryRatio, uint32 _lockerRatio)`
- `claim()`
- `depositReward(address token, uint256 amount)`
- `removeRewardToken(uint256 _index)`
- `renounceOwnership()`
- `split(address token)`
- `transferOwnership(address newOwner)`
- `updateEcosystem(address _ecosystem)`
- `updateRewardTokenBurner(address _token, address _burner)`
- `updateRewardTokenRatio(uint256 _index, uint32 _stakerRatio, uint32 _treasuryRatio, uint32 _lockerRatio)`
- `updateStaker(address _staker)`
- `updateTreasury(address _treasury)`

#### 🔍 View Functions
- `burners(address ) -> (address )`
- `ecosystem() -> (address )`
- `getRewardCount() -> (uint256 )`
- `owner() -> (address )`
- `rewards(uint256 ) -> (address token, uint32 stakerRatio, uint32 treasuryRatio, uint32 lockerRatio)`
- `staker() -> (address )`
- `treasury() -> (address )`

#### 📡 Events
- `event AddRewardToken(address token, address burner, uint256 stakerRatio, uint256 treasuryRatio, uint256 lockerRatio)`
- `event OwnershipTransferred(address indexed previousOwner, address indexed newOwner)`
- `event RemoveRewardToken(address token)`
- `event UpdateEcosystem(address ecosystem)`
- `event UpdateRewardTokenBurner(address token, address burner)`
- `event UpdateRewardTokenRatio(address token, uint256 stakerRatio, uint256 treasuryRatio, uint256 lockerRatio)`
- `event UpdateStaker(address staker)`
- `event UpdateTreasury(address treasury)`

---

### WstETHPool
- **Address**: `0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae`
- **Source**: core/pool/AaveFundingPool.sol/AaveFundingPool.json

#### ✍️ Write Functions
- `approve(address to, uint256 tokenId)`
- `getRootNodeAndCompress(uint256 node)`
- `grantRole(bytes32 role, address account)`
- `initialize(address admin, string name_, string symbol_, address _collateralToken, address _priceOracle)`
- `liquidate(uint256 maxRawDebts, uint256 reservedRawColls)`
- `operate(uint256 positionId, int256 newRawColl, int256 newRawDebt, address owner)`
- `rebalance(int16 tick, uint256 maxRawDebts)`
- `rebalance(uint256 maxRawDebts)`
- `redeem(uint256 rawDebts, bool allowTickNotMoved)`
- `redeem(uint256 rawDebts)`
- `reduceCollateral(uint256 amount)`
- `reduceDebt(uint256 rawAmount)`
- `renounceRole(bytes32 role, address callerConfirmation)`
- `revokeRole(bytes32 role, address account)`
- `safeTransferFrom(address from, address to, uint256 tokenId)`
- `safeTransferFrom(address from, address to, uint256 tokenId, bytes data)`
- `setApprovalForAll(address operator, bool approved)`
- `transferFrom(address from, address to, uint256 tokenId)`
- `updateBorrowAndRedeemStatus(bool borrowStatus, bool redeemStatus)`
- `updateCounterparty(address newCounterparty)`
- `updateDebtRatioRange(uint256 minRatio, uint256 maxRatio)`
- `updateLiquidateRatios(uint256 debtRatio, uint256 bonusRatio)`
- `updateMaxRedeemRatioPerTick(uint256 ratio)`
- `updatePriceOracle(address newOracle)`
- `updateRebalanceRatios(uint256 debtRatio, uint256 bonusRatio)`

#### 🔍 View Functions
- `DEFAULT_ADMIN_ROLE() -> (bytes32 )`
- `EMERGENCY_ROLE() -> (bytes32 )`
- `TREE_COMPRESS_ROLE() -> (bytes32 )`
- `balanceOf(address owner) -> (uint256 )`
- `borrowRateSnapshot() -> (uint128 borrowIndex, uint80 lastInterestRate, uint48 timestamp)`
- `collateralToken() -> (address )`
- `configuration() -> (address )`
- `counterparty() -> (address )`
- `fxUSD() -> (address )`
- `getApproved(uint256 tokenId) -> (address )`
- `getDebtAndCollateralIndex() -> (uint256 , uint256 )`
- `getDebtAndCollateralShares() -> (uint256 , uint256 )`
- `getDebtRatioRange() -> (uint256 , uint256 )`
- `getLiquidateRatios() -> (uint256 , uint256 )`
- `getMaxRedeemRatioPerTick() -> (uint256 )`
- `getNextPositionId() -> (uint32 )`
- `getNextTreeNodeId() -> (uint48 )`
- `getPosition(uint256 tokenId) -> (uint256 rawColls, uint256 rawDebts)`
- `getPositionDebtRatio(uint256 tokenId) -> (uint256 debtRatio)`
- `getRebalanceRatios() -> (uint256 , uint256 )`
- `getRoleAdmin(bytes32 role) -> (bytes32 )`
- `getTopTick() -> (int16 )`
- `getTotalRawCollaterals() -> (uint256 )`
- `getTotalRawDebts() -> (uint256 )`
- `hasRole(bytes32 role, address account) -> (bool )`
- `isApprovedForAll(address owner, address operator) -> (bool )`
- `isBorrowPaused() -> (bool )`
- `isRedeemPaused() -> (bool )`
- `name() -> (string )`
- `ownerOf(uint256 tokenId) -> (address )`
- `poolManager() -> (address )`
- `positionData(uint256 ) -> (int16 tick, uint48 nodeId, uint96 colls, uint96 debts)`
- `positionMetadata(uint256 ) -> (bytes32 )`
- `priceOracle() -> (address )`
- `supportsInterface(bytes4 interfaceId) -> (bool )`
- `symbol() -> (string )`
- `tickBitmap(int8 ) -> (uint256 )`
- `tickData(int256 ) -> (uint48 )`
- `tickTreeData(uint256 ) -> (bytes32 metadata, bytes32 value)`
- `tokenURI(uint256 tokenId) -> (string )`

#### 📡 Events
- `event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId)`
- `event ApprovalForAll(address indexed owner, address indexed operator, bool approved)`
- `event CollateralIndexSnapshot(uint256 index)`
- `event DebtIndexSnapshot(uint256 index)`
- `event Initialized(uint64 version)`
- `event PositionSnapshot(uint256 position, int16 tick, uint256 collShares, uint256 debtShares, uint256 price)`
- `event RoleAdminChanged(bytes32 indexed role, bytes32 indexed previousAdminRole, bytes32 indexed newAdminRole)`
- `event RoleGranted(bytes32 indexed role, address indexed account, address indexed sender)`
- `event RoleRevoked(bytes32 indexed role, address indexed account, address indexed sender)`
- `event TickMovement(int16 oldTick, int16 newTick, uint256 collShares, uint256 debtShares, uint256 price)`
- `event Transfer(address indexed from, address indexed to, uint256 indexed tokenId)`
- `event UpdateBorrowStatus(bool status)`
- `event UpdateCounterparty(address oldCounterparty, address newCounterparty)`
- `event UpdateDebtRatioRange(uint256 minDebtRatio, uint256 maxDebtRatio)`
- `event UpdateLiquidateRatios(uint256 debtRatio, uint256 bonusRatio)`
- `event UpdateMaxRedeemRatioPerTick(uint256 ratio)`
- `event UpdatePriceOracle(address oldOracle, address newOracle)`
- `event UpdateRebalanceRatios(uint256 debtRatio, uint256 bonusRatio)`
- `event UpdateRedeemStatus(bool status)`

---

### WstETHPriceOracle
- **Address**: `0xAB51e1841a6f49222Ec13412076F53b0a4Eb2529`
- **Source**: mocks/MockPriceOracle.sol/MockPriceOracle.json

#### ✍️ Write Functions
- `setPrices(uint256 _anchorPrice, uint256 _minPrice, uint256 _maxPrice)`

#### 🔍 View Functions
- `anchorPrice() -> (uint256 )`
- `getExchangePrice() -> (uint256 )`
- `getLiquidatePrice() -> (uint256 )`
- `getPrice() -> (uint256 , uint256 , uint256 )`
- `getRedeemPrice() -> (uint256 )`
- `maxPrice() -> (uint256 )`
- `minPrice() -> (uint256 )`

#### 📡 Events
- `event UpdateMaxPriceDeviation(uint256 oldValue, uint256 newValue)`

---
