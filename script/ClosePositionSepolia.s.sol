// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/**
 * @title ClosePositionRouter
 * @notice 用于 Sepolia 的平仓路由器合约
 * @dev 继承闪贷平仓功能和 Morpho 闪贷回调功能
 */
contract ClosePositionRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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
        LibRouter.approveTarget(target, spender);
    }
    
    function setRevenuePool(address _revenuePool) external {
        LibRouter.updateRevenuePool(_revenuePool);
    }
}

/**
 * @title SwapTargetForClose
 * @notice 用于平仓的交换目标合约
 * @dev 处理抵押品代币到 fxUSD 的交换
 */
contract SwapTargetForClose {
    address public fxUSD;
    address public collateralToken;
    
    constructor(address _fxUSD, address _collateralToken) {
        fxUSD = _fxUSD;
        collateralToken = _collateralToken;
    }
    
    receive() external payable {}
    
    /**
     * @notice 执行交换：抵押品代币 -> fxUSD
     * @dev 从调用数据中解码期望返回的 fxUSD 数量
     *      从调用者接收抵押品代币，返回 fxUSD
     */
    fallback() external payable {
        // 从调用数据中解码期望返回的 fxUSD 数量
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        
        // 从调用者（路由器）接收抵押品代币
        uint256 collateralAmount = IERC20(collateralToken).allowance(msg.sender, address(this));
        if (collateralAmount > 0) {
            IERC20(collateralToken).transferFrom(msg.sender, address(this), collateralAmount);
        }
        
        // 将 fxUSD 转给调用者（路由器）
        IERC20(fxUSD).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title ClosePositionSepolia
 * @notice Sepolia 链上平仓功能测试脚本
 * @dev 支持部分平仓和完全平仓两种模式
 * 
 * 平仓流程：
 * 1. 通过闪电贷借入抵押品代币
 * 2. 将抵押品代币兑换为 fxUSD
 * 3. 使用 fxUSD 偿还仓位债务
 * 4. 提取剩余抵押品
 * 5. 偿还闪电贷
 */
contract ClosePositionSepolia is Script {
    // Morpho Blue 地址（Sepolia 测试网）
    // 如果 Sepolia 上没有部署 Morpho，将使用 MockMorpho
    address constant MORPHO_SEPOLIA = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;
    address revenuePool;
    
    /**
     * @notice 主执行函数
     */
    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        revenuePool = vm.parseJsonAddress(json, ".RevenuePool");
        
        // 获取部署者私钥和地址
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Sepolia Close Position Script ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // 检查是否有现有仓位
        uint256 positionId = checkExistingPosition();
        
        if (positionId == 0) {
            console.log("\nNo existing position found. Please create a position first.");
            console.log("You can use TestFlashOpenPosition.s.sol to create a position.");
            vm.stopBroadcast();
            return;
        }
        
        // 执行平仓
        executeClosePosition(positionId);
        
        vm.stopBroadcast();
    }
    
    /**
     * @notice 检查用户是否有现有仓位
     * @return positionId 仓位 ID，如果没有则返回 0
     */
    function checkExistingPosition() internal view returns (uint256 positionId) {
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("\n--- Checking Existing Position ---");
        console.log("User Position NFT Balance:", balance);
        
        if (balance == 0) {
            console.log("No position found for user");
            return 0;
        }
        
        // 查找有实际余额的仓位（抵押品或债务 > 0）
        for (uint256 i = 1; i <= 100; i++) {
            try AaveFundingPool(wstETHPool).ownerOf(i) returns (address owner) {
                if (owner == deployer) {
                    (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(i);
                    console.log("Checking Position ID:", i);
                    console.log("  Collateral:", coll);
                    console.log("  Debt:", debt);
                    
                    // 只返回有实际余额的仓位
                    if (coll > 0 || debt > 0) {
                        positionId = i;
                        console.log("Found valid position with balance!");
                        break;
                    }
                }
            } catch {
                continue;
            }
        }
        
        if (positionId == 0) {
            console.log("No position with balance found");
        }
        
        return positionId;
    }
    
    /**
     * @notice 执行平仓操作
     * @param positionId 要平仓的仓位 ID
     */
    function executeClosePosition(uint256 positionId) internal {
        // 获取仓位信息
        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
        
        console.log("\n--- Position Information ---");
        console.log("Position ID:", positionId);
        console.log("Collateral:", coll);
        console.log("Debt:", debt);
        
        // 部署或获取 Morpho 实例
        address morphoAddress = getOrDeployMorpho();
        
        // 部署路由器
        ClosePositionRouter router = new ClosePositionRouter(
            morphoAddress,
            poolManager,
            address(0), // 无白名单限制
            fxUSD
        );
        console.log("\nClosePositionRouter deployed at:", address(router));
        
        // 设置收益池
        router.setRevenuePool(revenuePool);
        console.log("Revenue pool set to:", revenuePool);
        
        // 部署交换目标合约
        SwapTargetForClose swapTarget = new SwapTargetForClose(fxUSD, mockWstETH);
        console.log("SwapTargetForClose deployed at:", address(swapTarget));
        
        // 批准交换目标
        router.approveTarget(address(swapTarget), address(swapTarget));
        
        // 授权 Router 转移仓位 NFT
        IERC721(wstETHPool).approve(address(router), positionId);
        console.log("Approved Router to transfer position NFT");
        
        // 计算闪电贷金额（需要足够的抵押品来兑换 fxUSD 偿还债务）
        // 简化计算：假设 1 wstETH = 3000 USD，需要 debt / 3000 的 wstETH
        // 实际应该使用价格预言机获取准确汇率
        uint256 borrowAmount = (debt * 1e18) / (3000 * 1e18); // 简化计算
        if (borrowAmount < coll) {
            borrowAmount = coll; // 至少借入与抵押品相等的数量
        }
        
        // 为交换目标准备 fxUSD
        // 注意：在测试环境中，我们可以直接给 SwapTarget 铸造 fxUSD
        MockERC20 wstETHToken = MockERC20(mockWstETH);
        uint256 swapTargetFxUSDBalance = IERC20(fxUSD).balanceOf(address(swapTarget));
        console.log("SwapTarget fxUSD balance:", swapTargetFxUSDBalance);
        console.log("Required fxUSD:", debt);
        
        if (swapTargetFxUSDBalance < debt) {
            console.log("Preparing fxUSD for SwapTarget...");
            
            // 在测试环境中，直接给 SwapTarget 铸造 fxUSD
            // 注意：这需要 fxUSD 是 MockERC20 或者有 mint 函数
            // 如果 fxUSD 是真实的 FxUSDRegeneracy，我们需要通过 PoolManager 来获得
            try MockERC20(fxUSD).mint(address(swapTarget), debt) {
                console.log("Minted fxUSD to SwapTarget:", debt);
            } catch {
                // 如果 mint 失败，尝试通过多次临时仓位获得 fxUSD
                console.log("Cannot mint fxUSD directly, trying multiple temporary positions...");
                uint256 totalFxUSDNeeded = debt;
                uint256 maxDebtPerTemp = 5000 ether; // 每次最多 5,000 fxUSD
                uint256 accumulatedFxUSD = 0;
                
                // 多次开临时仓位，直到获得足够的 fxUSD
                while (accumulatedFxUSD < totalFxUSDNeeded) {
                    uint256 neededFxUSD = totalFxUSDNeeded - accumulatedFxUSD;
                    if (neededFxUSD > maxDebtPerTemp) {
                        neededFxUSD = maxDebtPerTemp;
                    }
                    
                    uint256 tempCollateral = (neededFxUSD * 11) / (8 * 3000);
                    if (tempCollateral < 1 ether) tempCollateral = 1 ether;
                    
                    wstETHToken.mint(deployer, tempCollateral);
                    wstETHToken.approve(poolManager, tempCollateral);
                    
                    try IPoolManager(poolManager).operate(
                        wstETHPool,
                        0,
                        int256(tempCollateral),
                        int256(neededFxUSD)
                    ) returns (uint256) {
                        uint256 deployerFxUSD = IERC20(fxUSD).balanceOf(deployer);
                        uint256 transferAmount = deployerFxUSD < neededFxUSD ? deployerFxUSD : neededFxUSD;
                        if (transferAmount > 0) {
                            IERC20(fxUSD).transfer(address(swapTarget), transferAmount);
                            accumulatedFxUSD += transferAmount;
                            console.log("Transferred fxUSD to SwapTarget:", transferAmount, "Total:", accumulatedFxUSD);
                        }
                        if (accumulatedFxUSD >= totalFxUSDNeeded) break;
                    } catch {
                        console.log("Failed to open temporary position, stopping...");
                        break;
                    }
                }
                
                if (accumulatedFxUSD < totalFxUSDNeeded) {
                    console.log("Warning: Could not prepare enough fxUSD. Needed:", totalFxUSDNeeded, "Got:", accumulatedFxUSD);
                }
            }
        } else {
            console.log("SwapTarget has sufficient fxUSD");
        }
        
        // 为 Morpho 准备抵押品代币（如果是 MockMorpho）
        // 检查是否是 MockMorpho（通过尝试调用 flashLoan 来判断，或者直接转账）
        // 为了简化，我们直接给地址转账代币
        uint256 morphoBalance = wstETHToken.balanceOf(morphoAddress);
        if (morphoBalance < borrowAmount * 2) {
            // 如果余额不足，铸造代币给 MockMorpho
            wstETHToken.mint(morphoAddress, borrowAmount * 2);
            console.log("Minted collateral to Morpho:", borrowAmount * 2);
        }
        
        // 检查 SwapTarget 的 fxUSD 余额，决定是部分平仓还是完全平仓
        uint256 swapTargetFxUSD = IERC20(fxUSD).balanceOf(address(swapTarget));
        console.log("SwapTarget fxUSD balance:", swapTargetFxUSD);
        
        if (swapTargetFxUSD >= debt) {
            // 完全平仓
            console.log("Executing full close...");
            executeFullClose(router, swapTarget, positionId, coll, debt, borrowAmount);
        } else if (swapTargetFxUSD > 0) {
            // 部分平仓：使用 SwapTarget 现有的 fxUSD 数量
            console.log("Executing partial close with available fxUSD...");
            // 简化计算：假设债务比率 66.67%，1 wstETH = 3000 USD
            uint256 partialColl = (swapTargetFxUSD * 3) / (2 * 3000); // 简化：debt * 3 / (2 * 3000)
            if (partialColl > coll) partialColl = coll;
            uint256 partialBorrowAmount = (partialColl * borrowAmount) / coll;
            console.log("Partial close - Collateral:", partialColl);
            console.log("Partial close - Debt:", swapTargetFxUSD);
            executePartialClose(router, swapTarget, positionId, partialColl, swapTargetFxUSD, partialBorrowAmount);
        } else {
            console.log("Error: SwapTarget has no fxUSD. Cannot close position.");
            return;
        }
        
        // 检查平仓后的状态
        checkPositionAfterClose(positionId);
    }
    
    /**
     * @notice 执行完全平仓
     */
    function executeFullClose(
        ClosePositionRouter router,
        SwapTargetForClose swapTarget,
        uint256 positionId,
        uint256 coll,
        uint256 debt,
        uint256 borrowAmount
    ) internal {
        console.log("\n--- Executing Full Close ---");
        console.log("Position ID:", positionId);
        console.log("Flash Loan Borrow Amount:", borrowAmount);
        console.log("Debt to Repay:", debt);
        
        // 准备平仓参数
        // 如果 tokenOut 和 collateralToken 相同，则不需要转换
        // 但是 convertAndTransferOut 仍然需要 converter 在已批准列表中
        // 我们可以将 converter 设置为 SwapTarget（已批准），但 routes 为空，这样就不会实际转换
        LibRouter.ConvertOutParams memory closeParams = LibRouter.ConvertOutParams({
            tokenOut: mockWstETH, // 输出代币：wstETH（与抵押品代币相同，无需转换）
            converter: address(swapTarget), // 使用已批准的目标（但 routes 为空，不会实际转换）
            encodings: 0,
            routes: new uint256[](0), // 空路由，不会实际转换
            minOut: 0,
            signature: ""
        });
        
        // 准备交换数据
        bytes memory closeSwapData = abi.encode(debt); // 期望返回的 fxUSD 数量
        uint256 maxRatio = 1e18; // 最大债务比率（完全平仓时不需要检查）
        bytes32 miscData = bytes32(maxRatio << 60);
        
        bytes memory closeCallbackData = abi.encode(
            miscData,
            debt, // fxUSD 数量
            address(swapTarget),
            closeSwapData
        );
        
        // 执行平仓
        router.closeOrRemovePositionFlashLoanV2(
            closeParams,
            wstETHPool,
            positionId,
            coll, // amountOut: 要提取的抵押品数量
            borrowAmount, // borrowAmount: 闪电贷借入的抵押品数量
            closeCallbackData
        );
        
        console.log("Full close executed successfully!");
    }
    
    /**
     * @notice 执行部分平仓
     */
    function executePartialClose(
        ClosePositionRouter router,
        SwapTargetForClose swapTarget,
        uint256 positionId,
        uint256 collToWithdraw,
        uint256 debtToRepay,
        uint256 borrowAmount
    ) internal {
        console.log("\n--- Executing Partial Close ---");
        console.log("Position ID:", positionId);
        console.log("Collateral to Withdraw:", collToWithdraw);
        console.log("Debt to Repay:", debtToRepay);
        console.log("Flash Loan Borrow Amount:", borrowAmount);
        
        // 准备平仓参数
        // 使用 SwapTarget 作为 converter（已批准），但 routes 为空，这样就不会实际转换
        LibRouter.ConvertOutParams memory closeParams = LibRouter.ConvertOutParams({
            tokenOut: mockWstETH,
            converter: address(swapTarget), // 使用已批准的目标
            encodings: 0,
            routes: new uint256[](0), // 空路由，不会实际转换
            minOut: 0,
            signature: ""
        });
        
        // 准备交换数据
        bytes memory closeSwapData = abi.encode(debtToRepay);
        uint256 maxRatio = 850000000000000000; // 85% 最大债务比率
        bytes32 miscData = bytes32(maxRatio << 60);
        
        bytes memory closeCallbackData = abi.encode(
            miscData,
            debtToRepay,
            address(swapTarget),
            closeSwapData
        );
        
        // 执行部分平仓
        router.closeOrRemovePositionFlashLoanV2(
            closeParams,
            wstETHPool,
            positionId,
            collToWithdraw,
            borrowAmount,
            closeCallbackData
        );
        
        console.log("Partial close executed successfully!");
    }
    
    /**
     * @notice 获取或部署 Morpho 实例
     * @return morphoAddress Morpho 合约地址
     */
    function getOrDeployMorpho() internal returns (address morphoAddress) {
        // 检查 Sepolia 上是否有真实的 Morpho
        if (MORPHO_SEPOLIA.code.length > 0) {
            console.log("Using real Morpho at:", MORPHO_SEPOLIA);
            return MORPHO_SEPOLIA;
        }
        
        // 如果没有，部署 MockMorpho
        console.log("Morpho not found, deploying MockMorpho...");
        MockMorpho mockMorpho = new MockMorpho();
        morphoAddress = address(mockMorpho);
        console.log("MockMorpho deployed at:", morphoAddress);
        
        return morphoAddress;
    }
    
    /**
     * @notice 检查平仓后的仓位状态
     */
    function checkPositionAfterClose(uint256 positionId) internal view {
        console.log("\n--- Position Status After Close ---");
        
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);
        
        try AaveFundingPool(wstETHPool).getPosition(positionId) returns (uint256 coll, uint256 debt) {
            console.log("Position", positionId, "Collateral:", coll);
            console.log("Position", positionId, "Debt:", debt);
            if (coll == 0 && debt == 0) {
                console.log(" Position successfully closed!");
            } else {
                console.log(" Position still has collateral or debt");
            }
        } catch {
            console.log("Position", positionId, "not found or already closed");
        }
        
        // 检查用户余额
        uint256 wstETHBalance = IERC20(mockWstETH).balanceOf(deployer);
        uint256 fxUSDBalance = IERC20(fxUSD).balanceOf(deployer);
        console.log("User wstETH Balance:", wstETHBalance);
        console.log("User fxUSD Balance:", fxUSDBalance);
    }
}

