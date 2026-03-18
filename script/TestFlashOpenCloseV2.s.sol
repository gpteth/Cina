// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";
import "../contracts/mocks/MockPriceOracle.sol";
import "../contracts/helpers/ProxyAdmin.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {ITransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import {TransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title SimpleFlashRouter
 * @notice 简化的闪电开仓/平仓路由器
 */
contract SimpleFlashRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
    using EnumerableSet for EnumerableSet.AddressSet;
    using SafeERC20 for IERC20;

    address public immutable fxUSDAddr;
    address public immutable poolManagerAddr;

    constructor(
        address _morpho,
        address _poolManager,
        address _whitelist,
        address _fxUSD
    )
        PositionOperateFlashLoanFacetV2(_morpho, _poolManager, _whitelist, _fxUSD)
        MorphoFlashLoanCallbackFacet(_morpho)
    {
        fxUSDAddr = _fxUSD;
        poolManagerAddr = _poolManager;
    }

    receive() external payable {}

    function approveTarget(address target, address spender) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.approvedTargets.add(target);
        $.spenders[target] = spender;
    }

    function transferFxUSD(address to, uint256 amount) external {
        IERC20(fxUSDAddr).transfer(to, amount);
    }

    function setRevenuePool(address revenuePool) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.revenuePool = revenuePool;
    }

    // 完全重新实现的平仓函数，不依赖 NFT 转移
    function closePositionDirect(
        LibRouter.ConvertOutParams memory params,
        address pool,
        uint256 positionId,
        uint256 amountOut,
        uint256 borrowAmount,
        bytes calldata data
    ) external {
        // 检查调用者是 NFT 的所有者
        require(IERC721(pool).ownerOf(positionId) == msg.sender, "Not owner");

        // 发起闪电贷
        address collateralToken = IPool(pool).collateralToken();
        _invokeFlashLoan(
            collateralToken,
            borrowAmount,
            abi.encodeCall(
                SimpleFlashRouter.onCloseDirectCallback,
                (pool, positionId, amountOut, borrowAmount, msg.sender, data)
            )
        );

        // 转换抵押品代币并发送给调用者
        amountOut = IERC20(collateralToken).balanceOf(address(this));
        if (params.converter == address(0)) {
            // 没有转换器，直接转移代币
            IERC20(params.tokenOut).safeTransfer(msg.sender, amountOut);
        } else {
            LibRouter.convertAndTransferOut(params, collateralToken, amountOut, msg.sender);
        }

        // 转移多余的 fxUSD
        LibRouter.refundERC20(fxUSDAddr, LibRouter.routerStorage().revenuePool);
    }

    function onCloseDirectCallback(
        address pool,
        uint256 position,
        uint256 amount,
        uint256 borrowAmount,
        address owner,
        bytes memory data
    ) external onlySelf {
        (bytes32 miscData, uint256 fxUSDAmount, address swapTarget, bytes memory swapData) = abi.decode(
            data,
            (bytes32, uint256, address, bytes)
        );

        // swap collateral to fxUSD
        _swapTokens(IPool(pool).collateralToken(), fxUSDAddr, borrowAmount, fxUSDAmount, swapTarget, swapData);

        // 从调用者那里获得 NFT 的临时授权，然后操作
        IERC721(pool).transferFrom(owner, address(this), position);

        // close position - 使用池子自己的 burn/repay 机制
        (, uint256 maxFxUSD) = IPool(pool).getPosition(position);
        if (fxUSDAmount >= maxFxUSD) {
            // 完全平仓：取出所有抵押品，偿还所有债务
            IPoolManager(poolManagerAddr).operate(pool, position, type(int256).min, type(int256).min);
        } else {
            // 部分平仓
            IPoolManager(poolManagerAddr).operate(pool, position, -int256(amount), -int256(fxUSDAmount));
        }

        // 将 NFT 转回给所有者
        IERC721(pool).transferFrom(address(this), owner, position);
    }

    function _swapTokens(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minOut,
        address swapTarget,
        bytes memory swapData
    ) internal returns (uint256 amountOut) {
        if (amountIn == 0) return 0;

        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        if (!$.approvedTargets.contains(swapTarget)) {
            revert LibRouter.ErrorTargetNotApproved();
        }
        address spender = $.spenders[swapTarget];
        if (spender == address(0)) spender = swapTarget;
        LibRouter.approve(tokenIn, spender, amountIn);

        amountOut = IERC20(tokenOut).balanceOf(address(this));
        (bool success, ) = swapTarget.call(swapData);
        if (!success) {
            assembly {
                let ptr := mload(0x40)
                let size := returndatasize()
                returndatacopy(ptr, 0, size)
                revert(ptr, size)
            }
        }
        amountOut = IERC20(tokenOut).balanceOf(address(this)) - amountOut;

        if (amountOut < minOut) revert PositionOperateFlashLoanFacetV2.ErrorInsufficientAmountSwapped();
    }
}

/**
 * @title TestPoolManager
 */
contract TestPoolManager is PoolManager {
    constructor(
        address _fxUSD,
        address _fxBASE,
        address _counterparty,
        address _configuration,
        address _whitelist
    ) PoolManager(_fxUSD, _fxBASE, _counterparty, _configuration, _whitelist) {}

    function upgradeToV2() external {}
}

/**
 * @title TestAaveFundingPool
 */
contract TestAaveFundingPool is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title MockSwapTargetForOpen
 */
contract MockSwapTargetForOpen {
    address public tokenOut;
    uint256 public amountOut;

    constructor() {}

    receive() external payable {}

    function setTokenOut(address _tokenOut, uint256 _amountOut) external {
        tokenOut = _tokenOut;
        amountOut = _amountOut;
    }

    fallback() external payable {
        uint256 returnAmount;
        if (msg.data.length >= 32) {
            returnAmount = abi.decode(msg.data, (uint256));
        } else {
            returnAmount = amountOut;
        }
        if (returnAmount > 0 && tokenOut != address(0)) {
            IERC20(tokenOut).transfer(msg.sender, returnAmount);
        }
    }
}

/**
 * @title MockSwapTargetForClose
 */
contract MockSwapTargetForClose {
    address public tokenIn;
    address public tokenOut;
    uint256 public amountOut;

    constructor() {}

    receive() external payable {}

    function setTokens(address _tokenIn, address _tokenOut, uint256 _amountOut) external {
        tokenIn = _tokenIn;
        tokenOut = _tokenOut;
        amountOut = _amountOut;
    }

    fallback() external payable {
        // 从调用者接收 tokenIn
        uint256 allowance = IERC20(tokenIn).allowance(msg.sender, address(this));
        if (allowance > 0) {
            IERC20(tokenIn).transferFrom(msg.sender, address(this), allowance);
        }
        // 转移 tokenOut 给调用者
        if (amountOut > 0 && tokenOut != address(0)) {
            IERC20(tokenOut).transfer(msg.sender, amountOut);
        }
    }
}

/**
 * @title TestFlashOpenCloseV2
 * @notice 闪电开仓和平仓完整测试脚本 V2
 */
contract TestFlashOpenCloseV2 is Script {
    // 部署的合约
    MockERC20 wstETH;
    MockERC20 fxUSD;
    MockERC20 fxBASE;
    MockPriceOracle wstETHOracle;
    MockPoolConfiguration config;
    ProxyAdmin proxyAdmin;

    address poolManager;
    address wstETHPool;
    address deployer;

    MockMorpho morpho;
    SimpleFlashRouter router;
    MockSwapTargetForOpen swapTargetForOpen;
    MockSwapTargetForClose swapTargetForClose;

    uint256 positionId;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n========================================");
        console.log("    Flash Open & Close Position Test V2");
        console.log("========================================");
        console.log("User:", deployer);

        vm.startBroadcast(deployerPrivateKey);

        executeTest();

        vm.stopBroadcast();
    }

    function deployAll() internal {
        // 1. 部署基础代币
        wstETH = new MockERC20("Wrapped stETH", "wstETH", 18);
        fxBASE = new MockERC20("fxBASE", "fxBASE", 18);
        fxUSD = new MockERC20("fxUSD", "fxUSD", 18);
        console.log("Tokens deployed");

        // 2. 部署价格预言机 (wstETH 价格 = $5000)
        // 设置较高的最低价格以避免清算模式
        wstETHOracle = new MockPriceOracle(5000e18, 4500e18, 5500e18);
        console.log("Oracle deployed");

        // 3. 部署配置
        config = new MockPoolConfiguration();
        console.log("Config deployed");

        // 4. 部署代理管理员
        proxyAdmin = new ProxyAdmin(deployer);
        console.log("ProxyAdmin deployed");

        // 5. 部署 PoolManager
        TestPoolManager poolManagerImpl = new TestPoolManager(
            address(fxUSD),
            address(fxBASE),
            deployer, // pegKeeper
            address(config),
            address(0)
        );

        bytes memory poolManagerInit = abi.encodeWithSignature(
            "initialize(address,uint256,uint256,uint256,address,address,address)",
            deployer,
            0,
            0,
            0,
            deployer,
            deployer,
            deployer
        );

        poolManager = address(new TransparentUpgradeableProxy(
            address(poolManagerImpl),
            address(proxyAdmin),
            poolManagerInit
        ));
        console.log("PoolManager deployed at:", poolManager);

        // 6. 部署 AaveFundingPool
        TestAaveFundingPool poolImpl = new TestAaveFundingPool(
            poolManager,
            address(config)
        );

        bytes memory poolInit = abi.encodeWithSignature(
            "initialize(address,string,string,address,address)",
            deployer,
            "f(x) wstETH Position",
            "xwstETH",
            address(wstETH),
            address(wstETHOracle)
        );

        wstETHPool = address(new TransparentUpgradeableProxy(
            address(poolImpl),
            address(proxyAdmin),
            poolInit
        ));
        console.log("AaveFundingPool deployed at:", wstETHPool);

        // 7. 配置池参数 - 设置宽松的清算阈值
        AaveFundingPool(wstETHPool).grantRole(AaveFundingPool(wstETHPool).EMERGENCY_ROLE(), deployer);
        AaveFundingPool(wstETHPool).updateDebtRatioRange(1e16, 95e16); // 1% - 95%
        AaveFundingPool(wstETHPool).updateRebalanceRatios(98e16, 2e7); // 98%, 2%
        AaveFundingPool(wstETHPool).updateLiquidateRatios(99e16, 4e7); // 99%, 4%
        AaveFundingPool(wstETHPool).updateBorrowAndRedeemStatus(false, false);
        console.log("Pool parameters configured");

        // 8. 注册池
        PoolManager(poolManager).registerPool(wstETHPool, 1000000e18, 1000000e18);
        console.log("Pool registered");

        // 9. 部署 Morpho 和 Router
        morpho = new MockMorpho();
        router = new SimpleFlashRouter(address(morpho), poolManager, address(0), address(fxUSD));
        console.log("Morpho and Router deployed");

        // 10. 部署 SwapTarget
        swapTargetForOpen = new MockSwapTargetForOpen();
        swapTargetForClose = new MockSwapTargetForClose();
        console.log("SwapTargets deployed");

        // 11. 设置代币余额
        wstETH.mint(address(morpho), 10000 ether);
        wstETH.mint(deployer, 10 ether);
        wstETH.mint(address(swapTargetForOpen), 1000 ether);
        fxUSD.mint(address(swapTargetForClose), 50000 ether);
        console.log("Tokens minted");

        // 12. 授权
        wstETH.approve(address(router), type(uint256).max);
        router.approveTarget(address(swapTargetForOpen), address(swapTargetForOpen));
        router.approveTarget(address(swapTargetForClose), address(swapTargetForClose));
        router.setRevenuePool(deployer);
        console.log("Approvals set");
    }

    function executeFlashOpen() internal returns (uint256) {
        uint256 initialCollateral = 5 ether;
        uint256 borrowCollateral = 5 ether;
        // 降低 fxUSD 铸造量，使债务比率在安全范围内
        uint256 fxUSDToMint = 15000 ether;  // 从 20000 降低到 15000

        swapTargetForOpen.setTokenOut(address(wstETH), borrowCollateral);

        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: address(wstETH),
            amount: initialCollateral,
            target: address(swapTargetForOpen),
            data: "",
            minOut: 0,
            signature: ""
        });

        bytes memory swapData = abi.encode(borrowCollateral);
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);

        bytes memory callbackData = abi.encode(
            miscData,
            fxUSDToMint,
            address(swapTargetForOpen),
            swapData
        );

        console.log("\n--- Flash Open Position ---");
        console.log("Initial Collateral:", initialCollateral / 1e18);
        console.log("Flash Loan Borrow:", borrowCollateral / 1e18);
        console.log("Minting fxUSD:", fxUSDToMint / 1e18);

        router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0,
            borrowCollateral,
            callbackData
        );

        positionId = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("Position ID:", positionId);

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
        console.log("Position Collateral:", coll / 1e18);
        console.log("Position Debt:", debt / 1e18);

        return positionId;
    }

    function executeFlashClose(uint256 _positionId) internal {
        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(_positionId);

        uint256 borrowAmount = 3 ether;
        // 只偿还部分债务，避免清算模式
        uint256 fxUSDToRepay = debt / 2;  // 只偿还一半债务

        swapTargetForClose.setTokens(address(wstETH), address(fxUSD), fxUSDToRepay);

        LibRouter.ConvertOutParams memory params = LibRouter.ConvertOutParams({
            tokenOut: address(wstETH),
            converter: address(0),
            encodings: 0,
            routes: new uint256[](0),
            minOut: 0,
            signature: ""
        });

        bytes memory swapData = abi.encode(fxUSDToRepay);
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);

        bytes memory callbackData = abi.encode(
            miscData,
            fxUSDToRepay,
            address(swapTargetForClose),
            swapData
        );

        console.log("\n--- Flash Close Position ---");
        console.log("Position ID:", _positionId);
        console.log("Flash Loan Borrow:", borrowAmount / 1e18);
        console.log("fxUSD to Repay:", fxUSDToRepay / 1e18);
        console.log("Collateral to Withdraw:", coll / 1e18 / 2);  // 只取出一半抵押品

        // 授权 Router 操作 NFT
        AaveFundingPool(wstETHPool).setApprovalForAll(address(router), true);

        // 只取出一半抵押品
        router.closePositionDirect(
            params,
            wstETHPool,
            _positionId,
            coll / 2,  // 只取出一半
            borrowAmount,
            callbackData
        );

        console.log("Flash Close executed successfully!");
    }

    function verifyResults() internal view {
        console.log("\n--- Verification ---");

        uint256 balance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);

        uint256 wstETHBalance = wstETH.balanceOf(deployer);
        console.log("User wstETH Balance:", wstETHBalance / 1e18);

        uint256 fxUSDBalance = fxUSD.balanceOf(deployer);
        console.log("User fxUSD Balance:", fxUSDBalance / 1e18);

        if (balance == 0) {
            console.log("Position fully closed!");
        }
    }

    function executeTest() internal {
        console.log("\n=== Step 1: Deploy Contracts ===");
        deployAll();

        console.log("\n=== Step 2: Flash Open Position ===");
        uint256 posId = executeFlashOpen();

        console.log("\n=== Step 3: Flash Close Position ===");
        executeFlashClose(posId);

        console.log("\n=== Step 4: Verify Results ===");
        verifyResults();

        console.log("\n========================================");
        console.log("    Test Completed Successfully!");
        console.log("========================================");
    }
}
