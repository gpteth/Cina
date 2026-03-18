# Fx Protocol Architecture Guide

## System Overview

The Fx Protocol is a decentralized stablecoin protocol built on Ethereum. It allows users to mint FxUSD stablecoins by depositing collateral (like wstETH or USDC) into collateral-specific pools.

## Contract Architecture

```mermaid
graph TB
    User["User/Frontend"]
    
    subgraph "Core Contracts"
        FxUSD["FxUSD<br/>(Stablecoin Token)"]
        PoolManager["PoolManager<br/>(Central Manager)"]
        PegKeeper["PegKeeper<br/>(Price Stabilizer)"]
    end
    
    subgraph "Pool Contracts"
        WstETHPool["WstETHPool<br/>(wstETH Collateral)"]
        USDCPool["USDCPool<br/>(USDC Collateral)"]
    end
    
    subgraph "Support Contracts"
        ReservePool["ReservePool<br/>(Reserve Fund)"]
        RevenuePool["RevenuePool<br/>(Fee Collection)"]
        Oracles["Price Oracles<br/>(Price Feeds)"]
    end
    
    subgraph "External Tokens"
        MockUSDC["MockUSDC<br/>(Test Token)"]
        MockWstETH["MockWstETH<br/>(Test Token)"]
    end
    
    User -->|Mint/Redeem| FxUSD
    User -->|Deposit/Borrow| WstETHPool
    User -->|Deposit/Borrow| USDCPool
    
    FxUSD -->|Manages| PoolManager
    PoolManager -->|Controls| WstETHPool
    PoolManager -->|Controls| USDCPool
    PoolManager -->|Manages| ReservePool
    PoolManager -->|Manages| RevenuePool
    
    WstETHPool -->|Uses| Oracles
    USDCPool -->|Uses| Oracles
    
    FxUSD -->|Stabilizes| PegKeeper
    PegKeeper -->|Interacts| WstETHPool
    
    WstETHPool -->|Accepts| MockWstETH
    USDCPool -->|Accepts| MockUSDC
```

## Contract Relationships

### FxUSD (Stablecoin Token)
- **Role**: Core stablecoin token contract
- **Key Functions**: 
  - `mint()` - Create new FxUSD tokens
  - `burn()` - Destroy FxUSD tokens
  - `redeem()` - Exchange FxUSD for collateral
  - `wrap()` / `unwrap()` - Convert between FxUSD and collateral
- **Interactions**: 
  - Calls PoolManager for minting/burning
  - Calls PegKeeper for price stabilization
  - Manages market data and rebalance pools

### PoolManager (Central Manager)
- **Role**: Orchestrates all pools and global parameters
- **Key Functions**:
  - `registerPool()` - Register new collateral pools
  - `operate()` - Manage user positions
  - `borrow()` / `repay()` - Manage debt
  - `liquidate()` - Liquidate undercollateralized positions
  - `harvest()` - Collect protocol fees
- **Interactions**:
  - Controls all Pool contracts
  - Manages ReservePool and RevenuePool
  - Enforces global protocol parameters

### Pool Contracts (WstETHPool, USDCPool, etc.)
- **Role**: Manage collateral-specific lending/borrowing
- **Key Functions**:
  - `deposit()` - Add collateral
  - `redeem()` - Withdraw collateral
  - `operate()` - Manage positions
  - `liquidate()` - Liquidate positions
- **Interactions**:
  - Receive instructions from PoolManager
  - Manage user positions as NFTs
  - Track collateral and debt

### PegKeeper (Price Stabilizer)
- **Role**: Maintain FxUSD price peg to $1
- **Key Functions**:
  - `stabilize()` - Stabilize price when above peg
  - `buyback()` - Buy back FxUSD when below peg
- **Interactions**:
  - Monitors FxUSD price
  - Interacts with pools for arbitrage
  - Manages price stability

### ReservePool (Reserve Fund)
- **Role**: Store protocol reserves and emergency funds
- **Key Functions**:
  - `withdrawFund()` - Withdraw reserves
  - `requestBonus()` - Request emergency funds
- **Interactions**:
  - Receives fees from PoolManager
  - Provides emergency liquidity

### RevenuePool (Fee Collection)
- **Role**: Collect and distribute protocol fees
- **Key Functions**:
  - `depositReward()` - Deposit fees
  - `split()` - Distribute fees to stakeholders
  - `claim()` - Claim rewards
- **Interactions**:
  - Receives fees from PoolManager
  - Distributes to stakers and treasury

## Data Flow

### Mint Operation Flow
```
User → FxUSD.mint() 
  → PoolManager.operate() 
    → Pool.deposit() (collateral)
    → FxUSD.mint() (new tokens)
  → User receives FxUSD
```

### Redeem Operation Flow
```
User → FxUSD.redeem()
  → PoolManager.redeem()
    → Pool.redeem() (withdraw collateral)
    → FxUSD.burn() (destroy tokens)
  → User receives collateral
```

### Liquidation Flow
```
Monitor → Detect undercollateralized position
  → PoolManager.liquidate()
    → Pool.liquidate()
    → Liquidator receives collateral + bonus
    → Position closed
```

## Key Concepts

### Positions
- Each user's borrowing is tracked as an NFT position
- Position contains: collateral amount, debt amount, collateral type
- Positions can be transferred between users

### Collateral Ratio
- Minimum ratio of collateral value to debt value
- Example: 150% means $150 collateral for every $100 debt
- Below minimum ratio = liquidation risk

### Debt Ratio
- Ratio of debt to total collateral in a pool
- Used to determine pool health
- Affects borrowing costs and liquidation parameters

### Rebalancing
- Process of adjusting pool composition
- Triggered when debt ratio exceeds thresholds
- Helps maintain protocol stability

### Liquidation
- Forced closure of undercollateralized positions
- Liquidator receives collateral + bonus
- Protects protocol from bad debt

## Role and Permission Structure

### User Roles
- **Depositor**: Can deposit collateral
- **Borrower**: Can borrow FxUSD against collateral
- **Liquidator**: Can liquidate undercollateralized positions
- **Trader**: Can arbitrage between pools

### Admin Roles
- **DEFAULT_ADMIN_ROLE**: Full protocol control
- **ASSET_MANAGER_ROLE**: Manage asset allocations
- **HARVESTER_ROLE**: Collect protocol fees
- **EMERGENCY_ROLE**: Emergency operations

## State Variables

### Important State Variables

**FxUSD Contract**
- `totalSupply` - Total FxUSD in circulation
- `stableReserve` - Reserve of stable tokens
- `markets` - Supported collateral markets
- `pegKeeper` - Address of price stabilizer

**PoolManager Contract**
- `pools` - Registered pool contracts
- `expenseRatio` - Protocol fee ratio
- `harvesterRatio` - Harvester reward ratio
- `flashLoanFeeRatio` - Flash loan fee

**Pool Contracts**
- `totalRawCollaterals` - Total collateral in pool
- `totalRawDebts` - Total debt in pool
- `positions` - User positions (NFTs)
- `debtRatioRange` - Min/max debt ratio

## Interaction Patterns

### Pattern 1: Deposit and Borrow
```
1. Approve collateral token
2. Call Pool.deposit() with collateral
3. Receive pool shares
4. Call PoolManager.operate() to borrow FxUSD
5. Receive FxUSD tokens
```

### Pattern 2: Repay and Withdraw
```
1. Approve FxUSD token
2. Call PoolManager.operate() to repay debt
3. Call Pool.redeem() to withdraw collateral
4. Receive collateral tokens
```

### Pattern 3: Liquidation
```
1. Monitor positions for undercollateralization
2. Call PoolManager.liquidate() with position ID
3. Receive collateral + liquidation bonus
4. Position is closed
```

## Gas Optimization Considerations

1. **Batch Operations**: Combine multiple operations in single transaction
2. **Reuse Approvals**: Approve once, use multiple times
3. **Avoid Redundant Calls**: Cache contract state when possible
4. **Use View Functions**: For read-only operations
5. **Optimize Calldata**: Use efficient parameter encoding

## Security Considerations

1. **Reentrancy Protection**: All state-changing functions protected
2. **Access Control**: Role-based permission system
3. **Price Oracle Security**: Multiple price feeds for safety
4. **Liquidation Incentives**: Ensures protocol solvency
5. **Emergency Pause**: Can pause operations in emergencies

## Next Steps

- Review [API Reference](./API_REFERENCE.md) for detailed function documentation
- Check [Code Examples](./CODE_EXAMPLES.md) for integration patterns
- See [Workflows](./WORKFLOWS.md) for step-by-step operation guides
- Read [Best Practices](./BEST_PRACTICES.md) for optimization tips
