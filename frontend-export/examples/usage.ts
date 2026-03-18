/**
 * Fx Protocol SDK 使用示例
 */

import { ethers } from 'ethers';
import { FxProtocolSDK, SEPOLIA_ADDRESSES, ContractAddresses, MAX_UINT256 } from '../sdk';

// ============ 初始化 ============

async function initializeSDK() {
  // 连接到 Sepolia 测试网
  const provider = new ethers.JsonRpcProvider('https://sepolia.infura.io/v3/YOUR_API_KEY');
  
  // 从钱包获取签名者（例如 MetaMask）
  // const browserProvider = new ethers.BrowserProvider(window.ethereum);
  // const signer = await browserProvider.getSigner();
  
  // 或使用私钥（仅用于测试）
  const privateKey = process.env.PRIVATE_KEY!;
  const signer = new ethers.Wallet(privateKey, provider);

  // 加载合约地址
  const addresses: ContractAddresses = {
    ...SEPOLIA_ADDRESSES,
    wrmbRouter: '0x...', // 从部署文件加载
    uniswapV3SwapRouter: '0x...',
    sepoliaFlashLoanProvider: '0x...',
  } as ContractAddresses;

  // 创建 SDK 实例
  const sdk = new FxProtocolSDK(provider, addresses, signer);

  return sdk;
}

// ============ 开仓示例 ============

async function openPositionExample() {
  const sdk = await initializeSDK();

  console.log('=== 开仓示例 ===');

  // 1. 预估开仓
  const estimate = await sdk.estimateOpenPosition({
    wrmbAmount: ethers.parseEther('1000'), // 1000 WRMB
    leverage: 2,
    targetDebtRatio: 0.5, // 50%
    slippageTolerance: 0.005, // 0.5%
    pool: SEPOLIA_ADDRESSES.wstETHPool!,
  });

  console.log('预估结果:');
  console.log('- 总抵押品:', ethers.formatEther(estimate.totalCollateral), 'wstETH');
  console.log('- 预期债务:', ethers.formatEther(estimate.expectedDebt), 'fxUSD');
  console.log('- 闪电贷数量:', ethers.formatEther(estimate.flashLoanAmount), 'wstETH');
  console.log('- 价格影响:', Number(estimate.priceImpact) / 100, '%');

  // 2. 执行开仓
  const result = await sdk.openPositionWithWRMB({
    wrmbAmount: ethers.parseEther('1000'),
    leverage: 2,
    targetDebtRatio: 0.5,
    slippageTolerance: 0.005,
    pool: SEPOLIA_ADDRESSES.wstETHPool!,
  });

  if (result.success) {
    console.log('开仓成功!');
    console.log('- 仓位 ID:', result.data?.positionId.toString());
    console.log('- 交易哈希:', result.transactionHash);
  } else {
    console.error('开仓失败:', result.error?.message);
  }
}

// ============ 平仓示例 ============

async function closePositionExample() {
  const sdk = await initializeSDK();

  console.log('=== 平仓示例 ===');

  const positionId = 1n; // 要平仓的仓位 ID

  // 1. 获取仓位信息
  const positionInfo = await sdk.getPositionInfo(
    SEPOLIA_ADDRESSES.wstETHPool!,
    positionId
  );

  console.log('仓位信息:');
  console.log('- 抵押品:', ethers.formatEther(positionInfo.collateral), 'wstETH');
  console.log('- 债务:', ethers.formatEther(positionInfo.debt), 'fxUSD');
  console.log('- 债务比率:', Number(positionInfo.debtRatio) / 1e16, '%');
  console.log('- 健康因子:', Number(positionInfo.healthFactor) / 1e18);

  // 2. 执行全部平仓
  const result = await sdk.closePositionToWRMB({
    positionId,
    collateralToWithdraw: MAX_UINT256, // 全部提取
    debtToRepay: MAX_UINT256, // 全部偿还
    slippageTolerance: 0.005,
    pool: SEPOLIA_ADDRESSES.wstETHPool!,
  });

  if (result.success) {
    console.log('平仓成功!');
    console.log('- 收到 WRMB:', ethers.formatEther(result.data?.wrmbReceived || 0n));
    console.log('- 交易哈希:', result.transactionHash);
  } else {
    console.error('平仓失败:', result.error?.message);
  }
}

// ============ 查询示例 ============

async function queryExample() {
  const sdk = await initializeSDK();

  console.log('=== 查询示例 ===');

  // 1. 获取池子信息
  const poolInfo = await sdk.getPoolInfo(SEPOLIA_ADDRESSES.wstETHPool!);

  console.log('池子信息:');
  console.log('- 抵押品代币:', poolInfo.collateralToken);
  console.log('- 抵押品价格:', ethers.formatEther(poolInfo.collateralPrice), 'USD');
  console.log('- 总抵押品:', ethers.formatEther(poolInfo.totalCollateral), 'wstETH');
  console.log('- 总债务:', ethers.formatEther(poolInfo.totalDebt), 'fxUSD');
  console.log('- 利用率:', Number(poolInfo.utilizationRate) / 1e16, '%');

  // 2. 获取用户仓位列表
  const userAddress = '0x...'; // 用户地址
  const positions = await sdk.getUserPositions(SEPOLIA_ADDRESSES.wstETHPool!, userAddress);

  console.log('用户仓位:', positions.map(p => p.toString()));

  // 3. 获取每个仓位的详细信息
  for (const positionId of positions) {
    const info = await sdk.getPositionInfo(SEPOLIA_ADDRESSES.wstETHPool!, positionId);
    console.log(`仓位 ${positionId}:`);
    console.log('  - 抵押品:', ethers.formatEther(info.collateral), 'wstETH');
    console.log('  - 债务:', ethers.formatEther(info.debt), 'fxUSD');
    console.log('  - 健康因子:', Number(info.healthFactor) / 1e18);
  }
}

// ============ 事件监听示例 ============

async function eventListenerExample() {
  const sdk = await initializeSDK();

  console.log('=== 事件监听示例 ===');

  // 监听开仓事件
  sdk.onOpenPosition((event) => {
    console.log('检测到开仓事件:');
    console.log('- 池子:', event.pool);
    console.log('- 仓位 ID:', event.positionId.toString());
    console.log('- 用户:', event.recipient);
    console.log('- 抵押品:', ethers.formatEther(event.collateral), 'wstETH');
    console.log('- 债务:', ethers.formatEther(event.debt), 'fxUSD');
    console.log('- 交易哈希:', event.transactionHash);
  });

  // 监听平仓事件
  sdk.onClosePosition((event) => {
    console.log('检测到平仓事件:');
    console.log('- 池子:', event.pool);
    console.log('- 仓位 ID:', event.positionId.toString());
    console.log('- 用户:', event.recipient);
    console.log('- 提取抵押品:', ethers.formatEther(event.collateralWithdrawn), 'wstETH');
    console.log('- 偿还债务:', ethers.formatEther(event.debtRepaid), 'fxUSD');
    console.log('- 交易哈希:', event.transactionHash);
  });

  console.log('正在监听事件...');
}

// ============ 运行示例 ============

async function main() {
  try {
    // await openPositionExample();
    // await closePositionExample();
    // await queryExample();
    // await eventListenerExample();
    
    console.log('示例代码已准备就绪，取消注释相应函数以运行');
  } catch (error) {
    console.error('错误:', error);
  }
}

main();
