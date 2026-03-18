// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title WBTCFlashRouter
 * @notice WBTC 闪电开仓专用路由器
 * @dev 继承闪贷开仓功能和 Morpho 闪贷回调功能
 */
contract WBTCFlashRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
    using EnumerableSet for EnumerableSet.AddressSet;

    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD
    )
        PositionOperateFlashLoanFacetV2(_morpho, _poolManager, _whitelist, _fxUSD)
        MorphoFlashLoanCallbackFacet(_morpho)
    {}

    receive() external payable {}

    function approveTarget(address target, address spender) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.approvedTargets.add(target);
        $.spenders[target] = spender;
    }
}

/**
 * @title MockWBTCSwapTarget
 * @notice 模拟 fxUSD -> WBTC 交换目标
 * @dev 用于测试环境，接收 fxUSD 并返回 WBTC
 */
contract MockWBTCSwapTarget {
    address public fxUSD;
    address public wbtc;
    
    // 可配置的输出参数
    address public tokenOut;
    uint256 public amountOut;
    
    constructor(address _fxUSD, address _wbtc) {
        fxUSD = _fxUSD;
        wbtc = _wbtc;
        tokenOut = _wbtc;
    }
    
    receive() external payable {}
    
    /// @notice 设置输出代币和数量
    function setTokenOut(address _tokenOut, uint256 _amountOut) external {
        tokenOut = _tokenOut;
        amountOut = _amountOut;
    }

    /// @notice 回退函数，处理交换逻辑
    fallback() external payable {
        // 从调用数据解码返回数量，如果有的话
        uint256 returnAmount;
        if (msg.data.length >= 32) {
            returnAmount = abi.decode(msg.data, (uint256));
        } else {
            returnAmount = amountOut;
        }
        
        // 将 WBTC 转给调用者
        if (returnAmount > 0) {
            IERC20(tokenOut).transfer(msg.sender, returnAmount);
        }
    }
}

/**
 * @title FlashOpenWBTC
 * @notice WBTC 闪电开仓测试脚本
 * @dev 使用 Foundry 实现 WBTC 闪电贷杠杆开仓
 * 
 * 流程：
 * 1. 加载已部署的 WBTC 池和相关合约
 * 2. 设置测试环境（铸造代币、授权）
 * 3. 执行闪电开仓
 * 4. 验证仓位状态
 * 
 * 使用方法：
 * forge script script/FlashOpenWBTC.s.sol:FlashOpenWBTC --rpc-url sepolia --broadcast
 */
contract FlashOpenWBTC is Script {
    // WBTC 代币地址（8 位小数）
    address public constant WBTC_ADDRESS = 0x69986580089DCae38F0Dcf004d0ddc7803E7b614;
    
    // 从部署文件加载的地址
    address public poolManager;
    address public fxUSD;
    address public wbtcPool;
    address public wbtcRouter;
    address public wbtcMorpho;
    address public wbtcSwapTarget;
    address public deployer;
    
    // WBTC 精度常量
    uint256 constant WBTC_DECIMALS = 8;
    uint256 constant WBTC_UNIT = 10 ** WBTC_DECIMALS; // 1 WBTC = 1e8 satoshi
    
    function run() external {
        // 加载部署地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wbtcPool = vm.parseJsonAddress(json, ".WBTCPool");
        wbtcRouter = vm.parseJsonAddress(json, ".WBTCRouter");
        wbtcMorpho = vm.parseJsonAddress(json, ".WBTCMorpho");
        wbtcSwapTarget = vm.parseJsonAddress(json, ".WBTCSwapTarget");
        
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n========================================");
        console.log("    WBTC Flash Open Position Test");
        console.log("========================================");
        console.log("User:", deployer);
        console.log("WBTC Pool:", wbtcPool);
        console.log("WBTC Router:", wbtcRouter);
        console.log("WBTC Morpho:", wbtcMorpho);
        console.log("WBTC SwapTarget:", wbtcSwapTarget);
        
        vm.startBroadcast(deployerPrivateKey);
        
        executeFlashOpenWBTC();
        
        vm.stopBroadcast();
    }
    
    /**
     * @notice 执行 WBTC 闪电开仓
     * @dev 完整流程：
     *      1. 检查用户 WBTC 余额
     *      2. 授权 Router 使用 WBTC
     *      3. 配置 SwapTarget 输出参数
     *      4. 构建交易参数
     *      5. 执行闪电开仓
     *      6. 验证仓位
     */
    function executeFlashOpenWBTC() internal {
        MockERC20 wbtc = MockERC20(WBTC_ADDRESS);
        
        // Step 1: 检查并准备 WBTC 余额
        uint256 userBalance = wbtc.balanceOf(deployer);
        console.log("\n--- Step 1: Check WBTC Balance ---");
        console.log("User WBTC Balance:", userBalance, "satoshi");
        console.log("User WBTC Balance:", userBalance / WBTC_UNIT, "WBTC");
        
        // 如果余额不足，铸造一些 WBTC
        uint256 requiredBalance = 1 * WBTC_UNIT; // 1 WBTC
        if (userBalance < requiredBalance) {
            console.log("Minting WBTC for testing...");
            wbtc.mint(deployer, 10 * WBTC_UNIT); // 铸造 10 WBTC
            userBalance = wbtc.balanceOf(deployer);
            console.log("New WBTC Balance:", userBalance / WBTC_UNIT, "WBTC");
        }
        
        // Step 2: 授权 Router 使用 WBTC
        console.log("\n--- Step 2: Approve Router ---");
        wbtc.approve(wbtcRouter, type(uint256).max);
        console.log("WBTC approved for Router");
        
        // Step 3: 检查 SwapTarget 和 Morpho 余额
        console.log("\n--- Step 3: Check SwapTarget and Morpho Balance ---");
        uint256 borrowAmount = 5 * WBTC_UNIT / 10; // 0.5 WBTC
        console.log("Borrow amount:", borrowAmount, "satoshi");
        
        // 确保 SwapTarget 有足够的 WBTC
        uint256 swapTargetBalance = wbtc.balanceOf(wbtcSwapTarget);
        console.log("SwapTarget WBTC balance:", swapTargetBalance, "satoshi");
        if (swapTargetBalance < borrowAmount * 2) {
            wbtc.mint(wbtcSwapTarget, 100 * WBTC_UNIT);
            console.log("Minted 100 WBTC to SwapTarget");
        }
        
        // 确保 Morpho 有足够的 WBTC 用于闪电贷
        uint256 morphoBalance = wbtc.balanceOf(wbtcMorpho);
        console.log("Morpho WBTC balance:", morphoBalance, "satoshi");
        if (morphoBalance < borrowAmount * 2) {
            wbtc.mint(wbtcMorpho, 100 * WBTC_UNIT);
            console.log("Minted 100 WBTC to Morpho");
        }
        
        // Step 4: 构建交易参数
        console.log("\n--- Step 4: Build Transaction Parameters ---");
        
        // 用户提供的初始抵押品
        uint256 initialCollateral = 5 * WBTC_UNIT / 10; // 0.5 WBTC
        
        // ConvertInParams: WBTC 作为输入代币（非零地址）
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: WBTC_ADDRESS,      // WBTC 地址（非零地址，因为是 ERC20）
            amount: initialCollateral,   // 用户提供的 WBTC 数量
            target: wbtcSwapTarget,      // 转换目标（这里不需要转换，直接使用）
            data: "",                    // 无转换数据
            minOut: 0,                   // 最小输出
            signature: ""                // 无签名
        });
        
        // 计算要铸造的 fxUSD 数量
        // 假设 BTC 价格 $100,000
        // 总抵押品 = 0.5 + 0.5 = 1 WBTC = $100,000
        // 目标债务比率 70%，铸造 $70,000 fxUSD
        uint256 fxUSDToMint = 70000 ether; // 70,000 fxUSD (18 decimals)
        
        // 交换数据：包含需要返回的 WBTC 数量
        bytes memory swapData = abi.encode(borrowAmount);
        
        // miscData: minDebtRatio (60 bits) | maxDebtRatio (60 bits)
        // 设置宽松的债务比率范围：0% - 100%
        uint256 maxRatio = 1e18; // 100%
        bytes32 miscData = bytes32(maxRatio << 60);
        
        // 构建回调数据
        bytes memory hookData = abi.encode(
            miscData,
            fxUSDToMint,
            wbtcSwapTarget,
            swapData
        );
        
        console.log("Initial Collateral (satoshi):", initialCollateral);
        console.log("Flash Loan Borrow (satoshi):", borrowAmount);
        console.log("Total Collateral (satoshi):", initialCollateral + borrowAmount);
        console.log("fxUSD to Mint:", fxUSDToMint / 1e18);
        
        // Step 5: 执行闪电开仓
        console.log("\n--- Step 5: Execute Flash Open ---");
        
        // 调用 openOrAddPositionFlashLoanV2
        // 注意：WBTC 是 ERC20，不需要发送 ETH
        WBTCFlashRouter(payable(wbtcRouter)).openOrAddPositionFlashLoanV2(
            params,
            wbtcPool,
            0,              // positionId = 0 表示创建新仓位
            borrowAmount,   // 闪电贷借入数量
            hookData
        );
        
        console.log("Flash Open executed successfully!");
        
        // Step 6: 验证仓位
        console.log("\n--- Step 6: Verify Position ---");
        verifyPosition();
    }
    
    /**
     * @notice 验证用户仓位状态
     */
    function verifyPosition() internal view {
        // 查询用户的仓位 NFT 余额
        uint256 balance = AaveFundingPool(wbtcPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);
        
        if (balance > 0) {
            console.log("SUCCESS: User has", balance, "position(s)");
            
            // 尝试获取仓位详情
            try AaveFundingPool(wbtcPool).getPosition(1) returns (uint256 coll, uint256 debt) {
                console.log("Position 1 Collateral (satoshi):", coll);
                console.log("Position 1 Debt (fxUSD):", debt / 1e18);
                
                // 计算债务比率
                uint256 collValueUSD = coll * 100000 * 1e18 / WBTC_UNIT;
                uint256 debtRatio = debt * 1e18 / collValueUSD;
                console.log("Debt Ratio (%):", debtRatio * 100 / 1e18);
            } catch {
                console.log("Could not fetch position details");
            }
        } else {
            console.log("ERROR: No position found for user");
        }
    }
}
