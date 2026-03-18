/**
 * Utility Functions for Fx Protocol Frontend Integration
 * 
 * This file contains helper functions for common operations like
 * decimal conversion, validation, and formatting.
 */

import { ethers } from 'ethers';
import { BigNumberish, ValidationError } from './TYPES';

// ============================================================================
// Decimal Conversion Utilities
// ============================================================================

/**
 * Convert a human-readable amount to contract units (with decimals)
 * 
 * @param amount - Human-readable amount (e.g., "1.5")
 * @param decimals - Token decimals (e.g., 18 for most tokens)
 * @returns Amount in contract units as bigint
 * 
 * @example
 * const amount = parseAmount("1.5", 18);
 * // Returns: 1500000000000000000n
 */
export function parseAmount(amount: string | number, decimals: number = 18): bigint {
  try {
    return ethers.parseUnits(amount.toString(), decimals);
  } catch (error) {
    throw new Error(`Failed to parse amount: ${amount} with decimals: ${decimals}`);
  }
}

/**
 * Convert contract units to human-readable amount
 * 
 * @param amount - Amount in contract units (bigint)
 * @param decimals - Token decimals
 * @returns Human-readable amount as string
 * 
 * @example
 * const readable = formatAmount(1500000000000000000n, 18);
 * // Returns: "1.5"
 */
export function formatAmount(amount: bigint, decimals: number = 18): string {
  try {
    return ethers.formatUnits(amount, decimals);
  } catch (error) {
    throw new Error(`Failed to format amount: ${amount} with decimals: ${decimals}`);
  }
}

/**
 * Convert contract units to human-readable amount with fixed decimal places
 * 
 * @param amount - Amount in contract units (bigint)
 * @param decimals - Token decimals
 * @param displayDecimals - Number of decimal places to display
 * @returns Formatted amount as string
 * 
 * @example
 * const formatted = formatAmountFixed(1500000000000000000n, 18, 2);
 * // Returns: "1.50"
 */
export function formatAmountFixed(
  amount: bigint,
  decimals: number = 18,
  displayDecimals: number = 2
): string {
  const formatted = formatAmount(amount, decimals);
  const [integer, decimal] = formatted.split('.');
  const paddedDecimal = (decimal || '').padEnd(displayDecimals, '0').slice(0, displayDecimals);
  return `${integer}.${paddedDecimal}`;
}

/**
 * Convert between different token decimals
 * 
 * @param amount - Amount in source token units
 * @param fromDecimals - Source token decimals
 * @param toDecimals - Target token decimals
 * @returns Amount in target token units
 * 
 * @example
 * const usdcAmount = convertDecimals(1000000000000000000n, 18, 6);
 * // Converts 1 token with 18 decimals to 6 decimals
 */
export function convertDecimals(
  amount: bigint,
  fromDecimals: number,
  toDecimals: number
): bigint {
  if (fromDecimals === toDecimals) return amount;
  if (fromDecimals > toDecimals) {
    return amount / BigInt(10 ** (fromDecimals - toDecimals));
  } else {
    return amount * BigInt(10 ** (toDecimals - fromDecimals));
  }
}

// ============================================================================
// Validation Utilities
// ============================================================================

/**
 * Validate if a string is a valid Ethereum address
 * 
 * @param address - Address to validate
 * @returns true if valid, false otherwise
 * 
 * @example
 * if (isValidAddress(userAddress)) {
 *   // Proceed with transaction
 * }
 */
export function isValidAddress(address: string): boolean {
  try {
    return ethers.isAddress(address);
  } catch {
    return false;
  }
}

/**
 * Validate if an amount is positive and non-zero
 * 
 * @param amount - Amount to validate
 * @returns true if valid, false otherwise
 */
export function isValidAmount(amount: bigint | number | string): boolean {
  try {
    const parsed = typeof amount === 'bigint' ? amount : BigInt(amount.toString());
    return parsed > 0n;
  } catch {
    return false;
  }
}

/**
 * Validate if a value is within a range
 * 
 * @param value - Value to validate
 * @param min - Minimum value (inclusive)
 * @param max - Maximum value (inclusive)
 * @returns true if within range, false otherwise
 */
export function isInRange(value: bigint, min: bigint, max: bigint): boolean {
  return value >= min && value <= max;
}

/**
 * Validate collateral ratio (collateral value / debt value)
 * 
 * @param collateralValue - Total collateral value
 * @param debtValue - Total debt value
 * @param minRatio - Minimum required ratio (e.g., 150 for 150%)
 * @returns true if ratio is sufficient, false otherwise
 * 
 * @example
 * const isSafe = isValidCollateralRatio(
 *   ethers.parseEther("150"),
 *   ethers.parseEther("100"),
 *   150n
 * );
 */
export function isValidCollateralRatio(
  collateralValue: bigint,
  debtValue: bigint,
  minRatio: bigint
): boolean {
  if (debtValue === 0n) return true;
  const ratio = (collateralValue * 100n) / debtValue;
  return ratio >= minRatio;
}

/**
 * Validate if an amount is sufficient for a transaction
 * 
 * @param balance - Current balance
 * @param required - Required amount
 * @param buffer - Optional buffer amount (for gas, etc.)
 * @returns true if sufficient, false otherwise
 */
export function hasSufficientBalance(
  balance: bigint,
  required: bigint,
  buffer: bigint = 0n
): boolean {
  return balance >= required + buffer;
}

// ============================================================================
// Validation Error Handling
// ============================================================================

/**
 * Validate transaction parameters and return errors
 * 
 * @param params - Parameters to validate
 * @returns Array of validation errors (empty if valid)
 */
export function validateTransactionParams(params: {
  from?: string;
  to?: string;
  amount?: bigint;
  minOut?: bigint;
  receiver?: string;
}): ValidationError[] {
  const errors: ValidationError[] = [];

  if (params.from && !isValidAddress(params.from)) {
    errors.push({
      field: 'from',
      message: 'Invalid sender address',
      value: params.from,
    });
  }

  if (params.to && !isValidAddress(params.to)) {
    errors.push({
      field: 'to',
      message: 'Invalid recipient address',
      value: params.to,
    });
  }

  if (params.amount && !isValidAmount(params.amount)) {
    errors.push({
      field: 'amount',
      message: 'Amount must be positive',
      value: params.amount,
    });
  }

  if (params.minOut && !isValidAmount(params.minOut)) {
    errors.push({
      field: 'minOut',
      message: 'Minimum output must be positive',
      value: params.minOut,
    });
  }

  if (params.receiver && !isValidAddress(params.receiver)) {
    errors.push({
      field: 'receiver',
      message: 'Invalid receiver address',
      value: params.receiver,
    });
  }

  return errors;
}

// ============================================================================
// Formatting Utilities
// ============================================================================

/**
 * Format an address to shortened format (0x1234...5678)
 * 
 * @param address - Address to format
 * @param chars - Number of characters to show on each side
 * @returns Shortened address
 * 
 * @example
 * const short = shortenAddress("0x1234567890123456789012345678901234567890");
 * // Returns: "0x1234...7890"
 */
export function shortenAddress(address: string, chars: number = 4): string {
  if (!isValidAddress(address)) return address;
  return `${address.slice(0, chars + 2)}...${address.slice(-chars)}`;
}

/**
 * Format a percentage value
 * 
 * @param value - Value as decimal (e.g., 0.15 for 15%)
 * @param decimals - Number of decimal places
 * @returns Formatted percentage string
 * 
 * @example
 * const percent = formatPercent(0.15, 2);
 * // Returns: "15.00%"
 */
export function formatPercent(value: number, decimals: number = 2): string {
  return `${(value * 100).toFixed(decimals)}%`;
}

/**
 * Format a large number with commas
 * 
 * @param value - Number to format
 * @returns Formatted number string
 * 
 * @example
 * const formatted = formatNumber(1000000);
 * // Returns: "1,000,000"
 */
export function formatNumber(value: number | bigint): string {
  return value.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

// ============================================================================
// Gas Estimation Utilities
// ============================================================================

/**
 * Calculate total transaction cost
 * 
 * @param gasLimit - Gas limit for transaction
 * @param gasPrice - Gas price in wei
 * @returns Total cost in wei
 * 
 * @example
 * const cost = calculateGasCost(
 *   ethers.parseUnits("100000", "wei"),
 *   ethers.parseUnits("20", "gwei")
 * );
 */
export function calculateGasCost(gasLimit: bigint, gasPrice: bigint): bigint {
  return gasLimit * gasPrice;
}

/**
 * Calculate transaction cost with buffer
 * 
 * @param gasLimit - Gas limit for transaction
 * @param gasPrice - Gas price in wei
 * @param bufferPercent - Buffer percentage (e.g., 20 for 20% buffer)
 * @returns Total cost with buffer in wei
 */
export function calculateGasCostWithBuffer(
  gasLimit: bigint,
  gasPrice: bigint,
  bufferPercent: number = 20
): bigint {
  const baseCost = calculateGasCost(gasLimit, gasPrice);
  const buffer = (baseCost * BigInt(bufferPercent)) / 100n;
  return baseCost + buffer;
}

// ============================================================================
// Slippage Utilities
// ============================================================================

/**
 * Calculate minimum output with slippage tolerance
 * 
 * @param expectedOutput - Expected output amount
 * @param slippagePercent - Slippage tolerance in percent (e.g., 0.5 for 0.5%)
 * @returns Minimum acceptable output
 * 
 * @example
 * const minOut = calculateMinOutput(
 *   ethers.parseEther("100"),
 *   0.5
 * );
 */
export function calculateMinOutput(expectedOutput: bigint, slippagePercent: number): bigint {
  const slippageBps = BigInt(Math.floor(slippagePercent * 100));
  const reduction = (expectedOutput * slippageBps) / 10000n;
  return expectedOutput - reduction;
}

/**
 * Calculate maximum input with slippage tolerance
 * 
 * @param expectedInput - Expected input amount
 * @param slippagePercent - Slippage tolerance in percent
 * @returns Maximum acceptable input
 */
export function calculateMaxInput(expectedInput: bigint, slippagePercent: number): bigint {
  const slippageBps = BigInt(Math.floor(slippagePercent * 100));
  const increase = (expectedInput * slippageBps) / 10000n;
  return expectedInput + increase;
}

// ============================================================================
// Time Utilities
// ============================================================================

/**
 * Get current timestamp
 * 
 * @returns Current Unix timestamp in seconds
 */
export function getCurrentTimestamp(): number {
  return Math.floor(Date.now() / 1000);
}

/**
 * Calculate deadline for transaction (current time + duration)
 * 
 * @param durationSeconds - Duration in seconds (default: 20 minutes)
 * @returns Deadline timestamp
 * 
 * @example
 * const deadline = getDeadline(1200); // 20 minutes
 */
export function getDeadline(durationSeconds: number = 1200): number {
  return getCurrentTimestamp() + durationSeconds;
}

// ============================================================================
// Error Message Utilities
// ============================================================================

/**
 * Parse contract error message
 * 
 * @param error - Error object from contract call
 * @returns Parsed error message
 */
export function parseContractError(error: any): string {
  if (error.reason) return error.reason;
  if (error.message) {
    // Extract error message from ethers error
    const match = error.message.match(/reason="([^"]+)"/);
    if (match) return match[1];
    return error.message;
  }
  return 'Unknown error occurred';
}

/**
 * Get user-friendly error message
 * 
 * @param error - Error object
 * @returns User-friendly error message
 */
export function getUserFriendlyError(error: any): string {
  const message = parseContractError(error);

  // Map common errors to user-friendly messages
  const errorMap: { [key: string]: string } = {
    'insufficient balance': 'You do not have enough balance for this transaction',
    'insufficient allowance': 'Please approve the token spending first',
    'execution reverted': 'Transaction failed. Please check your parameters',
    'invalid address': 'Invalid wallet address provided',
    'network error': 'Network connection error. Please try again',
  };

  for (const [key, value] of Object.entries(errorMap)) {
    if (message.toLowerCase().includes(key)) {
      return value;
    }
  }

  return message;
}

// ============================================================================
// Batch Operation Utilities
// ============================================================================

/**
 * Split large amount into smaller chunks for batch processing
 * 
 * @param totalAmount - Total amount to split
 * @param chunkSize - Size of each chunk
 * @returns Array of chunk amounts
 */
export function splitAmount(totalAmount: bigint, chunkSize: bigint): bigint[] {
  const chunks: bigint[] = [];
  let remaining = totalAmount;

  while (remaining > 0n) {
    const chunk = remaining > chunkSize ? chunkSize : remaining;
    chunks.push(chunk);
    remaining -= chunk;
  }

  return chunks;
}

/**
 * Estimate total gas for batch operations
 * 
 * @param gasPerOperation - Gas required per operation
 * @param operationCount - Number of operations
 * @param overheadGas - Fixed overhead gas (default: 21000)
 * @returns Total estimated gas
 */
export function estimateBatchGas(
  gasPerOperation: bigint,
  operationCount: number,
  overheadGas: bigint = 21000n
): bigint {
  return gasPerOperation * BigInt(operationCount) + overheadGas;
}
