# Fx Protocol Frontend Developer Guide

Welcome to the comprehensive frontend developer guide for the Fx Protocol! This guide provides everything you need to integrate the Fx Protocol smart contracts into your frontend application.

## 📚 Documentation Overview

### Getting Started
- **[Quick Start](./QUICK_START.md)** - Set up your environment and make your first contract call
- **[Architecture Guide](./ARCHITECTURE.md)** - Understand the contract relationships and system design

### Integration & Reference
- **[API Reference](./API_REFERENCE.md)** - Complete documentation of all contract functions and events
- **[Integration Guide](./INTEGRATION_GUIDE.md)** - Step-by-step integration instructions
- **[Type Definitions](./TYPES.ts)** - TypeScript interfaces for all contract types

### Workflows & Examples
- **[Workflows](./WORKFLOWS.md)** - Step-by-step guides for common operations (Mint, Redeem, Deposit, Borrow)
- **[Code Examples](./CODE_EXAMPLES.md)** - Production-ready TypeScript/JavaScript examples
- **[Utilities](./UTILITIES.ts)** - Helper functions for validation, conversion, and formatting

### Support & Best Practices
- **[Error Handling](./ERROR_HANDLING.md)** - Common errors and troubleshooting guide
- **[Best Practices](./BEST_PRACTICES.md)** - Gas optimization and security guidelines
- **[Contract Reference](./CONTRACTS.md)** - Raw contract documentation

## 🚀 Quick Navigation

### I want to...

**Get started quickly**
→ Start with [Quick Start](./QUICK_START.md)

**Understand the system**
→ Read [Architecture Guide](./ARCHITECTURE.md)

**Integrate into my app**
→ Follow [Integration Guide](./INTEGRATION_GUIDE.md)

**Mint FxUSD**
→ See [Mint Workflow](./WORKFLOWS.md#mint-workflow)

**Redeem FxUSD**
→ See [Redeem Workflow](./WORKFLOWS.md#redeem-workflow)

**Deposit collateral**
→ See [Deposit Workflow](./WORKFLOWS.md#deposit-workflow)

**Borrow FxUSD**
→ See [Borrow Workflow](./WORKFLOWS.md#borrow-workflow)

**Look up a function**
→ Check [API Reference](./API_REFERENCE.md)

**See code examples**
→ Browse [Code Examples](./CODE_EXAMPLES.md)

**Handle errors**
→ Read [Error Handling](./ERROR_HANDLING.md)

**Optimize gas**
→ Review [Best Practices](./BEST_PRACTICES.md)

## 📋 Key Concepts

### FxUSD
The Fx Protocol's stablecoin token. Users mint FxUSD by depositing collateral and can redeem it to withdraw collateral.

### Pools
Collateral-specific contracts (e.g., WstETHPool, USDCPool) that manage lending and borrowing for each collateral type.

### Positions
User borrowing positions tracked as NFTs. Each position contains collateral amount, debt amount, and collateral type.

### Collateral Ratio
The ratio of collateral value to debt value. Must stay above minimum to avoid liquidation.

### Liquidation
Forced closure of undercollateralized positions. Liquidators receive collateral plus a bonus.

## 🔧 Technology Stack

- **Blockchain**: Ethereum (Sepolia Testnet)
- **Language**: TypeScript/JavaScript
- **Library**: ethers.js v6
- **Contract Language**: Solidity 0.8.26

## 📦 Files Included

```
frontend-export/
├── README.md                    # This file
├── QUICK_START.md              # Getting started guide
├── ARCHITECTURE.md             # System architecture
├── INTEGRATION_GUIDE.md        # Integration instructions
├── WORKFLOWS.md                # Operation workflows
├── API_REFERENCE.md            # Function reference
├── CODE_EXAMPLES.md            # Code examples
├── ERROR_HANDLING.md           # Error guide
├── BEST_PRACTICES.md           # Best practices
├── CONTRACTS.md                # Contract reference
├── TYPES.ts                    # TypeScript types
├── UTILITIES.ts                # Helper functions
└── frontend-config.json        # Contract addresses & ABIs
```

## 🌐 Network Information

**Network**: Sepolia Testnet
**Chain ID**: 11155111
**RPC URL**: https://sepolia.gateway.tenderly.co

### Contract Addresses

| Contract | Address |
|----------|---------|
| FxUSD | `0x5BbCD7179c35a3c32e106D40f6626BAC1aBDFf1A` |
| PoolManager | `0xC2349e20Ed3b49BBd7157a8DB4Ab52f1E5E6F7D7` |
| WstETHPool | `0xc49052e171011dA5e76Fa6A0F67F1aD2586E96Ae` |
| MockUSDC | `0x5c41C1ecFF1886aae39B02a7002BD944EA4BfC70` |
| MockWstETH | `0x583e7ceCE9cD65c3d99E1689Fb9Ab1A26d7E0f68` |

See [CONTRACTS.md](./CONTRACTS.md) for complete contract list.

## 💡 Common Tasks

### Initialize Contracts

```typescript
import config from './frontend-config.json';
import { ethers } from 'ethers';

const provider = new ethers.JsonRpcProvider('https://sepolia.gateway.tenderly.co');
const signer = new ethers.Wallet(process.env.PRIVATE_KEY!, provider);

const fxUSD = new ethers.Contract(
  config.contracts.FxUSD.address,
  config.contracts.FxUSD.abi,
  signer
);
```

### Check Balance

```typescript
const balance = await fxUSD.balanceOf(userAddress);
console.log('Balance:', ethers.formatUnits(balance, 18), 'FxUSD');
```

### Approve Token Spending

```typescript
const approveTx = await mockUSDC.approve(
  config.contracts.FxUSD.address,
  ethers.parseUnits('1000', 6)
);
await approveTx.wait();
```

### Mint FxUSD

```typescript
const mintTx = await fxUSD.mint(
  userAddress,
  ethers.parseUnits('100', 18)
);
await mintTx.wait();
```

## 🔗 External Resources

- [Ethers.js Documentation](https://docs.ethers.org/v6/)
- [Sepolia Testnet Faucet](https://www.sepoliafaucet.com/)
- [Sepolia Block Explorer](https://sepolia.etherscan.io/)
- [Ethereum Documentation](https://ethereum.org/en/developers/)

## ❓ FAQ

**Q: How do I get test tokens?**
A: See [Quick Start - Get Test Tokens](./QUICK_START.md#step-7-get-test-tokens)

**Q: What's the minimum collateral ratio?**
A: See [Architecture Guide - Collateral Ratio](./ARCHITECTURE.md#key-concepts)

**Q: How do I handle transaction failures?**
A: See [Error Handling Guide](./ERROR_HANDLING.md)

**Q: How can I optimize gas costs?**
A: See [Best Practices Guide](./BEST_PRACTICES.md)

**Q: What are the contract addresses?**
A: See [CONTRACTS.md](./CONTRACTS.md) or [Network Information](#-network-information) above

## 🐛 Troubleshooting

### "Invalid RPC URL"
Check that your RPC endpoint is correct and accessible.

### "Insufficient funds for gas"
Get more Sepolia ETH from the [faucet](https://www.sepoliafaucet.com/).

### "Contract call reverted"
Check that you've approved token spending and have sufficient balance.

### "Transaction pending"
Wait for the transaction to be mined. Check status on [Sepolia Explorer](https://sepolia.etherscan.io/).

For more troubleshooting, see [Error Handling Guide](./ERROR_HANDLING.md).

## 📞 Support

- **Documentation**: Check the relevant guide above
- **Examples**: See [Code Examples](./CODE_EXAMPLES.md)
- **Errors**: See [Error Handling](./ERROR_HANDLING.md)
- **Best Practices**: See [Best Practices](./BEST_PRACTICES.md)

## 📝 Version Information

- **Guide Version**: 1.0.0
- **Network**: Sepolia Testnet
- **Last Updated**: December 2024
- **Ethers.js Version**: v6

## 📄 License

This documentation is provided as-is for integration with the Fx Protocol.

---

**Ready to get started?** → [Quick Start Guide](./QUICK_START.md)

**Want to understand the system?** → [Architecture Guide](./ARCHITECTURE.md)

**Need integration help?** → [Integration Guide](./INTEGRATION_GUIDE.md)
