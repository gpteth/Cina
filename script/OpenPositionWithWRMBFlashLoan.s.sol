// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockMultiPathConverter.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title WRMBFlashLoanRouter
 * @notice WRMB 闪电贷路由器，支持通过 Uniswap 进行 WRMB 开仓
 * @dev 继承闪贷开仓功能和 Morpho 闪贷回调功能
 */
contract WRMBFlashLoanRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
    using EnumerableSet for EnumerableSet.AddressSet;

    /// @notice WRMB 代币地址
    address public immutable wrmb;

    /// @notice 构造函数
    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD,
        address _wrmb
    )
        PositionOperateFlashLoanFacetV2(_morpho, _poolManager, _whitelist, _fxUSD)
        MorphoFlashLoanCallbackFacet(_morpho)
    {
        wrmb = _wrmb;
    }

    receive() external payable {}

    /// @notice 批准交换目标
    function approveTarget(address target, address spender) external {
        LibRouter.approveTarget(target, spender);
    }

    /// @notice 设置收益池
    function setRevenuePool(address _revenuePool) external {
        LibRouter.updateRevenuePool(_revenuePool);
    }
}

/**
 * @title MockUniswapSwapTarget
 * @notice 模拟 Uniswap 交换目标，用于测试环境
 */
contract MockUniswapSwapTarget {
    address public wrmb;
    address public wstETH;
    address public fxUSD;
    
    // 交换比率：1 WRMB = 0.001 wstETH
    uint256 public constant WRMB_TO_WSTETH_RATE = 1e15; // 0.001 * 1e18
    
    constructor(address _wrmb, address _wstETH, address _fxUSD) {
        wrmb = _wrmb;
        wstETH = _wstETH;
        fxUSD = _fxUSD;
    }
    
    receive() external payable {}
    
    /// @notice WRMB -> wstETH 交换
    function swapWRMBToCollateral(
        uint256 wrmbAmount,
        uint256 minOut,
        address recipient
    ) external returns (uint256 collateralOut) {
        IERC20(wrmb).transferFrom(msg.sender, address(this), wrmbAmount);
        collateralOut = (wrmbAmount * WRMB_TO_WSTETH_RATE) / 1e18;
        require(collateralOut >= minOut, "Insufficient output");
        IERC20(wstETH).transfer(recipient, collateralOut);
    }
    
    /// @notice fxUSD -> wstETH 交换（用于偿还闪电贷）
    function swapFxUSDToCollateral(
        uint256 fxUSDAmount,
        uint256 minOut,
        address recipient
    ) external returns (uint256 collateralOut) {
        IERC20(fxUSD).transferFrom(msg.sender, address(this), fxUSDAmount);
        // 假设 fxUSD:wstETH = 3000:1
        collateralOut = (fxUSDAmount * 1e18) / (3000 * 1e18);
        require(collateralOut >= minOut, "Insufficient output");
        IERC20(wstETH).transfer(recipient, collateralOut);
    }
    
    /// @notice 回退函数处理交换
    fallback() external payable {
        if (msg.data.length >= 32) {
            uint256 returnAmount = abi.decode(msg.data, (uint256));
            IERC20(wstETH).transfer(msg.sender, returnAmount);
        }
    }
}

/**
 * @title OpenPositionWithWRMBFlashLoan
 * @notice WRMB 闪电贷开仓脚本
 * @dev 支持通过 WRMB 和 Uniswap 路由进行杠杆开仓
 *
 * 开仓流程：
 * 1. 用户提供 WRMB 代币
 * 2. 通过 Uniswap 将 WRMB 兑换为抵押品（如 wstETH）
 * 3. 通过 Morpho Blue 闪电贷借入额外的抵押品
 * 4. 使用总抵押品开仓
 * 5. 借出 fxUSD
 * 6. 将 fxUSD 通过 WRMB 路由兑换为抵押品偿还闪电贷
 *
 * 使用方法：
 * forge script script/OpenPositionWithWRMBFlashLoan.s.sol:OpenPositionWithWRMBFlashLoan --rpc-url sepolia --broadcast
 */
contract OpenPositionWithWRMBFlashLoan is Script {
    // 从部署文件加载的地址
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address revenuePool;
    address wrmb;
    address wrmbFlashLoanRouter;
    address swapTarget;
    address deployer;

    function run() external {
        // 加载部署地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");

        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        revenuePool = vm.parseJsonAddress(json, ".RevenuePool");

        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n========================================");
        console.log("  WRMB Flash Loan Open Position");
        console.log("========================================");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);
        console.log("FxUSD:", fxUSD);

        vm.startBroadcast(deployerPrivateKey);

        // 部署合约
        deployContracts();

        // 执行开仓
        executeOpenPosition();

        vm.stopBroadcast();

        console.log("\n========================================");
        console.log("  Deployment Complete");
        console.log("========================================");
    }

    /**
     * @notice 部署必要的合约
     */
    function deployContracts() internal {
        console.log("\n--- Deploying Contracts ---");
        
        // 1. 部署 WRMB 代币
        MockERC20 wrmbToken = new MockERC20("Wrapped RMB", "WRMB", 18);
        wrmb = address(wrmbToken);
        console.log("WRMB Token deployed at:", wrmb);

        // 为部署者铸造 WRMB
        wrmbToken.mint(deployer, 100000 ether);
        console.log("Minted 100,000 WRMB to deployer");

        // 2. 部署 MockMorpho（闪电贷提供者）
        MockMorpho morpho = new MockMorpho();
        address morphoAddress = address(morpho);
        console.log("MockMorpho deployed at:", morphoAddress);

        // 3. 部署 MockUniswapSwapTarget
        MockUniswapSwapTarget target = new MockUniswapSwapTarget(wrmb, mockWstETH, fxUSD);
        swapTarget = address(target);
        console.log("MockUniswapSwapTarget deployed at:", swapTarget);

        // 4. 部署 WRMBFlashLoanRouter
        WRMBFlashLoanRouter router = new WRMBFlashLoanRouter(
            morphoAddress,
            poolManager,
            address(0), // 无白名单限制
            fxUSD,
            wrmb
        );
        wrmbFlashLoanRouter = address(router);
        console.log("WRMBFlashLoanRouter deployed at:", wrmbFlashLoanRouter);

        // 5. 配置路由器
        router.setRevenuePool(revenuePool);
        router.approveTarget(swapTarget, swapTarget);
        console.log("Router configured");

        // 6. 为 Morpho 准备流动性
        MockERC20(mockWstETH).mint(morphoAddress, 10000 ether);
        console.log("Minted 10,000 wstETH to Morpho");

        // 7. 为 SwapTarget 准备流动性
        MockERC20(mockWstETH).mint(swapTarget, 10000 ether);
        console.log("Minted 10,000 wstETH to SwapTarget");

        // 8. 保存部署地址
        saveDeploymentAddresses();
    }

    /**
     * @notice 执行开仓操作
     */
    function executeOpenPosition() internal {
        console.log("\n--- Executing Open Position ---");

        // 参数配置
        uint256 wrmbAmount = 1000 ether; // 1000 WRMB
        uint256 flashLoanAmount = 5 ether; // 5 wstETH 闪电贷
        
        console.log("WRMB Amount:", wrmbAmount / 1e18);
        console.log("Flash Loan Amount (wstETH):", flashLoanAmount / 1e18);

        // 1. 将 WRMB 兑换为 wstETH
        IERC20(wrmb).approve(swapTarget, wrmbAmount);
        uint256 collateralFromWRMB = MockUniswapSwapTarget(payable(swapTarget)).swapWRMBToCollateral(
            wrmbAmount,
            0,
            deployer
        );
        console.log("Collateral from WRMB:", collateralFromWRMB / 1e18, "wstETH");

        // 2. 准备开仓参数
        uint256 totalCollateral = collateralFromWRMB + flashLoanAmount;
        uint256 fxUSDToMint = (totalCollateral * 3000 * 50) / 100; // 50% 债务比率，假设 wstETH = $3000
        
        console.log("Total Collateral:", totalCollateral / 1e18, "wstETH");
        console.log("fxUSD to Mint:", fxUSDToMint / 1e18);

        // 3. 构建 ConvertInParams
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: mockWstETH,
            amount: collateralFromWRMB,
            target: swapTarget,
            data: "",
            minOut: 0,
            signature: ""
        });

        // 4. 构建回调数据
        bytes memory swapData = abi.encode(flashLoanAmount);
        uint256 maxRatio = 1e18; // 100%
        bytes32 miscData = bytes32(maxRatio << 60);
        
        bytes memory hookData = abi.encode(
            miscData,
            fxUSDToMint,
            swapTarget,
            swapData
        );

        // 5. 授权抵押品给路由器
        IERC20(mockWstETH).approve(wrmbFlashLoanRouter, collateralFromWRMB);

        // 6. 执行闪电贷开仓
        console.log("\nExecuting flash loan open position...");
        
        WRMBFlashLoanRouter(payable(wrmbFlashLoanRouter)).openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0, // 新仓位
            flashLoanAmount,
            hookData
        );

        console.log("Position opened successfully!");

        // 7. 验证仓位
        verifyPosition();
    }

    /**
     * @notice 验证用户仓位状态
     */
    function verifyPosition() internal view {
        uint256 balance = IERC721(wstETHPool).balanceOf(deployer);
        console.log("\n--- Position Verification ---");
        console.log("User Position NFT Balance:", balance);

        if (balance > 0) {
            console.log("SUCCESS: User has", balance, "position(s)");

            // 尝试获取仓位详情
            try AaveFundingPool(wstETHPool).getPosition(1) returns (uint256 coll, uint256 debt) {
                console.log("Position 1 Collateral (wstETH):", coll / 1e18);
                console.log("Position 1 Debt (fxUSD):", debt / 1e18);
            } catch {
                console.log("Could not fetch position details");
            }
        } else {
            console.log("Note: No position found (may need to check transaction)");
        }
    }

    /**
     * @notice 保存部署地址到 JSON 文件
     */
    function saveDeploymentAddresses() internal {
        // 读取现有部署
        string memory existingJson = vm.readFile("./deployments/sepolia-latest.json");

        string memory json = "deployment";

        // 保留现有地址
        vm.serializeAddress(json, "ProxyAdmin", vm.parseJsonAddress(existingJson, ".ProxyAdmin"));
        vm.serializeAddress(json, "EmptyContract", vm.parseJsonAddress(existingJson, ".EmptyContract"));
        vm.serializeAddress(json, "MockUSDC", vm.parseJsonAddress(existingJson, ".MockUSDC"));
        vm.serializeAddress(json, "MockWstETH", vm.parseJsonAddress(existingJson, ".MockWstETH"));
        vm.serializeAddress(json, "MockUSDCOracle", vm.parseJsonAddress(existingJson, ".MockUSDCOracle"));
        vm.serializeAddress(json, "MockETHOracle", vm.parseJsonAddress(existingJson, ".MockETHOracle"));
        vm.serializeAddress(json, "PoolManager", vm.parseJsonAddress(existingJson, ".PoolManager"));
        vm.serializeAddress(json, "FxUSD", vm.parseJsonAddress(existingJson, ".FxUSD"));
        vm.serializeAddress(json, "FxUSDBasePool", vm.parseJsonAddress(existingJson, ".FxUSDBasePool"));
        vm.serializeAddress(json, "PegKeeper", vm.parseJsonAddress(existingJson, ".PegKeeper"));
        vm.serializeAddress(json, "ReservePool", vm.parseJsonAddress(existingJson, ".ReservePool"));
        vm.serializeAddress(json, "RevenuePool", vm.parseJsonAddress(existingJson, ".RevenuePool"));
        vm.serializeAddress(json, "WstETHPool", vm.parseJsonAddress(existingJson, ".WstETHPool"));
        vm.serializeAddress(json, "WstETHPriceOracle", vm.parseJsonAddress(existingJson, ".WstETHPriceOracle"));

        // 添加新部署的地址
        vm.serializeAddress(json, "WRMB", wrmb);
        vm.serializeAddress(json, "MockUniswapSwapTarget", swapTarget);
        string memory finalJson = vm.serializeAddress(json, "WRMBFlashLoanRouter", wrmbFlashLoanRouter);

        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment saved to: ./deployments/sepolia-latest.json");
    }
}
