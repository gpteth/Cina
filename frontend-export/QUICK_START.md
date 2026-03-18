# Quick Start Guide - Fx Protocol Frontend Integration

## Overview

This guide will help you set up your development environment and make your first interaction with the Fx Protocol smart contracts on Sepolia testnet.

## Prerequisites

- Node.js 16+ and npm/yarn
- Basic understanding of Ethereum and smart contracts
- A wallet with Sepolia testnet ETH (for gas fees)

## Step 1: Install Dependencies

```bash
npm install ethers@6
# or
yarn add ethers@6
```

## Step 2: Set Up Your Environment

Create a `.env` file in your project root:

```env
SEPOLIA_RPC_URL=https://sepolia.gateway.tenderly.co
SEPOLIA_CHAIN_ID=11155111
PRIVATE_KEY=your_private_key_here
```

## Step 3: Import Contract Configuration

```typescript
import config from './frontend-config.json';
import { ethers } from 'ethers';

// Network configuration
const SEPOLIA_RPC_URL = process.env.SEPOLIA_RPC_URL || 'https://sepolia.gateway.tenderly.co';
const SEPOLIA_CHAIN_ID = 11155111;

// Contract addresses from config
const FX_USD_ADDRESS = config.contracts.FxUSD.address;
const POOL_MANAGER_ADDRESS = config.contracts.PoolManager.address;
const WSTETH_POOL_ADDRESS = config.contracts.WstETHPool.address;
```

## Step 4: Initialize Provider and Signer

### For Reading Data (Provider)

```typescript
const provider = new ethers.JsonRpcProvider(SEPOLIA_RPC_URL, SEPOLIA_CHAIN_ID);

// Check balance
const balance = await provider.getBalance('0x...');
console.log('Balance:', ethers.formatEther(balance), 'ETH');
```

### For Writing Transactions (Signer)

```typescript
// Using private key (for development only)
const privateKey = process.env.PRIVATE_KEY!;
const wallet = new ethers.Wallet(privateKey, provider);

// Or using browser wallet (MetaMask)
const browserProvider = new ethers.BrowserProvider(window.ethereum);
const signer = await browserProvider.getSigner();
```

## Step 5: Initialize Contract Instances

```typescript
import { ethers } from 'ethers';
import config from './frontend-config.json';

const provider = new ethers.JsonRpcProvider(SEPOLIA_RPC_URL);
const signer = new ethers.Wallet(process.env.PRIVATE_KEY!, provider);

// Initialize FxUSD contract
const fxUSD = new ethers.Contract(
  config.contracts.FxUSD.address,
  config.contracts.FxUSD.abi,
  signer
);

// Initialize PoolManager contract
const poolManager = new ethers.Contract(
  config.contracts.PoolManager.address,
  config.contracts.PoolManager.abi,
  signer
);

// Initialize WstETH Pool contract
const wstETHPool = new ethers.Contract(
  config.contracts.WstETHPool.address,
  config.contracts.WstETHPool.abi,
  signer
);

console.log('Contracts initialized successfully!');
```

## Step 6: Make Your First Call

### Read FxUSD Balance

```typescript
const userAddress = await signer.getAddress();
const balance = await fxUSD.balanceOf(userAddress);
console.log('FxUSD Balance:', ethers.formatUnits(balance, 18), 'FxUSD');
```

### Check Total Supply

```typescript
const totalSupply = await fxUSD.totalSupply();
console.log('Total FxUSD Supply:', ethers.formatUnits(totalSupply, 18));
```

## Step 7: Get Test Tokens

To interact with the protocol, you'll need test tokens on Sepolia:

### Get Sepolia ETH
1. Visit [Sepolia Faucet](https://www.sepoliafaucet.com/)
2. Enter your wallet address
3. Claim test ETH

### Get Test USDC and wstETH
The protocol provides mock tokens for testing:

```typescript
const mockUSDC = new ethers.Contract(
  config.contracts.MockUSDC.address,
  config.contracts.MockUSDC.abi,
  signer
);

// Mint test USDC (1000 USDC)
const tx = await mockUSDC.mint(userAddress, ethers.parseUnits('1000', 6));
await tx.wait();
console.log('Minted 1000 test USDC');
```

## Step 8: Approve Token Spending

Before interacting with the protocol, approve token spending:

```typescript
// Approve FxUSD to spend USDC
const approveTx = await mockUSDC.approve(
  config.contracts.FxUSD.address,
  ethers.parseUnits('1000', 6)
);
await approveTx.wait();
console.log('Approved FxUSD to spend USDC');
```

## Common Issues and Solutions

### Issue: "Invalid RPC URL"
**Solution**: Verify your `SEPOLIA_RPC_URL` is correct and the endpoint is accessible.

### Issue: "Insufficient funds for gas"
**Solution**: Get more Sepolia ETH from the faucet.

### Issue: "Contract call reverted"
**Solution**: Check that you've approved token spending and have sufficient balance.

## Next Steps

- Read the [Architecture Guide](./ARCHITECTURE.md) to understand contract relationships
- Check the [API Reference](./API_REFERENCE.md) for detailed function documentation
- Review [Code Examples](./CODE_EXAMPLES.md) for common operations
- See [Workflows](./WORKFLOWS.md) for step-by-step operation guides

## Resources

- [Ethers.js Documentation](https://docs.ethers.org/v6/)
- [Sepolia Testnet Info](https://www.sepoliaethernet.org/)
- [Fx Protocol Contracts](./CONTRACTS.md)
- [Error Handling Guide](./ERROR_HANDLING.md)
