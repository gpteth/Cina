/**
 * Fx Protocol TypeScript SDK
 * 用于前端对接开仓/平仓接口
 */

import { ethers } from 'ethers';
import {
  ContractAddresses,
  ConvertInParams,
  ConvertOutParams,
  WRMBOpenPositionParams,
  WRMBClosePositionParams,
  PositionInfo,
  PoolInfo,
  OpenPositionEstimate,
  ClosePositionEstimate,
  SwapEstimate,
  OpenPositionEvent,
  ClosePositionEvent,
  TransactionResult,
  FxProtocolErrorCode,
  MAX_UINT256,
  UNISWAP_FEE_MEDIUM,
} from './types';

// ABI 片段
const ERC20_ABI = [
  'function approve(address spender, uint256 amount) returns (bool)',
  'function allowance(address owner, address spender) view returns (uint256)',
  'function balanceOf(address account) view returns (uint256)',
  'function decimals() view returns (uint8)',
];

const ERC721_ABI = [
  'function approve(address to, uint256 tokenId)',
  'function balanceOf(address owner) view returns (uint256)',
  'function tokenOfOwnerByIndex(address owner, uint256 index) view returns (uint256)',
  'function ownerOf(uint256 tokenId) view returns (address)',
];

const POOL_ABI = [
  'function collateralToken() view returns (address)',
  'function priceOracle() view returns (address)',
  'function getPosition(uint256 tokenId) view returns (uint256 rawColls, uint256 rawDebts)',
  'function getPositionDebtRatio(uint256 tokenId) view returns (uint256)',
  'function getDebtRatioRange() view returns (uint256 minDebtRatio, uint256 maxDebtRatio)',
  'function getLiquidateRatios() view returns (uint256 debtRatio, uint256 bonusRatio)',
  'function getTotalRawCollaterals() view returns (uint256)',
  'function getTotalRawDebts() view returns (uint256)',
];

const PRICE_ORACLE_ABI = [
  'function getPrice() view returns (uint256 anchorPrice, uint256 minPrice, uint256 maxPrice)',
];

const ROUTER_ABI = [
  'function openOrAddPositionFlashLoanV2(tuple(address tokenIn, uint256 amount, address target, bytes data, uint256 minOut, bytes signature) params, address pool, uint256 positionId, uint256 borrowAmount, bytes data) payable',
  'function closeOrRemovePositionFlashLoanV2(tuple(address tokenOut, address converter, uint256 encodings, uint256[] routes, uint256 minOut, bytes signature) params, address pool, uint256 positionId, uint256 amountOut, uint256 borrowAmount, bytes data)',
  'event OpenOrAdd(address indexed pool, uint256 indexed position, address indexed recipient, uint256 colls, uint256 debts, uint256 borrows)',
  'event CloseOrRemove(address indexed pool, uint256 indexed position, address indexed recipient, uint256 colls, uint256 debts, uint256 borrows)',
];

const UNISWAP_ROUTER_ABI = [
  'function exactInput(tuple(bytes path, address recipient, uint256 deadline, uint256 amountIn, uint256 amountOutMinimum) params) payable returns (uint256 amountOut)',
];

const UNISWAP_QUOTER_ABI = [
  'function quoteExactInput(bytes path, uint256 amountIn) returns (uint256 amountOut)',
];

export class FxProtocolSDK {
  private provider: ethers.Provider;
  private signer?: ethers.Signer;
  private addresses: ContractAddresses;

  constructor(
    provider: ethers.Provider,
    addresses: ContractAddresses,
    signer?: ethers.Signer
  ) {
    this.provider = provider;
    this.addresses = addresses;
    this.signer = signer;
  }

  /**
   * 设置签名者
   */
  setSigner(signer: ethers.Signer): void {
    this.signer = signer;
  }

  // ============ 开仓接口 ============

  /**
   * 使用 WRMB 通过 Uniswap 开仓
   */
  async openPositionWithWRMB(
    params: WRMBOpenPositionParams
  ): Promise<TransactionResult<{ positionId: bigint }>> {
    if (!this.signer) {
      return { success: false, error: { code: FxProtocolErrorCode.UNKNOWN_ERROR, message: '未设置签名者' } };
    }

    try {
      const router = new ethers.Contract(this.addresses.wrmbRouter, ROUTER_ABI, this.signer);
      const wrmb = new ethers.Contract(this.addresses.wrmb, ERC20_ABI, this.signer);

      // 1. 预估兑换输出
      const swapEstimate = await this.estimateWRMBToCollateral(params.wrmbAmount, params.pool);
      const minCollateralOut = swapEstimate.expectedOutput * BigInt(Math.floor((1 - params.slippageTolerance) * 10000)) / 10000n;

      // 2. 计算闪电贷数量
      const flashLoanAmount = swapEstimate.expectedOutput * BigInt(params.leverage - 1);

      // 3. 准备 Uniswap 交换数据
      const collateralToken = await this.getCollateralToken(params.pool);
      const swapPath = this.encodeUniswapPath(
        this.addresses.wrmb,
        UNISWAP_FEE_MEDIUM,
        collateralToken
      );

      const uniswapData = new ethers.Interface(UNISWAP_ROUTER_ABI).encodeFunctionData('exactInput', [{
        path: swapPath,
        recipient: this.addresses.wrmbRouter,
        deadline: Math.floor(Date.now() / 1000) + 3600,
        amountIn: params.wrmbAmount,
        amountOutMinimum: minCollateralOut,
      }]);

      // 4. 准备 ConvertInParams
      const convertInParams: ConvertInParams = {
        tokenIn: this.addresses.wrmb,
        amount: params.wrmbAmount,
        target: this.addresses.uniswapV3SwapRouter,
        data: uniswapData,
        minOut: minCollateralOut,
        signature: '0x',
      };

      // 5. 准备回调数据
      const targetDebtRatioBigInt = BigInt(Math.floor(params.targetDebtRatio * 1e18));
      const maxDebtRatio = targetDebtRatioBigInt * 105n / 100n;
      const miscData = this.encodeMiscData(0n, maxDebtRatio);

      // 计算预期债务
      const collateralPrice = await this.getCollateralPrice(params.pool);
      const totalCollateral = swapEstimate.expectedOutput + flashLoanAmount;
      const fxUSDAmount = (totalCollateral * collateralPrice * targetDebtRatioBigInt) / (10n ** 36n);

      const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(
        ['bytes32', 'uint256', 'address', 'bytes'],
        [miscData, fxUSDAmount, this.addresses.uniswapV3SwapRouter, '0x']
      );

      // 6. 授权 WRMB
      const allowance = await wrmb.allowance(await this.signer.getAddress(), this.addresses.wrmbRouter);
      if (allowance < params.wrmbAmount) {
        const approveTx = await wrmb.approve(this.addresses.wrmbRouter, params.wrmbAmount);
        await approveTx.wait();
      }

      // 7. 执行开仓
      const tx = await router.openOrAddPositionFlashLoanV2(
        convertInParams,
        params.pool,
        params.positionId || 0n,
        flashLoanAmount,
        callbackData
      );

      const receipt = await tx.wait();

      // 8. 解析事件获取仓位 ID
      const openEvent = receipt.logs.find((log: any) => {
        try {
          const parsed = router.interface.parseLog(log);
          return parsed?.name === 'OpenOrAdd';
        } catch {
          return false;
        }
      });

      let positionId = params.positionId || 0n;
      if (openEvent) {
        const parsed = router.interface.parseLog(openEvent);
        positionId = parsed?.args[1] || 0n;
      }

      return {
        success: true,
        data: { positionId },
        transactionHash: receipt.hash,
        blockNumber: receipt.blockNumber,
      };
    } catch (error: any) {
      return {
        success: false,
        error: this.parseError(error),
      };
    }
  }

  /**
   * 平仓并转换为 WRMB
   */
  async closePositionToWRMB(
    params: WRMBClosePositionParams
  ): Promise<TransactionResult<{ wrmbReceived: bigint }>> {
    if (!this.signer) {
      return { success: false, error: { code: FxProtocolErrorCode.UNKNOWN_ERROR, message: '未设置签名者' } };
    }

    try {
      const router = new ethers.Contract(this.addresses.wrmbRouter, ROUTER_ABI, this.signer);
      const pool = new ethers.Contract(params.pool, [...POOL_ABI, ...ERC721_ABI], this.signer);

      // 1. 获取仓位信息
      const [collateral, debt] = await pool.getPosition(params.positionId);
      const collateralToWithdraw = params.collateralToWithdraw === MAX_UINT256 ? collateral : params.collateralToWithdraw;
      const debtToRepay = params.debtToRepay === MAX_UINT256 ? debt : params.debtToRepay;

      // 2. 计算闪电贷数量
      const flashLoanAmount = await this.calculateFlashLoanForClose(debtToRepay, params.pool);

      // 3. 预估 WRMB 输出
      const remainingCollateral = collateralToWithdraw > flashLoanAmount ? collateralToWithdraw - flashLoanAmount : 0n;
      const swapEstimate = await this.estimateCollateralToWRMB(remainingCollateral, params.pool);
      const minWRMBOut = swapEstimate.expectedOutput * BigInt(Math.floor((1 - params.slippageTolerance) * 10000)) / 10000n;

      // 4. 准备 ConvertOutParams
      const convertOutParams: ConvertOutParams = {
        tokenOut: this.addresses.wrmb,
        converter: this.addresses.uniswapV3SwapRouter,
        encodings: 0n,
        routes: [],
        minOut: minWRMBOut,
        signature: '0x',
      };

      // 5. 准备回调数据
      const miscData = this.encodeMiscData(0n, MAX_UINT256);
      const callbackData = ethers.AbiCoder.defaultAbiCoder().encode(
        ['bytes32', 'uint256', 'address', 'bytes'],
        [miscData, debtToRepay, this.addresses.uniswapV3SwapRouter, '0x']
      );

      // 6. 授权仓位 NFT
      await pool.approve(this.addresses.wrmbRouter, params.positionId);

      // 7. 执行平仓
      const tx = await router.closeOrRemovePositionFlashLoanV2(
        convertOutParams,
        params.pool,
        params.positionId,
        collateralToWithdraw,
        flashLoanAmount,
        callbackData
      );

      const receipt = await tx.wait();

      return {
        success: true,
        data: { wrmbReceived: minWRMBOut }, // 实际数量需要从事件中获取
        transactionHash: receipt.hash,
        blockNumber: receipt.blockNumber,
      };
    } catch (error: any) {
      return {
        success: false,
        error: this.parseError(error),
      };
    }
  }

  // ============ 查询接口 ============

  /**
   * 获取仓位信息
   */
  async getPositionInfo(pool: string, positionId: bigint): Promise<PositionInfo> {
    const poolContract = new ethers.Contract(pool, POOL_ABI, this.provider);

    const [collateral, debt] = await poolContract.getPosition(positionId);
    const debtRatio = await poolContract.getPositionDebtRatio(positionId);
    const collateralPrice = await this.getCollateralPrice(pool);
    const [, liquidationRatio] = await poolContract.getLiquidateRatios();

    // 计算清算价格
    const liquidationPrice = debt > 0n
      ? (debt * 10n ** 18n) / (collateral * liquidationRatio / 10n ** 18n)
      : 0n;

    // 计算健康因子
    const healthFactor = debt > 0n
      ? (collateral * collateralPrice * liquidationRatio) / (debt * 10n ** 36n)
      : MAX_UINT256;

    return {
      positionId,
      collateral,
      debt,
      debtRatio,
      liquidationPrice,
      healthFactor,
    };
  }

  /**
   * 获取池子信息
   */
  async getPoolInfo(pool: string): Promise<PoolInfo> {
    const poolContract = new ethers.Contract(pool, POOL_ABI, this.provider);

    const collateralToken = await poolContract.collateralToken();
    const collateralPrice = await this.getCollateralPrice(pool);
    const totalCollateral = await poolContract.getTotalRawCollaterals();
    const totalDebt = await poolContract.getTotalRawDebts();

    // 简化：使用固定容量
    const collateralCapacity = 1000n * 10n ** 18n;
    const debtCapacity = 500000n * 10n ** 18n;

    const utilizationRate = debtCapacity > 0n ? (totalDebt * 10n ** 18n) / debtCapacity : 0n;

    return {
      collateralToken,
      collateralPrice,
      totalCollateral,
      totalDebt,
      utilizationRate,
      borrowRate: 0n, // 需要从利率模型获取
      collateralCapacity,
      debtCapacity,
    };
  }

  /**
   * 获取用户仓位列表
   */
  async getUserPositions(pool: string, user: string): Promise<bigint[]> {
    const poolContract = new ethers.Contract(pool, ERC721_ABI, this.provider);

    const balance = await poolContract.balanceOf(user);
    const positions: bigint[] = [];

    for (let i = 0n; i < balance; i++) {
      const tokenId = await poolContract.tokenOfOwnerByIndex(user, i);
      positions.push(tokenId);
    }

    return positions;
  }

  // ============ 预估接口 ============

  /**
   * 预估 WRMB 到抵押品的兑换
   */
  async estimateWRMBToCollateral(wrmbAmount: bigint, pool: string): Promise<SwapEstimate> {
    const collateralToken = await this.getCollateralToken(pool);

    // 简化预估：使用固定汇率
    // 实际应该调用 Uniswap Quoter
    const expectedOutput = wrmbAmount / 1000n; // 假设 1000 WRMB = 1 wstETH

    return {
      expectedOutput,
      priceImpact: 50n, // 0.5%
      route: [this.addresses.wrmb, collateralToken],
    };
  }

  /**
   * 预估抵押品到 WRMB 的兑换
   */
  async estimateCollateralToWRMB(collateralAmount: bigint, pool: string): Promise<SwapEstimate> {
    const collateralToken = await this.getCollateralToken(pool);

    // 简化预估
    const expectedOutput = collateralAmount * 1000n;

    return {
      expectedOutput,
      priceImpact: 50n,
      route: [collateralToken, this.addresses.wrmb],
    };
  }

  /**
   * 预估开仓
   */
  async estimateOpenPosition(params: WRMBOpenPositionParams): Promise<OpenPositionEstimate> {
    const swapEstimate = await this.estimateWRMBToCollateral(params.wrmbAmount, params.pool);
    const flashLoanAmount = swapEstimate.expectedOutput * BigInt(params.leverage - 1);
    const totalCollateral = swapEstimate.expectedOutput + flashLoanAmount;

    const collateralPrice = await this.getCollateralPrice(params.pool);
    const targetDebtRatioBigInt = BigInt(Math.floor(params.targetDebtRatio * 1e18));
    const expectedDebt = (totalCollateral * collateralPrice * targetDebtRatioBigInt) / (10n ** 36n);

    return {
      totalCollateral,
      expectedDebt,
      expectedDebtRatio: targetDebtRatioBigInt,
      flashLoanAmount,
      flashLoanFee: 0n, // Morpho 免费
      estimatedGas: 500000n,
      priceImpact: swapEstimate.priceImpact,
    };
  }

  // ============ 事件监听 ============

  /**
   * 监听开仓事件
   */
  onOpenPosition(callback: (event: OpenPositionEvent) => void): void {
    const router = new ethers.Contract(this.addresses.wrmbRouter, ROUTER_ABI, this.provider);

    router.on('OpenOrAdd', (pool, position, recipient, colls, debts, borrows, event) => {
      callback({
        pool,
        positionId: position,
        recipient,
        collateral: colls,
        debt: debts,
        flashLoanAmount: borrows,
        transactionHash: event.log.transactionHash,
        blockNumber: event.log.blockNumber,
      });
    });
  }

  /**
   * 监听平仓事件
   */
  onClosePosition(callback: (event: ClosePositionEvent) => void): void {
    const router = new ethers.Contract(this.addresses.wrmbRouter, ROUTER_ABI, this.provider);

    router.on('CloseOrRemove', (pool, position, recipient, colls, debts, borrows, event) => {
      callback({
        pool,
        positionId: position,
        recipient,
        collateralWithdrawn: colls,
        debtRepaid: debts,
        flashLoanAmount: borrows,
        transactionHash: event.log.transactionHash,
        blockNumber: event.log.blockNumber,
      });
    });
  }

  // ============ 辅助方法 ============

  private async getCollateralToken(pool: string): Promise<string> {
    const poolContract = new ethers.Contract(pool, POOL_ABI, this.provider);
    return poolContract.collateralToken();
  }

  private async getCollateralPrice(pool: string): Promise<bigint> {
    const poolContract = new ethers.Contract(pool, POOL_ABI, this.provider);
    const priceOracleAddress = await poolContract.priceOracle();
    const priceOracle = new ethers.Contract(priceOracleAddress, PRICE_ORACLE_ABI, this.provider);
    const [anchorPrice] = await priceOracle.getPrice();
    return anchorPrice;
  }

  private async calculateFlashLoanForClose(debtToRepay: bigint, pool: string): Promise<bigint> {
    const collateralPrice = await this.getCollateralPrice(pool);
    // 需要足够的抵押品来兑换 fxUSD 还债
    // 假设 1:1 兑换，加上 5% 缓冲
    return (debtToRepay * 105n) / (collateralPrice * 100n / 10n ** 18n);
  }

  private encodeMiscData(minDebtRatio: bigint, maxDebtRatio: bigint): string {
    const encoded = (maxDebtRatio << 60n) | minDebtRatio;
    return ethers.zeroPadValue(ethers.toBeHex(encoded), 32);
  }

  private encodeUniswapPath(tokenIn: string, fee: number, tokenOut: string): string {
    return ethers.solidityPacked(
      ['address', 'uint24', 'address'],
      [tokenIn, fee, tokenOut]
    );
  }

  private parseError(error: any): { code: FxProtocolErrorCode; message: string; originalError: Error } {
    const reason = error.reason || error.message || '';

    if (reason.includes('ErrorInsufficientAmountSwapped')) {
      return {
        code: FxProtocolErrorCode.INSUFFICIENT_SWAP_OUTPUT,
        message: '兑换输出不足，请增加滑点容忍度',
        originalError: error,
      };
    }
    if (reason.includes('ErrorDebtRatioOutOfRange')) {
      return {
        code: FxProtocolErrorCode.DEBT_RATIO_OUT_OF_RANGE,
        message: '债务比率超出允许范围',
        originalError: error,
      };
    }
    if (reason.includes('ErrorTargetNotApproved')) {
      return {
        code: FxProtocolErrorCode.TARGET_NOT_APPROVED,
        message: '交换目标未被批准',
        originalError: error,
      };
    }

    return {
      code: FxProtocolErrorCode.UNKNOWN_ERROR,
      message: reason || '未知错误',
      originalError: error,
    };
  }
}

export default FxProtocolSDK;
