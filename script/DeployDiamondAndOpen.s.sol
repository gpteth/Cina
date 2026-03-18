// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

// Diamond
import {Diamond, DiamondArgs} from "../contracts/common/EIP2535/Diamond.sol";
import {IDiamondCut} from "../contracts/common/EIP2535/interfaces/IDiamondCut.sol";
import {IDiamond} from "../contracts/common/EIP2535/interfaces/IDiamond.sol";
import {DiamondCutFacet} from "../contracts/common/EIP2535/facets/DiamondCutFacet.sol";
import {DiamondLoupeFacet} from "../contracts/common/EIP2535/facets/DiamondLoupeFacet.sol";
import {OwnershipFacet} from "../contracts/common/EIP2535/facets/OwnershipFacet.sol";

// Facets
import {PositionOperateFlashLoanFacetV2} from "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import {MorphoFlashLoanCallbackFacet} from "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import {RouterManagementFacet} from "../contracts/periphery/facets/RouterManagementFacet.sol";
import {LibRouter} from "../contracts/periphery/libraries/LibRouter.sol";

// Core interfaces
import {IPoolManager} from "../contracts/interfaces/IPoolManager.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/mocks/MockERC20.sol";

// Uniswap V4
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager as IUniswapV4PoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

// Reuse existing helpers
import {UniswapV4SingleHopSwapTarget, PoolSwapper} from "./FlashOpenMorphoDirect.s.sol";
import {LiquidityAdder} from "./UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title DeployDiamondAndOpen
 * @notice 部署真正的 EIP-2535 Diamond 代理到 Sepolia 并执行全套开仓
 * @dev 完整流程:
 *   1. 部署 Diamond + 5 个 Facets
 *   2. 配置 Router (approveTarget, revenuePool)
 *   3. 初始化 Uniswap V4 fxUSD/wstETH 池 + 添加流动性
 *   4. 通过 Diamond 执行 Morpho 闪电贷杠杆开仓
 *
 * 运行命令:
 *   forge script script/DeployDiamondAndOpen.s.sol \
 *     --rpc-url $SEPOLIA_RPC_URL --broadcast -vvvv \
 *     --tc DeployDiamondAndOpen
 */
contract DeployDiamondAndOpen is Script {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IUniswapV4PoolManager;

    // ==========================================
    // Sepolia 常量
    // ==========================================
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant UNISWAP_V4_PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    // fxUSD/wstETH 池价格参数
    // fxUSD (0x2f7A) < wstETH (0x4709), fxUSD 是 currency0
    // 3000 fxUSD = 1 wstETH
    uint160 constant FXUSD_WSTETH_SQRT_PRICE_X96 = 1446501726624926402955187851;
    uint24 constant FXUSD_WSTETH_FEE = 500;
    int24 constant FXUSD_WSTETH_TICK_SPACING = 10;

    // ==========================================
    // 从 sepolia-latest.json 加载的地址
    // ==========================================
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address deployer;

    // ==========================================
    // 部署的合约
    // ==========================================
    address public diamond;

    // Facets
    DiamondCutFacet public diamondCutFacet;
    DiamondLoupeFacet public diamondLoupeFacet;
    OwnershipFacet public ownershipFacet;
    PositionOperateFlashLoanFacetV2 public flashLoanFacet;
    MorphoFlashLoanCallbackFacet public callbackFacet;
    RouterManagementFacet public managementFacet;

    // Uniswap V4
    UniswapV4SingleHopSwapTarget public swapTarget;
    PoolKey public poolKey;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=============================================");
        console.log("  Deploy Diamond Router + Full Open Position");
        console.log("=============================================");
        console.log("Deployer:", deployer);
        console.log("Balance:", deployer.balance);

        _loadAddresses();

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: 部署 Diamond + Facets
        _deployDiamond();

        // Step 2: 构建 V4 PoolKey
        _buildPoolKey();

        // Step 3: 初始化 V4 池
        _initializePool();

        // Step 4: 添加流动性
        _addLiquidity();

        // Step 5: 再平衡池价格
        _rebalancePool();

        // Step 6: 部署 SwapTarget
        _deploySwapTarget();

        // Step 7: 配置 Diamond Router
        _configureRouter();

        // Step 8: 准备环境 (铸造代币)
        _prepareEnvironment();

        // Step 9: 执行全套开仓
        _executeFlashOpenSuite();

        vm.stopBroadcast();

        // 保存部署地址
        _saveDeploymentAddresses();
    }

    // ==========================================
    // 加载已部署的地址
    // ==========================================
    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");

        console.log("\nLoaded Addresses:");
        console.log("  Morpho Blue:", MORPHO);
        console.log("  Uniswap V4 PM:", UNISWAP_V4_PM);
        console.log("  FxProtocol PM:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  MockWstETH:", MOCK_WSTETH);
    }

    // ==========================================
    // Step 1: 部署 Diamond + Facets
    // ==========================================
    function _deployDiamond() internal {
        console.log("\n--- Step 1: Deploy Diamond + Facets ---");

        // 1a. 部署各个 Facet
        diamondCutFacet = new DiamondCutFacet();
        console.log("  DiamondCutFacet:", address(diamondCutFacet));

        diamondLoupeFacet = new DiamondLoupeFacet();
        console.log("  DiamondLoupeFacet:", address(diamondLoupeFacet));

        ownershipFacet = new OwnershipFacet();
        console.log("  OwnershipFacet:", address(ownershipFacet));

        flashLoanFacet = new PositionOperateFlashLoanFacetV2(
            MORPHO, poolManager, address(0), fxUSD
        );
        console.log("  FlashLoanFacetV2:", address(flashLoanFacet));

        callbackFacet = new MorphoFlashLoanCallbackFacet(MORPHO);
        console.log("  MorphoCallbackFacet:", address(callbackFacet));

        managementFacet = new RouterManagementFacet();
        console.log("  RouterManagementFacet:", address(managementFacet));

        // 1b. 构建 FacetCut 数组
        IDiamond.FacetCut[] memory cuts = new IDiamond.FacetCut[](5);

        // DiamondLoupeFacet
        bytes4[] memory loupeSelectors = new bytes4[](4);
        loupeSelectors[0] = DiamondLoupeFacet.facets.selector;
        loupeSelectors[1] = DiamondLoupeFacet.facetFunctionSelectors.selector;
        loupeSelectors[2] = DiamondLoupeFacet.facetAddresses.selector;
        loupeSelectors[3] = DiamondLoupeFacet.facetAddress.selector;
        cuts[0] = IDiamond.FacetCut({
            facetAddress: address(diamondLoupeFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: loupeSelectors
        });

        // OwnershipFacet
        bytes4[] memory ownerSelectors = new bytes4[](2);
        ownerSelectors[0] = OwnershipFacet.transferOwnership.selector;
        ownerSelectors[1] = OwnershipFacet.owner.selector;
        cuts[1] = IDiamond.FacetCut({
            facetAddress: address(ownershipFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: ownerSelectors
        });

        // PositionOperateFlashLoanFacetV2
        bytes4[] memory flashSelectors = new bytes4[](4);
        flashSelectors[0] = PositionOperateFlashLoanFacetV2.openOrAddPositionFlashLoanV2.selector;
        flashSelectors[1] = PositionOperateFlashLoanFacetV2.closeOrRemovePositionFlashLoanV2.selector;
        flashSelectors[2] = PositionOperateFlashLoanFacetV2.onOpenOrAddPositionFlashLoanV2.selector;
        flashSelectors[3] = PositionOperateFlashLoanFacetV2.onCloseOrRemovePositionFlashLoanV2.selector;
        cuts[2] = IDiamond.FacetCut({
            facetAddress: address(flashLoanFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: flashSelectors
        });

        // MorphoFlashLoanCallbackFacet
        bytes4[] memory callbackSelectors = new bytes4[](1);
        callbackSelectors[0] = MorphoFlashLoanCallbackFacet.onMorphoFlashLoan.selector;
        cuts[3] = IDiamond.FacetCut({
            facetAddress: address(callbackFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: callbackSelectors
        });

        // RouterManagementFacet
        bytes4[] memory mgmtSelectors = new bytes4[](7);
        mgmtSelectors[0] = RouterManagementFacet.getSpender.selector;
        mgmtSelectors[1] = RouterManagementFacet.getApprovedTargets.selector;
        mgmtSelectors[2] = RouterManagementFacet.getWhitelisted.selector;
        mgmtSelectors[3] = RouterManagementFacet.getRevenuePool.selector;
        mgmtSelectors[4] = RouterManagementFacet.approveTarget.selector;
        mgmtSelectors[5] = RouterManagementFacet.removeTarget.selector;
        mgmtSelectors[6] = RouterManagementFacet.updateRevenuePool.selector;
        cuts[4] = IDiamond.FacetCut({
            facetAddress: address(managementFacet),
            action: IDiamond.FacetCutAction.Add,
            functionSelectors: mgmtSelectors
        });

        // 1c. 部署 Diamond
        DiamondArgs memory args = DiamondArgs({
            owner: deployer,
            init: address(0),
            initCalldata: ""
        });

        diamond = address(new Diamond(cuts, args));
        console.log("\n  >>> Diamond deployed at:", diamond);
    }

    // ==========================================
    // Step 2: 构建 V4 PoolKey
    // ==========================================
    function _buildPoolKey() internal {
        console.log("\n--- Step 2: Build PoolKey ---");
        // fxUSD (0x2f7A) < wstETH (0x4709), fxUSD 是 currency0
        poolKey = PoolKey({
            currency0: Currency.wrap(fxUSD),
            currency1: Currency.wrap(MOCK_WSTETH),
            fee: FXUSD_WSTETH_FEE,
            tickSpacing: FXUSD_WSTETH_TICK_SPACING,
            hooks: IHooks(address(0))
        });
        console.log("  Pool: fxUSD/wstETH, fee=500, tickSpacing=10");
    }

    // ==========================================
    // Step 3: 初始化 V4 池
    // ==========================================
    function _initializePool() internal {
        console.log("\n--- Step 3: Initialize V4 Pool ---");

        IUniswapV4PoolManager v4PM = IUniswapV4PoolManager(UNISWAP_V4_PM);
        PoolId poolId = poolKey.toId();
        (uint160 sqrtPriceX96,,,) = v4PM.getSlot0(poolId);

        if (sqrtPriceX96 == 0) {
            int24 tick = UniswapV4PoolManager(UNISWAP_V4_PM).initialize(poolKey, FXUSD_WSTETH_SQRT_PRICE_X96);
            console.log("  Pool initialized at tick:", int256(tick));
        } else {
            console.log("  Pool already initialized, sqrtPriceX96:", sqrtPriceX96);
        }
    }

    // ==========================================
    // Step 4: 添加流动性
    // ==========================================
    function _addLiquidity() internal {
        console.log("\n--- Step 4: Add Liquidity ---");

        // 4a. 通过开仓获取 fxUSD
        console.log("  4a: Minting fxUSD via position...");
        MockERC20(MOCK_WSTETH).mint(deployer, 50 ether);
        MockERC20(MOCK_WSTETH).approve(poolManager, 50 ether);

        uint256 lpPositionId = IPoolManager(poolManager).operate(
            wstETHPool, 0, int256(50 ether), int256(100_000 ether)
        );
        console.log("  LP position ID:", lpPositionId);
        console.log("  fxUSD balance:", IERC20(fxUSD).balanceOf(deployer));

        // 4b. 准备 wstETH
        console.log("  4b: Minting wstETH for liquidity...");
        MockERC20(MOCK_WSTETH).mint(deployer, 30 ether);

        // 4c. 添加流动性
        console.log("  4c: Adding liquidity to pool...");
        LiquidityAdder liquidityAdder = new LiquidityAdder(UNISWAP_V4_PM);

        IERC20(fxUSD).approve(address(liquidityAdder), type(uint256).max);
        IERC20(MOCK_WSTETH).approve(address(liquidityAdder), type(uint256).max);

        try liquidityAdder.addLiquidity(
            poolKey,
            int24(-887270), int24(887270),
            1500000000000000000000, // 1.5e21
            fxUSD, MOCK_WSTETH,
            100_000 ether, 30 ether
        ) {
            console.log("  Liquidity added successfully");
        } catch {
            console.log("  Liquidity add failed (may already exist)");
        }
    }

    // ==========================================
    // Step 5: 再平衡池价格
    // ==========================================
    function _rebalancePool() internal {
        console.log("\n--- Step 5: Rebalance Pool ---");

        IUniswapV4PoolManager v4PM = IUniswapV4PoolManager(UNISWAP_V4_PM);
        PoolId poolId = poolKey.toId();
        (uint160 currentSqrtPriceX96,,,) = v4PM.getSlot0(poolId);

        console.log("  Current sqrtPriceX96:", currentSqrtPriceX96);
        console.log("  Target  sqrtPriceX96:", FXUSD_WSTETH_SQRT_PRICE_X96);

        if (currentSqrtPriceX96 >= FXUSD_WSTETH_SQRT_PRICE_X96 * 95 / 100) {
            console.log("  Price within tolerance, skip rebalance");
            return;
        }

        console.log("  Rebalancing...");
        PoolSwapper swapper = new PoolSwapper(UNISWAP_V4_PM);

        uint256 maxRebalanceAmount = 100 ether;
        MockERC20(MOCK_WSTETH).mint(deployer, maxRebalanceAmount);
        IERC20(MOCK_WSTETH).approve(address(swapper), maxRebalanceAmount);

        swapper.swap(
            poolKey,
            false, // wstETH -> fxUSD
            -int256(maxRebalanceAmount),
            FXUSD_WSTETH_SQRT_PRICE_X96,
            MOCK_WSTETH,
            fxUSD,
            maxRebalanceAmount
        );

        (currentSqrtPriceX96,,,) = v4PM.getSlot0(poolId);
        console.log("  Rebalanced sqrtPriceX96:", currentSqrtPriceX96);
    }

    // ==========================================
    // Step 6: 部署 SwapTarget
    // ==========================================
    function _deploySwapTarget() internal {
        console.log("\n--- Step 6: Deploy SwapTarget ---");
        swapTarget = new UniswapV4SingleHopSwapTarget(
            UNISWAP_V4_PM, fxUSD, MOCK_WSTETH, poolKey
        );
        console.log("  SwapTarget:", address(swapTarget));
    }

    // ==========================================
    // Step 7: 配置 Diamond Router
    // ==========================================
    function _configureRouter() internal {
        console.log("\n--- Step 7: Configure Diamond Router ---");

        RouterManagementFacet(diamond).approveTarget(
            address(swapTarget), address(swapTarget)
        );
        RouterManagementFacet(diamond).updateRevenuePool(deployer);

        // 验证
        address[] memory targets = RouterManagementFacet(diamond).getApprovedTargets();
        console.log("  Approved targets:", targets.length);
        console.log("  Revenue pool:", RouterManagementFacet(diamond).getRevenuePool());
        console.log("  Owner:", OwnershipFacet(diamond).owner());
    }

    // ==========================================
    // Step 8: 准备环境
    // ==========================================
    function _prepareEnvironment() internal {
        console.log("\n--- Step 8: Prepare Environment ---");

        // Morpho 需要 wstETH 用于闪电贷
        uint256 morphoBalance = IERC20(MOCK_WSTETH).balanceOf(MORPHO);
        if (morphoBalance < 100 ether) {
            MockERC20(MOCK_WSTETH).mint(MORPHO, 1000 ether);
            console.log("  Minted 1000 wstETH to Morpho");
        } else {
            console.log("  Morpho wstETH balance:", morphoBalance / 1e18, "ether");
        }

        // 用户需要初始抵押品
        MockERC20(MOCK_WSTETH).mint(deployer, 20 ether);
        IERC20(MOCK_WSTETH).approve(diamond, type(uint256).max);
        console.log("  Minted 20 wstETH, approved Diamond");
    }

    // ==========================================
    // Step 9: 全套开仓
    // ==========================================
    function _executeFlashOpenSuite() internal {
        console.log("\n=============================================");
        console.log("  Execute Full Open Position Suite");
        console.log("=============================================");

        // --- 开仓 1: 2x 杠杆 ---
        _flashOpen(
            "2x Leverage",
            1 ether,    // 初始抵押品
            1 ether,    // 闪电贷借入
            4200 ether  // fxUSD 铸造量 (70% debt ratio)
        );

        // --- 开仓 2: 3x 杠杆 ---
        _flashOpen(
            "3x Leverage",
            1 ether,
            2 ether,
            7500 ether  // 83% debt ratio
        );

        // --- 开仓 3: 小额开仓 ---
        _flashOpen(
            "Small (0.5 wstETH)",
            0.5 ether,
            0.5 ether,
            2100 ether  // 70% debt ratio
        );

        // --- 汇总 ---
        _printSummary();
    }

    function _flashOpen(
        string memory label,
        uint256 initialCollateral,
        uint256 flashLoanAmount,
        uint256 fxUSDToMint
    ) internal {
        uint256 totalColl = initialCollateral + flashLoanAmount;
        console.log("\n--- Open Position:", label, "---");
        console.log("  Initial:", initialCollateral / 1e18, "wstETH");
        console.log("  Flash:", flashLoanAmount / 1e18, "wstETH");
        console.log("  Total:", totalColl / 1e18, "wstETH");
        console.log("  fxUSD:", fxUSDToMint / 1e18);

        // 构建参数
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: MOCK_WSTETH,
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });

        bytes memory swapData = abi.encode(fxUSDToMint, flashLoanAmount);
        bytes32 miscData = bytes32(uint256(1e18) << 60); // maxDebtRatio = 100%
        bytes memory hookData = abi.encode(miscData, fxUSDToMint, address(swapTarget), swapData);

        // 通过 Diamond 执行
        try PositionOperateFlashLoanFacetV2(diamond).openOrAddPositionFlashLoanV2(
            params, wstETHPool, 0, flashLoanAmount, hookData
        ) {
            console.log("  >>> SUCCESS");
        } catch Error(string memory reason) {
            console.log("  >>> FAILED:", reason);
        } catch (bytes memory) {
            console.log("  >>> FAILED (low-level error)");
        }
    }

    function _printSummary() internal view {
        console.log("\n=============================================");
        console.log("  Deployment & Open Position Summary");
        console.log("=============================================");

        console.log("\n  Diamond Router:", diamond);
        console.log("  Facets:");
        console.log("    DiamondCutFacet:", address(diamondCutFacet));
        console.log("    DiamondLoupeFacet:", address(diamondLoupeFacet));
        console.log("    OwnershipFacet:", address(ownershipFacet));
        console.log("    FlashLoanFacetV2:", address(flashLoanFacet));
        console.log("    MorphoCallbackFacet:", address(callbackFacet));
        console.log("    RouterManagementFacet:", address(managementFacet));
        console.log("  SwapTarget:", address(swapTarget));

        // 查看用户仓位
        uint256 nftBalance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("\n  User Position NFTs:", nftBalance);

        // 遍历最近的仓位
        for (uint256 i = 1; i <= 100; i++) {
            try AaveFundingPool(wstETHPool).ownerOf(i) returns (address owner) {
                if (owner == deployer) {
                    (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(i);
                    if (coll > 0) {
                        uint256 debtRatio = debt * 100 / (coll * 3000);
                        console.log("  Position", i, ":");
                        console.log("    Collateral:", coll / 1e18, "wstETH");
                        console.log("    Debt:", debt / 1e18, "fxUSD");
                        console.log("    Debt Ratio:", debtRatio, "%");
                    }
                }
            } catch {
                break;
            }
        }

        console.log("\n  User Balances:");
        console.log("    wstETH:", IERC20(MOCK_WSTETH).balanceOf(deployer) / 1e18);
        console.log("    fxUSD:", IERC20(fxUSD).balanceOf(deployer) / 1e18);

        console.log("\n=============================================");
        console.log("  Diamond Deploy + Open Complete!");
        console.log("=============================================");
    }

    // ==========================================
    // 保存部署地址
    // ==========================================
    function _saveDeploymentAddresses() internal {
        // 读取现有部署文件
        string memory existingJson = vm.readFile("./deployments/sepolia-latest.json");

        // 更新带 Diamond 信息
        string memory json = "deployment";

        // 保留原有地址
        vm.serializeAddress(json, "PoolManager", poolManager);
        vm.serializeAddress(json, "FxUSD", fxUSD);
        vm.serializeAddress(json, "WstETHPool", wstETHPool);
        vm.serializeAddress(json, "MockWstETH", MOCK_WSTETH);

        // 尝试保留其他已有地址
        try vm.parseJsonAddress(existingJson, ".ProxyAdmin") returns (address addr) {
            vm.serializeAddress(json, "ProxyAdmin", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".EmptyContract") returns (address addr) {
            vm.serializeAddress(json, "EmptyContract", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".MockUSDC") returns (address addr) {
            vm.serializeAddress(json, "MockUSDC", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".MockUSDCOracle") returns (address addr) {
            vm.serializeAddress(json, "MockUSDCOracle", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".MockETHOracle") returns (address addr) {
            vm.serializeAddress(json, "MockETHOracle", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".FxUSDBasePool") returns (address addr) {
            vm.serializeAddress(json, "FxUSDBasePool", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".PegKeeper") returns (address addr) {
            vm.serializeAddress(json, "PegKeeper", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".ReservePool") returns (address addr) {
            vm.serializeAddress(json, "ReservePool", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".RevenuePool") returns (address addr) {
            vm.serializeAddress(json, "RevenuePool", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".WstETHPriceOracle") returns (address addr) {
            vm.serializeAddress(json, "WstETHPriceOracle", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".MockUniswapSwapTarget") returns (address addr) {
            vm.serializeAddress(json, "MockUniswapSwapTarget", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".WRMB") returns (address addr) {
            vm.serializeAddress(json, "WRMB", addr);
        } catch {}
        try vm.parseJsonAddress(existingJson, ".WRMBFlashLoanRouter") returns (address addr) {
            vm.serializeAddress(json, "WRMBFlashLoanRouter", addr);
        } catch {}

        // 新增 Diamond 地址
        vm.serializeAddress(json, "DiamondRouter", diamond);
        vm.serializeAddress(json, "DiamondCutFacet", address(diamondCutFacet));
        vm.serializeAddress(json, "DiamondLoupeFacet", address(diamondLoupeFacet));
        vm.serializeAddress(json, "OwnershipFacet", address(ownershipFacet));
        vm.serializeAddress(json, "FlashLoanFacetV2", address(flashLoanFacet));
        vm.serializeAddress(json, "MorphoCallbackFacet", address(callbackFacet));
        vm.serializeAddress(json, "RouterManagementFacet", address(managementFacet));
        string memory finalJson = vm.serializeAddress(json, "DiamondSwapTarget", address(swapTarget));

        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment addresses saved to: ./deployments/sepolia-latest.json");
    }
}
