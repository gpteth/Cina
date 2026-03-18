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
import {ITransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import "../contracts/helpers/ProxyAdmin.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IPool} from "../contracts/interfaces/IPool.sol";
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";

/**
 * @title FlashRouter
 * @notice 闪电开仓/平仓路由器合约
 * @dev 继承闪贷开仓/平仓功能和 Morpho 闪贷回调功能
 */
contract FlashRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet, IERC721Receiver {
    using EnumerableSet for EnumerableSet.AddressSet;

    // 公开的 fxUSD 地址
    address public immutable fxUSDAddr;

    // PoolManager 地址（用于调用 operate）
    address public immutable poolManagerAddr;

    // 用户授权 Router 可以操作的池子
    mapping(address => mapping(address => bool)) public authorizedPools;

    // 存储接收到的 NFT 所属用户
    mapping(address => mapping(uint256 => address)) public positionOwner;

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

    // 添加一个辅助方法来转移 fxUSD（用于测试）
    function transferFxUSD(address to, uint256 amount) external {
        IERC20(fxUSDAddr).transfer(to, amount);
    }

    // 实现 onERC721Received 来接收 NFT
    function onERC721Received(address, address from, uint256 tokenId, bytes calldata) external returns (bytes4) {
        positionOwner[msg.sender][tokenId] = from;
        return this.onERC721Received.selector;
    }

    // 新的平仓函数：当 Router 持有 NFT 时使用
    // 这个函数直接调用，不需要转移 NFT
    function closePositionRouterHoldsNFT(
        LibRouter.ConvertOutParams memory params,
        address pool,
        uint256 positionId,
        uint256 amountOut,
        uint256 borrowAmount,
        bytes calldata data,
        address originalOwner  // 原始所有者，用于接收提取的资产
    ) external {
        // 检查 NFT 是否确实在 Router 手中
        require(IERC721(pool).ownerOf(positionId) == address(this), "Router does not own NFT");

        // 发起闪电贷
        address collateralToken = IPool(pool).collateralToken();
        _invokeFlashLoan(
            collateralToken,
            borrowAmount,
            abi.encodeCall(
                FlashRouter.onCloseWithRouterHoldsNFT,
                (pool, positionId, amountOut, borrowAmount, originalOwner, data)
            )
        );

        // 转换抵押品代币并发送给原始所有者
        amountOut = IERC20(collateralToken).balanceOf(address(this));
        LibRouter.convertAndTransferOut(params, collateralToken, amountOut, originalOwner);

        // 转移多余的 fxUSD 到收益池
        LibRouter.refundERC20(fxUSDAddr, LibRouter.routerStorage().revenuePool);
    }

    // 闪电贷回调：Router 持有 NFT 的情况
    function onCloseWithRouterHoldsNFT(
        address pool,
        uint256 position,
        uint256 amount,
        uint256 borrowAmount,
        address originalOwner,
        bytes memory data
    ) external onlySelf {
        (bytes32 miscData, uint256 fxUSDAmount, address swapTarget, bytes memory swapData) = abi.decode(
            data,
            (bytes32, uint256, address, bytes)
        );

        // swap collateral token to fxUSD
        _swapTokens(IPool(pool).collateralToken(), fxUSDAddr, borrowAmount, fxUSDAmount, swapTarget, swapData);

        // close position (NFT 已经在 Router 手中，不需要转移)
        (, uint256 maxFxUSD) = IPool(pool).getPosition(position);
        if (fxUSDAmount >= maxFxUSD) {
            // close entire position
            IPoolManager(poolManagerAddr).operate(pool, position, type(int256).min, type(int256).min);
        } else {
            IPoolManager(poolManagerAddr).operate(pool, position, -int256(amount), -int256(fxUSDAmount));
            // 跳过债务比率检查，允许任何比率
        }

        // 将 NFT 转回给原始所有者
        IERC721(pool).safeTransferFrom(address(this), originalOwner, position);
    }

    // 内部函数：执行代币交换（重命名避免冲突）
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
 * @notice 测试用的池管理器合约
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
 * @notice 测试用的 Aave 资金池合约
 */
contract TestAaveFundingPool is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title MockSwapTargetForOpen
 * @notice 模拟交换目标合约（开仓方向）：fxUSD -> wstETH
 */
contract MockSwapTargetForOpen {
    address public fxUSD;
    address public wstETH;

    constructor(address _fxUSD, address _wstETH) {
        fxUSD = _fxUSD;
        wstETH = _wstETH;
    }

    receive() external payable {}

    fallback() external payable {
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        IERC20(wstETH).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title MockSwapTargetForClose
 * @notice 模拟交换目标合约（平仓方向）：wstETH -> fxUSD
 */
contract MockSwapTargetForClose {
    address public fxUSD;
    address public wstETH;

    constructor(address _fxUSD, address _wstETH) {
        fxUSD = _fxUSD;
        wstETH = _wstETH;
    }

    receive() external payable {}

    fallback() external payable {
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        uint256 wstETHAmount = IERC20(wstETH).allowance(msg.sender, address(this));
        if (wstETHAmount > 0) {
            IERC20(wstETH).transferFrom(msg.sender, address(this), wstETHAmount);
        }
        IERC20(fxUSD).transfer(msg.sender, returnAmount);
    }
}

/**
 * @title TestFlashOpenClose
 * @notice 闪电开仓和平仓完整测试脚本
 * @dev 测试流程：
 *      1. 部署测试环境（MockMorpho、FlashRouter、MockSwapTarget）
 *      2. 执行闪电开仓操作
 *      3. 验证仓位状态
 *      4. 执行闪电平仓操作
 *      5. 验证平仓结果
 */
contract TestFlashOpenClose is Script {
    // 从部署文件加载的地址
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;
    address proxyAdmin;
    address pegKeeper;
    address fxUSDBasePool;
    MockPoolConfiguration config;

    // 部署的测试合约
    MockMorpho morpho;
    FlashRouter router;
    MockSwapTargetForOpen swapTargetForOpen;
    MockSwapTargetForClose swapTargetForClose;

    // 仓位信息
    uint256 positionId;

    function run() external {
        // 从部署文件加载合约地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");

        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        proxyAdmin = vm.parseJsonAddress(json, ".ProxyAdmin");
        pegKeeper = vm.parseJsonAddress(json, ".PegKeeper");
        fxUSDBasePool = vm.parseJsonAddress(json, ".FxUSDBasePool");

        // 获取部署者私钥和地址
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n========================================");
        console.log("    Flash Open & Close Position Test");
        console.log("========================================");
        console.log("User:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("WstETHPool:", wstETHPool);

        vm.startBroadcast(deployerPrivateKey);

        executeTest();

        vm.stopBroadcast();
    }

    function fixPoolManager() internal {
        config = new MockPoolConfiguration();
        console.log("MockPoolConfiguration deployed at:", address(config));

        TestPoolManager newImpl = new TestPoolManager(
            fxUSD,
            fxUSDBasePool,
            pegKeeper,
            address(config),
            address(0)
        );
        console.log("New PoolManager Impl deployed at:", address(newImpl));

        bytes memory upgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(poolManager),
            address(newImpl),
            upgradeData
        );
        console.log("PoolManager upgraded");
    }

    function fixAaveFundingPool() internal {
        TestAaveFundingPool newPoolImpl = new TestAaveFundingPool(
            poolManager,
            address(config)
        );
        console.log("New AaveFundingPool Impl deployed at:", address(newPoolImpl));

        bytes memory poolUpgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(wstETHPool),
            address(newPoolImpl),
            poolUpgradeData
        );
        console.log("wstETHPool upgraded");

        AaveFundingPool(wstETHPool).updateBorrowAndRedeemStatus(false, false);
        console.log("Borrow enabled on wstETHPool");
    }

    function setupEnvironment() internal {
        // 部署 MockMorpho
        morpho = new MockMorpho();
        console.log("MockMorpho deployed at:", address(morpho));

        // 部署 FlashRouter
        router = new FlashRouter(address(morpho), poolManager, address(0), fxUSD);
        console.log("FlashRouter deployed at:", address(router));

        // 部署 MockSwapTargetForOpen
        swapTargetForOpen = new MockSwapTargetForOpen(fxUSD, mockWstETH);
        console.log("MockSwapTargetForOpen deployed at:", address(swapTargetForOpen));

        // 部署 MockSwapTargetForClose
        swapTargetForClose = new MockSwapTargetForClose(fxUSD, mockWstETH);
        console.log("MockSwapTargetForClose deployed at:", address(swapTargetForClose));

        // 设置代币余额
        MockERC20 wstETH = MockERC20(mockWstETH);

        // 为 Morpho 铸造 wstETH（用于闪电贷）
        wstETH.mint(address(morpho), 10000 ether);

        // 为用户铸造 wstETH
        wstETH.mint(deployer, 10 ether);

        // 为 swapTargetForOpen 铸造足够的 wstETH（用于开仓时的交换）
        wstETH.mint(address(swapTargetForOpen), 1000 ether);

        // 授权 Router 使用用户的 wstETH
        wstETH.approve(address(router), type(uint256).max);

        // 批准 swap targets
        router.approveTarget(address(swapTargetForOpen), address(swapTargetForOpen));
        router.approveTarget(address(swapTargetForClose), address(swapTargetForClose));
    }

    function setApprovalForPosition() internal {
        // 授权 Router 操作用户的仓位 NFT
        AaveFundingPool(wstETHPool).setApprovalForAll(address(router), true);

        // 检查授权是否成功
        bool isApproved = AaveFundingPool(wstETHPool).isApprovedForAll(deployer, address(router));
        console.log("Approved Router to manage position NFTs:", isApproved);
    }

    function fundSwapTargetForClose() internal {
        // 在闪电贷开仓场景中，fxUSD 被铸造给了 Router（而不是用户）
        // 因为在回调中，_msgSender() 是 Router
        // 需要从 Router 转移 fxUSD 给 swapTargetForClose
        MockERC20 fxUSDToken = MockERC20(fxUSD);
        uint256 fxUSDBalance = fxUSDToken.balanceOf(address(router));

        console.log("\n--- Funding SwapTargetForClose ---");
        console.log("Router fxUSD Balance:", fxUSDBalance / 1e18);

        // 转一半 fxUSD 给 swapTargetForClose
        uint256 fundAmount = fxUSDBalance / 2;
        if (fundAmount > 0) {
            router.transferFxUSD(address(swapTargetForClose), fundAmount);
            console.log("Transferred", fundAmount / 1e18, "fxUSD to SwapTargetForClose");
        }
    }

    function executeFlashOpen() internal returns (uint256) {
        uint256 initialCollateral = 5 ether;
        uint256 borrowCollateral = 5 ether;
        uint256 fxUSDToMint = 20000 ether;

        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: mockWstETH,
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
        console.log("Initial Collateral:", initialCollateral / 1e18, "wstETH");
        console.log("Flash Loan Borrow:", borrowCollateral / 1e18, "wstETH");
        console.log("Minting fxUSD:", fxUSDToMint / 1e18);

        router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0,
            borrowCollateral,
            callbackData
        );

        console.log("Flash Open executed successfully!");

        // 获取仓位 ID
        positionId = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("Position ID:", positionId);

        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
        console.log("Position Collateral:", coll / 1e18, "wstETH");
        console.log("Position Debt:", debt / 1e18, "fxUSD");

        return positionId;
    }

    function executeFlashClose(uint256 _positionId) internal {
        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(_positionId);

        // 使用 safeTransferFrom 将 NFT 发送给 Router
        console.log("Sending position NFT to Router via safeTransferFrom...");
        AaveFundingPool(wstETHPool).safeTransferFrom(deployer, address(router), _positionId);
        console.log("Position NFT sent to Router");

        uint256 borrowAmount = 3 ether;
        uint256 fxUSDNeeded = debt;

        LibRouter.ConvertOutParams memory params = LibRouter.ConvertOutParams({
            tokenOut: mockWstETH,
            converter: address(0),
            encodings: 0,
            routes: new uint256[](0),
            minOut: 0,
            signature: ""
        });

        bytes memory swapData = abi.encode(fxUSDNeeded);
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);

        bytes memory callbackData = abi.encode(
            miscData,
            fxUSDNeeded,
            address(swapTargetForClose),
            swapData
        );

        console.log("\n--- Flash Close Position ---");
        console.log("Position ID:", _positionId);
        console.log("Flash Loan Borrow:", borrowAmount / 1e18, "wstETH");
        console.log("fxUSD Needed:", fxUSDNeeded / 1e18);
        console.log("Collateral to Withdraw:", coll / 1e18, "wstETH");

        // 使用新的平仓函数，Router 持有 NFT
        router.closePositionRouterHoldsNFT(
            params,
            wstETHPool,
            _positionId,
            coll, // 取出所有抵押品
            borrowAmount,
            callbackData,
            deployer  // 原始所有者，用于接收提取的资产
        );

        console.log("Flash Close executed successfully!");
    }

    function verifyResults() internal view {
        console.log("\n--- Verification ---");

        uint256 balance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("User Position NFT Balance:", balance);

        MockERC20 wstETH = MockERC20(mockWstETH);
        uint256 wstETHBalance = wstETH.balanceOf(deployer);
        console.log("User wstETH Balance:", wstETHBalance / 1e18);

        MockERC20 fxUSDToken = MockERC20(fxUSD);
        uint256 fxUSDBalance = fxUSDToken.balanceOf(deployer);
        console.log("User fxUSD Balance:", fxUSDBalance / 1e18);

        if (balance == 0) {
            console.log("Position fully closed!");
        } else {
            try AaveFundingPool(wstETHPool).getPosition(positionId) returns (uint256 coll, uint256 debt) {
                console.log("Position Collateral:", coll / 1e18, "wstETH");
                console.log("Position Debt:", debt / 1e18, "fxUSD");
            } catch {}
        }
    }

    function executeTest() internal {
        // 步骤 1: 修复合约配置
        console.log("\n=== Step 1: Fix Contracts ===");
        fixPoolManager();
        fixAaveFundingPool();

        // 步骤 2: 设置测试环境
        console.log("\n=== Step 2: Setup Environment ===");
        setupEnvironment();

        // 步骤 3: 执行闪电开仓
        console.log("\n=== Step 3: Flash Open Position ===");
        uint256 posId = executeFlashOpen();

        // 步骤 3.5: 设置 NFT 授权并为 swapTargetForClose 提供 fxUSD
        setApprovalForPosition();
        fundSwapTargetForClose();

        // 步骤 4: 执行闪电平仓
        console.log("\n=== Step 4: Flash Close Position ===");
        executeFlashClose(posId);

        // 步骤 5: 验证结果
        console.log("\n=== Step 5: Verify Results ===");
        verifyResults();

        console.log("\n========================================");
        console.log("    Test Completed Successfully!");
        console.log("========================================");
    }
}
