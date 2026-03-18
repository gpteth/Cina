# Fx Protocol Integration Guide

This guide provides step-by-step instructions for integrating the Fx Protocol into your frontend application.

## Prerequisites

- Node.js 16+ and npm/yarn
- Basic understanding of Ethereum and smart contracts
- Familiarity with TypeScript/JavaScript
- A wallet with Sepolia testnet ETH

## Step 1: Install Dependencies

```bash
npm install ethers@6
# or
yarn add ethers@6
```

## Step 2: Copy Configuration Files

Copy the following files to your project:

```bash
# Copy contract configuration
cp frontend-config.json src/config/

# Copy type definitions
cp TYPES.ts src/types/

# Copy utility functions
cp UTILITIES.ts src/utils/
```

## Step 3: Set Up Environment Variables

Create a `.env` file in your project root:

```env
# Network Configuration
VITE_SEPOLIA_RPC_URL=https://sepolia.gateway.tenderly.co
VITE_SEPOLIA_CHAIN_ID=11155111

# Optional: For backend operations
PRIVATE_KEY=your_private_key_here
```

## Step 4: Create Contract Service

Create `src/services/contractService.ts`:

```typescript
import { ethers } from 'ethers';
import config from '../config/frontend-config.json';

export class ContractService {
  private provider: ethers.JsonRpcProvider;
  private signer?: ethers.Signer;

  constructor() {
    this.provider = new ethers.JsonRpcProvider(
      process.env.VITE_SEPOLIA_RPC_URL || 'https://sepolia.gateway.tenderly.co'
    );
  }

  // Initialize signer from browser wallet
  async initializeBrowserSigner() {
    if (!window.ethereum) {
      throw new Error('MetaMask not installed');
    }
    const browserProvider = new ethers.BrowserProvider(window.ethereum);
    this.signer = await browserProvider.getSigner();
  }

  // Get contract instance
  getContract(contractName: keyof typeof config.contracts) {
    const contractConfig = config.contracts[contractName];
    if (!contractConfig) {
      throw new Error(`Contract ${contractName} not found in config`);
    }

    const signerOrProvider = this.signer || this.provider;
    return new ethers.Contract(
      contractConfig.address,
      contractConfig.abi,
      signerOrProvider
    );
  }

  // Get FxUSD contract
  getFxUSDContract() {
    return this.getContract('FxUSD');
  }

  // Get PoolManager contract
  getPoolManagerContract() {
    return this.getContract('PoolManager');
  }

  // Get Pool contract
  getPoolContract(poolName: string) {
    return this.getContract(poolName as any);
  }

  // Get user address
  async getUserAddress(): Promise<string> {
    if (!this.signer) {
      throw new Error('Signer not initialized');
    }
    return await this.signer.getAddress();
  }

  // Get provider
  getProvider() {
    return this.provider;
  }

  // Get signer
  getSigner() {
    return this.signer;
  }
}

export const contractService = new ContractService();
```

## Step 5: Create React Hook (Optional)

If using React, create `src/hooks/useContract.ts`:

```typescript
import { useEffect, useState } from 'react';
import { ethers } from 'ethers';
import { contractService } from '../services/contractService';

export function useContract() {
  const [isConnected, setIsConnected] = useState(false);
  const [userAddress, setUserAddress] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const initializeWallet = async () => {
      try {
        await contractService.initializeBrowserSigner();
        const address = await contractService.getUserAddress();
        setUserAddress(address);
        setIsConnected(true);
      } catch (err) {
        setError(err instanceof Error ? err.message : 'Failed to connect');
        setIsConnected(false);
      }
    };

    initializeWallet();
  }, []);

  return {
    isConnected,
    userAddress,
    error,
    contractService,
  };
}
```

## Step 6: Implement Basic Operations

### Check FxUSD Balance

```typescript
import { contractService } from './services/contractService';
import { ethers } from 'ethers';

async function checkBalance(userAddress: string) {
  try {
    const fxUSD = contractService.getFxUSDContract();
    const balance = await fxUSD.balanceOf(userAddress);
    const formatted = ethers.formatUnits(balance, 18);
    console.log(`FxUSD Balance: ${formatted}`);
    return formatted;
  } catch (error) {
    console.error('Failed to check balance:', error);
    throw error;
  }
}
```

### Approve Token Spending

```typescript
async function approveToken(
  tokenAddress: string,
  spenderAddress: string,
  amount: string
) {
  try {
    const token = new ethers.Contract(
      tokenAddress,
      ['function approve(address spender, uint256 amount) returns (bool)'],
      contractService.getSigner()
    );

    const parsedAmount = ethers.parseUnits(amount, 18);
    const tx = await token.approve(spenderAddress, parsedAmount);
    const receipt = await tx.wait();
    
    console.log('Approval successful:', receipt?.hash);
    return receipt;
  } catch (error) {
    console.error('Approval failed:', error);
    throw error;
  }
}
```

### Mint FxUSD

```typescript
async function mintFxUSD(amount: string, receiver: string) {
  try {
    const fxUSD = contractService.getFxUSDContract();
    const parsedAmount = ethers.parseUnits(amount, 18);

    // Estimate gas
    const gasEstimate = await fxUSD.mint.estimateGas(receiver, parsedAmount);
    console.log('Estimated gas:', gasEstimate.toString());

    // Execute transaction
    const tx = await fxUSD.mint(receiver, parsedAmount);
    const receipt = await tx.wait();

    console.log('Mint successful:', receipt?.hash);
    return receipt;
  } catch (error) {
    console.error('Mint failed:', error);
    throw error;
  }
}
```

## Step 7: Add Error Handling

```typescript
import { getUserFriendlyError } from './utils/UTILITIES';

async function executeTransaction(
  operation: () => Promise<any>,
  operationName: string
) {
  try {
    console.log(`Executing ${operationName}...`);
    const result = await operation();
    console.log(`${operationName} successful:`, result);
    return result;
  } catch (error) {
    const friendlyError = getUserFriendlyError(error);
    console.error(`${operationName} failed:`, friendlyError);
    throw new Error(friendlyError);
  }
}

// Usage
try {
  await executeTransaction(
    () => mintFxUSD('100', userAddress),
    'Mint FxUSD'
  );
} catch (error) {
  // Handle error in UI
  showErrorMessage(error.message);
}
```

## Step 8: Implement State Management

### Using React Context

```typescript
import React, { createContext, useContext, useState } from 'react';
import { contractService } from '../services/contractService';

interface ContractContextType {
  isConnected: boolean;
  userAddress: string | null;
  fxUSDBalance: string | null;
  connect: () => Promise<void>;
  disconnect: () => void;
  refreshBalance: () => Promise<void>;
}

const ContractContext = createContext<ContractContextType | undefined>(undefined);

export function ContractProvider({ children }: { children: React.ReactNode }) {
  const [isConnected, setIsConnected] = useState(false);
  const [userAddress, setUserAddress] = useState<string | null>(null);
  const [fxUSDBalance, setFxUSDBalance] = useState<string | null>(null);

  const connect = async () => {
    try {
      await contractService.initializeBrowserSigner();
      const address = await contractService.getUserAddress();
      setUserAddress(address);
      setIsConnected(true);
      await refreshBalance();
    } catch (error) {
      console.error('Connection failed:', error);
      setIsConnected(false);
    }
  };

  const disconnect = () => {
    setIsConnected(false);
    setUserAddress(null);
    setFxUSDBalance(null);
  };

  const refreshBalance = async () => {
    if (!userAddress) return;
    try {
      const fxUSD = contractService.getFxUSDContract();
      const balance = await fxUSD.balanceOf(userAddress);
      setFxUSDBalance(ethers.formatUnits(balance, 18));
    } catch (error) {
      console.error('Failed to refresh balance:', error);
    }
  };

  return (
    <ContractContext.Provider
      value={{
        isConnected,
        userAddress,
        fxUSDBalance,
        connect,
        disconnect,
        refreshBalance,
      }}
    >
      {children}
    </ContractContext.Provider>
  );
}

export function useContractContext() {
  const context = useContext(ContractContext);
  if (!context) {
    throw new Error('useContractContext must be used within ContractProvider');
  }
  return context;
}
```

## Step 9: Create UI Components

### Connect Wallet Button

```typescript
import { useContractContext } from '../context/ContractContext';

export function ConnectWalletButton() {
  const { isConnected, userAddress, connect, disconnect } = useContractContext();

  if (isConnected && userAddress) {
    return (
      <div>
        <span>Connected: {userAddress.slice(0, 6)}...{userAddress.slice(-4)}</span>
        <button onClick={disconnect}>Disconnect</button>
      </div>
    );
  }

  return <button onClick={connect}>Connect Wallet</button>;
}
```

### Balance Display

```typescript
import { useContractContext } from '../context/ContractContext';

export function BalanceDisplay() {
  const { fxUSDBalance, refreshBalance } = useContractContext();

  return (
    <div>
      <p>FxUSD Balance: {fxUSDBalance || 'Loading...'}</p>
      <button onClick={refreshBalance}>Refresh</button>
    </div>
  );
}
```

## Step 10: Testing

### Test Connection

```typescript
async function testConnection() {
  try {
    await contractService.initializeBrowserSigner();
    const address = await contractService.getUserAddress();
    console.log('Connected to:', address);
    return true;
  } catch (error) {
    console.error('Connection test failed:', error);
    return false;
  }
}
```

### Test Contract Call

```typescript
async function testContractCall() {
  try {
    const fxUSD = contractService.getFxUSDContract();
    const totalSupply = await fxUSD.totalSupply();
    console.log('Total FxUSD Supply:', ethers.formatUnits(totalSupply, 18));
    return true;
  } catch (error) {
    console.error('Contract call test failed:', error);
    return false;
  }
}
```

## Troubleshooting

### MetaMask Not Detected
```typescript
if (!window.ethereum) {
  console.error('MetaMask not installed');
  // Show user message to install MetaMask
}
```

### Wrong Network
```typescript
const chainId = await contractService.getProvider().getNetwork();
if (chainId.chainId !== 11155111) {
  console.error('Please switch to Sepolia testnet');
  // Prompt user to switch network
}
```

### Insufficient Balance
```typescript
const balance = await contractService.getProvider().getBalance(userAddress);
if (balance < ethers.parseEther('0.01')) {
  console.error('Insufficient ETH for gas');
  // Show user message to get more ETH
}
```

## Next Steps

1. Review [Code Examples](./CODE_EXAMPLES.md) for more patterns
2. Check [Workflows](./WORKFLOWS.md) for operation guides
3. See [Best Practices](./BEST_PRACTICES.md) for optimization
4. Read [Error Handling](./ERROR_HANDLING.md) for error management

## Resources

- [Ethers.js Documentation](https://docs.ethers.org/v6/)
- [React Documentation](https://react.dev/)
- [TypeScript Documentation](https://www.typescriptlang.org/)
- [Ethereum Development](https://ethereum.org/en/developers/)
