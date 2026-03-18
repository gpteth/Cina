/**
 * Fx Protocol TypeScript SDK 类型定义
 * 用于前端对接开仓/平仓接口
 */

// ============ 基础类型 ============

export interface ContractAddresses {
  poolManager: string;
  fxUSD: string;
  wstETHPool: string;
  mockWstETH: string;
  wrmb: string;
  wrmbRouter: string;
  uniswapV3SwapRouter: string;
  sepoliaFlashLoanProvider: string;
  revenuePool: string;
}

// ============ 开仓相关类型 ============

/**
 * 输入代币转换参数
 */
export interface ConvertInParams {
  /** 输入代币地址（如 WRMB） */
  tokenIn: string;
  /** 输入数量（wei） */
  amount: bigint;
  /** 交换目标合约地址（如 Uniswap Router） */
  target: string;
  /** 交换调用数据 */
  data: string;
  /** 最小输出数量（wei） */
  minOut: bigint;
  /** 可选签名数据 */
  signature: string;
}

/**
 * 输出代币转换参数
 */
export interface ConvertOutParams {
  /** 输出代币地址（如 WRMB） */
  tokenOut: string;
  /** 转换器合约地址 */
  converter: string;
  /** MultiPathConverter 编码 */
  encodings: bigint;
  /** 转换路由数组 */
  routes: bigint[];
  /** 最小输出数量（wei） */
  minOut: bigint;
  /** 可选签名数据 */
  signature: string;
}

/**
 * WRMB 开仓参数
 */
export interface WRMBOpenPositionParams {
  /** WRMB 输入数量（wei） */
  wrmbAmount: bigint;
  /** 杠杆倍数 (1-10) */
  leverage: number;
  /** 目标债务比率 (0.5 = 50%) */
  targetDebtRatio: number;
  /** 滑点容忍度 (0.005 = 0.5%) */
  slippageTolerance: number;
  /** 资金池地址 */
  pool: string;
  /** 仓位 ID（0 表示新开仓） */
  positionId?: bigint;
}

/**
 * WRMB 平仓参数
 */
export interface WRMBClosePositionParams {
  /** 仓位 ID */
  positionId: bigint;
  /** 要提取的抵押品数量（wei），MAX_UINT256 表示全部 */
  collateralToWithdraw: bigint;
  /** 要偿还的债务数量（wei），MAX_UINT256 表示全部 */
  debtToRepay: bigint;
  /** 滑点容忍度 (0.005 = 0.5%) */
  slippageTolerance: number;
  /** 资金池地址 */
  pool: string;
}

// ============ 仓位相关类型 ============

/**
 * 仓位信息
 */
export interface PositionInfo {
  /** 仓位 ID */
  positionId: bigint;
  /** 抵押品数量（wei） */
  collateral: bigint;
  /** 债务数量（wei） */
  debt: bigint;
  /** 当前债务比率 (1e18 = 100%) */
  debtRatio: bigint;
  /** 清算价格（wei） */
  liquidationPrice: bigint;
  /** 健康因子 (1e18 = 1.0) */
  healthFactor: bigint;
}

/**
 * 池子信息
 */
export interface PoolInfo {
  /** 抵押品代币地址 */
  collateralToken: string;
  /** 抵押品价格（wei） */
  collateralPrice: bigint;
  /** 总抵押品数量（wei） */
  totalCollateral: bigint;
  /** 总债务数量（wei） */
  totalDebt: bigint;
  /** 利用率 (1e18 = 100%) */
  utilizationRate: bigint;
  /** 借款利率 (1e18 = 100%) */
  borrowRate: bigint;
  /** 抵押品容量（wei） */
  collateralCapacity: bigint;
  /** 债务容量（wei） */
  debtCapacity: bigint;
}

// ============ 预估相关类型 ============

/**
 * 开仓预估结果
 */
export interface OpenPositionEstimate {
  /** 总抵押品数量（wei） */
  totalCollateral: bigint;
  /** 预期债务数量（wei） */
  expectedDebt: bigint;
  /** 预期债务比率 (1e18 = 100%) */
  expectedDebtRatio: bigint;
  /** 闪电贷数量（wei） */
  flashLoanAmount: bigint;
  /** 闪电贷费用（wei） */
  flashLoanFee: bigint;
  /** 预估 Gas */
  estimatedGas: bigint;
  /** 价格影响 (10000 = 100%) */
  priceImpact: bigint;
}

/**
 * 平仓预估结果
 */
export interface ClosePositionEstimate {
  /** 预期 WRMB 输出（wei） */
  expectedWRMBOut: bigint;
  /** 闪电贷数量（wei） */
  flashLoanAmount: bigint;
  /** 闪电贷费用（wei） */
  flashLoanFee: bigint;
  /** 预估 Gas */
  estimatedGas: bigint;
  /** 价格影响 (10000 = 100%) */
  priceImpact: bigint;
}

/**
 * 兑换预估结果
 */
export interface SwapEstimate {
  /** 预期输出数量（wei） */
  expectedOutput: bigint;
  /** 价格影响 (10000 = 100%) */
  priceImpact: bigint;
  /** 兑换路径 */
  route: string[];
}

// ============ 事件类型 ============

/**
 * 开仓事件
 */
export interface OpenPositionEvent {
  /** 池子地址 */
  pool: string;
  /** 仓位 ID */
  positionId: bigint;
  /** 接收者地址 */
  recipient: string;
  /** 抵押品数量（wei） */
  collateral: bigint;
  /** 债务数量（wei） */
  debt: bigint;
  /** 闪电贷数量（wei） */
  flashLoanAmount: bigint;
  /** 交易哈希 */
  transactionHash: string;
  /** 区块号 */
  blockNumber: number;
}

/**
 * 平仓事件
 */
export interface ClosePositionEvent {
  /** 池子地址 */
  pool: string;
  /** 仓位 ID */
  positionId: bigint;
  /** 接收者地址 */
  recipient: string;
  /** 提取的抵押品数量（wei） */
  collateralWithdrawn: bigint;
  /** 偿还的债务数量（wei） */
  debtRepaid: bigint;
  /** 闪电贷数量（wei） */
  flashLoanAmount: bigint;
  /** 交易哈希 */
  transactionHash: string;
  /** 区块号 */
  blockNumber: number;
}

// ============ 错误类型 ============

export enum FxProtocolErrorCode {
  INSUFFICIENT_SWAP_OUTPUT = 'INSUFFICIENT_SWAP_OUTPUT',
  DEBT_RATIO_OUT_OF_RANGE = 'DEBT_RATIO_OUT_OF_RANGE',
  TARGET_NOT_APPROVED = 'TARGET_NOT_APPROVED',
  INSUFFICIENT_OUTPUT = 'INSUFFICIENT_OUTPUT',
  NOT_FROM_SELF = 'NOT_FROM_SELF',
  REENTRANCY = 'REENTRANCY',
  UNKNOWN_ERROR = 'UNKNOWN_ERROR',
}

export interface FxProtocolError {
  code: FxProtocolErrorCode;
  message: string;
  originalError?: Error;
}

// ============ 交易结果类型 ============

export interface TransactionResult<T = void> {
  success: boolean;
  data?: T;
  error?: FxProtocolError;
  transactionHash?: string;
  blockNumber?: number;
}

// ============ 常量 ============

export const MAX_UINT256 = BigInt('0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff');

export const SEPOLIA_ADDRESSES: Partial<ContractAddresses> = {
  poolManager: '0x751e5ba2FB508bba6c6D509fd93d610b92729F97',
  fxUSD: '0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17',
  wstETHPool: '0x5b15D8873a1D528B922D84Fde64941131eC54A10',
  mockWstETH: '0x4709649873e9EE62B3330cFb35F35c1EB5051B08',
  wrmb: '0xf073A475a9BAB7e82b4B45587703D03b7EF82984',
  revenuePool: '0x51f5Ef43B13e1c61c78Ee5D785C1749083B8916c',
};

export const UNISWAP_V3_ROUTER_SEPOLIA = '0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E';
export const WETH_SEPOLIA = '0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14';
export const MORPHO_BLUE = '0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb';

// Uniswap V3 费率
export const UNISWAP_FEE_LOW = 500;      // 0.05%
export const UNISWAP_FEE_MEDIUM = 3000;  // 0.3%
export const UNISWAP_FEE_HIGH = 10000;   // 1%
