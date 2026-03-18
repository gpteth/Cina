/**
 * TypeScript Type Definitions for Fx Protocol
 * 
 * This file contains all TypeScript interfaces and types needed for
 * interacting with the Fx Protocol smart contracts.
 */

import { ethers } from 'ethers';

// ============================================================================
// FxUSD Contract Types
// ============================================================================

export interface FxUSDMarket {
  fToken: string;
  treasury: string;
  market: string;
  mintCap: bigint;
  managed: bigint;
}

export interface StableReserve {
  owned: bigint;
  managed: bigint;
  decimals: number;
}

export interface FxUSDMintParams {
  pool: string;
  amount: bigint;
  receiver: string;
  minOut: bigint;
}

export interface FxUSDRedeemParams {
  baseToken: string;
  amountIn: bigint;
  receiver: string;
  minOut: bigint;
}

export interface FxUSDAutoRedeemParams {
  amountIn: bigint;
  receiver: string;
  minOuts: bigint[];
}

export interface FxUSDBuybackParams {
  amountIn: bigint;
  receiver: string;
  data: string;
}

export interface FxUSDWrapParams {
  baseToken: string;
  amount: bigint;
  receiver: string;
}

export interface FxUSDUnwrapParams {
  baseToken: string;
  amount: bigint;
  receiver: string;
}

// ============================================================================
// Pool Contract Types
// ============================================================================

export interface PoolDepositParams {
  receiver: string;
  tokenIn: string;
  amountTokenToDeposit: bigint;
  minSharesOut: bigint;
}

export interface PoolRedeemParams {
  receiver: string;
  amountSharesToRedeem: bigint;
}

export interface PoolInstantRedeemParams {
  receiver: string;
  amountSharesToRedeem: bigint;
}

export interface PoolRequestRedeemParams {
  shares: bigint;
}

export interface PoolRedeemRequest {
  amount: bigint;
  unlockAt: bigint;
}

export interface PoolPreviewDepositResult {
  amountSharesOut: bigint;
}

export interface PoolPreviewRedeemResult {
  amountYieldOut: bigint;
  amountStableOut: bigint;
}

export interface PoolAllocation {
  strategy: string;
  capacity: bigint;
}

// ============================================================================
// PoolManager Contract Types
// ============================================================================

export interface PoolManagerOperateParams {
  pool: string;
  positionId: bigint;
  newColl: bigint;
  newDebt: bigint;
  useStable?: boolean;
}

export interface PoolManagerBorrowParams {
  longPool: string;
  shortPool: string;
  amount: bigint;
}

export interface PoolManagerRepayParams {
  longPool: string;
  shortPool: string;
  amount: bigint;
}

export interface PoolManagerLiquidateParams {
  pool: string;
  receiver: string;
  maxFxUSD: bigint;
  maxStable: bigint;
}

export interface PoolManagerRebalanceParams {
  pool: string;
  receiver: string;
  maxFxUSD: bigint;
  maxStable: bigint;
  tick?: number;
}

export interface PoolManagerRedeemParams {
  pool: string;
  debts: bigint;
  minColls: bigint;
}

export interface PoolInfo {
  collateralCapacity: bigint;
  collateralBalance: bigint;
  rawCollateral: bigint;
  debtCapacity: bigint;
  debtBalance: bigint;
}

export interface TokenRate {
  scalar: bigint;
  rateProvider: string;
}

// ============================================================================
// Position Types
// ============================================================================

export interface Position {
  rawColls: bigint;
  rawDebts: bigint;
}

export interface PositionData {
  tick: number;
  nodeId: bigint;
  colls: bigint;
  debts: bigint;
}

export interface PositionMetadata {
  metadata: string;
}

// ============================================================================
// Event Types
// ============================================================================

export interface DepositEvent {
  caller: string;
  receiver: string;
  tokenIn: string;
  amountDeposited: bigint;
  amountSharesOut: bigint;
}

export interface RedeemEvent {
  caller: string;
  receiver: string;
  amountSharesToRedeem: bigint;
  amountYieldTokenOut: bigint;
  amountStableTokenOut: bigint;
}

export interface OperateEvent {
  pool: string;
  position: bigint;
  deltaColls: bigint;
  deltaDebts: bigint;
  protocolFees: bigint;
}

export interface LiquidateEvent {
  pool: string;
  colls: bigint;
  fxUSDDebts: bigint;
  stableDebts: bigint;
}

export interface HarvestEvent {
  caller: string;
  pool: string;
  amountRewards: bigint;
  amountFunding: bigint;
  performanceFee: bigint;
  harvestBounty: bigint;
}

export interface TransferEvent {
  from: string;
  to: string;
  value: bigint;
}

export interface ApprovalEvent {
  owner: string;
  spender: string;
  value: bigint;
}

// ============================================================================
// Transaction Result Types
// ============================================================================

export interface TransactionResult {
  hash: string;
  from: string;
  to: string;
  data: string;
  value: bigint;
  gasLimit: bigint;
  gasPrice: bigint;
  nonce: number;
  chainId: number;
}

export interface TransactionReceipt {
  transactionHash: string;
  blockNumber: number;
  blockHash: string;
  from: string;
  to: string;
  gasUsed: bigint;
  cumulativeGasUsed: bigint;
  contractAddress: string | null;
  status: number | null;
  logs: ethers.Log[];
}

// ============================================================================
// Error Types
// ============================================================================

export interface ContractError {
  code: string;
  message: string;
  reason?: string;
  transaction?: TransactionResult;
}

export interface ValidationError {
  field: string;
  message: string;
  value: any;
}

// ============================================================================
// Configuration Types
// ============================================================================

export interface NetworkConfig {
  chainId: number;
  network: string;
  rpcUrl: string;
  contracts: {
    [key: string]: {
      address: string;
      abi: any[];
    };
  };
}

export interface ContractConfig {
  address: string;
  abi: any[];
}

// ============================================================================
// Utility Types
// ============================================================================

export interface TokenAmount {
  token: string;
  amount: bigint;
  decimals: number;
}

export interface TokenBalance {
  token: string;
  balance: bigint;
  decimals: number;
  formatted: string;
}

export interface GasEstimate {
  gasLimit: bigint;
  gasPrice: bigint;
  maxFeePerGas?: bigint;
  maxPriorityFeePerGas?: bigint;
  estimatedCost: bigint;
}

export interface TransactionOptions {
  gasLimit?: bigint;
  gasPrice?: bigint;
  maxFeePerGas?: bigint;
  maxPriorityFeePerGas?: bigint;
  nonce?: number;
  value?: bigint;
}

// ============================================================================
// Workflow Types
// ============================================================================

export interface MintWorkflowParams {
  collateralToken: string;
  collateralAmount: bigint;
  minFxUSDOut: bigint;
  receiver: string;
}

export interface RedeemWorkflowParams {
  fxUSDAmount: bigint;
  baseToken: string;
  minCollateralOut: bigint;
  receiver: string;
}

export interface DepositWorkflowParams {
  pool: string;
  collateralToken: string;
  collateralAmount: bigint;
  minSharesOut: bigint;
  receiver: string;
}

export interface BorrowWorkflowParams {
  pool: string;
  collateralToken: string;
  collateralAmount: bigint;
  borrowAmount: bigint;
  receiver: string;
}

export interface LiquidateWorkflowParams {
  pool: string;
  positionId: bigint;
  maxFxUSD: bigint;
  maxStable: bigint;
  receiver: string;
}

// ============================================================================
// State Query Types
// ============================================================================

export interface UserState {
  fxUSDBalance: bigint;
  collateralBalance: bigint;
  positions: Position[];
  allowances: {
    [token: string]: bigint;
  };
}

export interface PoolState {
  totalCollateral: bigint;
  totalDebt: bigint;
  collateralPrice: bigint;
  debtRatio: bigint;
  isHealthy: boolean;
}

export interface ProtocolState {
  totalFxUSDSupply: bigint;
  totalCollateralValue: bigint;
  totalDebtValue: bigint;
  collateralizationRatio: bigint;
  isPaused: boolean;
}

// ============================================================================
// Helper Type Utilities
// ============================================================================

export type Address = string;
export type Bytes = string;
export type BigNumberish = bigint | number | string;

export interface ContractFunction {
  name: string;
  type: 'read' | 'write';
  inputs: Array<{
    name: string;
    type: string;
    internalType: string;
  }>;
  outputs: Array<{
    name: string;
    type: string;
    internalType: string;
  }>;
  stateMutability: 'pure' | 'view' | 'nonpayable' | 'payable';
}

export interface ContractEvent {
  name: string;
  inputs: Array<{
    name: string;
    type: string;
    indexed: boolean;
  }>;
}
