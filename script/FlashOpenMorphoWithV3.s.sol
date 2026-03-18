// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/IPoolManager.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {MorphoFlashRouter} from "./FlashOpenWithMorpho.s.sol";

/// @notice Uniswap V3 SwapRouter02 接口 (Sepolia 部署的是 SwapRouter02, 无 deadline 字段)
interface IV3SwapRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    struct ExactInputParams {
        bytes path;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);
    function exactInput(ExactInputParams calldata params) external payable returns (uint256 amountOut);
}

/// @notice Uniswap V3 Pool 接口 (查询池信息)
interface IUniswapV3Pool {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function fee() external view returns (uint24);
    function slot0() external view returns (
        uint160 sqrtPriceX96,
        int24 tick,
        uint16 observationIndex,
        uint16 observationCardinality,
        uint16 observationCardinalityNext,
        uint8 feeProtocol,
        bool unlocked
    );
    function liquidity() external view returns (uint128);
}

/// @notice Uniswap V3 NonfungiblePositionManager 接口 (添加流动性)
interface INonfungiblePositionManager {
    struct MintParams {
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }

    function mint(MintParams calldata params) external payable returns (
        uint256 tokenId,
        uint128 liquidity,
        uint256 amount0,
        uint256 amount1
    );

    function createAndInitializePoolIfNecessary(
        address token0,
        address token1,
        uint24 fee,
        uint160 sqrtPriceX96
    ) external payable returns (address pool);
}

/// @notice Uniswap V3 Factory 接口
interface IUniswapV3Factory {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address pool);
}

/**
 * @title UniswapV3MultiHopSwapTarget
 * @notice Swap target compatible with PositionOperateFlashLoanFacetV2._swap()
 * @dev 使用 Uniswap V3 SwapRouter 执行两跳 swap: fxUSD -> USDT -> wstETH
 *
 * V3 池信息:
 *   - Pool1 (fxUSD/USDT): 0x10D3cA0A500383DC0f501Dd2Ec1893236d06Ccc9, fee=100
 *   - Pool2 (USDT/wstETH): 需要创建或使用已有池
 *
 * _swap() 流程:
 *   1. approve swapTarget 使用 fxUSD
 *   2. swapTarget.call(swapData)
 *   3. 检测 wstETH 余额变化
 *
 * 本合约收到 call 后:
 *   1. transferFrom 拉取 fxUSD
 *   2. 通过 V3 SwapRouter.exactInput() 执行两跳 swap
 *   3. 将 wstETH 转回 caller (MorphoFlashRouter)
 */
contract UniswapV3MultiHopSwapTarget {
    using SafeERC20 for IERC20;

    IV3SwapRouter public immutable swapRouter;
    address public immutable fxUSD;
    address public immutable usdt;
    address public immutable wstETH;
    uint24 public immutable pool1Fee; // fxUSD/USDT fee
    uint24 public immutable pool2Fee; // USDT/wstETH fee

    constructor(
        address _swapRouter,
        address _fxUSD,
        address _usdt,
        address _wstETH,
        uint24 _pool1Fee,
        uint24 _pool2Fee
    ) {
        swapRouter = IV3SwapRouter(_swapRouter);
        fxUSD = _fxUSD;
        usdt = _usdt;
        wstETH = _wstETH;
        pool1Fee = _pool1Fee;
        pool2Fee = _pool2Fee;
    }

    /**
     * @notice 回退函数，被 _swap() 通过 swapTarget.call(swapData) 调用
     * @dev swapData = abi.encode(fxUSDAmount, minWstETHOut)
     *      调用前 _swap() 已经 approve 本合约使用 fxUSD
     */
    fallback() external payable {
        (uint256 fxUSDAmount, uint256 minWstETHOut) = abi.decode(msg.data, (uint256, uint256));

        // 从 caller (MorphoFlashRouter) 拉取 fxUSD
        IERC20(fxUSD).safeTransferFrom(msg.sender, address(this), fxUSDAmount);

        console.log("  [V3SwapTarget] Pulled fxUSD:", fxUSDAmount);

        // Approve V3 SwapRouter 使用 fxUSD
        IERC20(fxUSD).forceApprove(address(swapRouter), fxUSDAmount);

        // 构建两跳路径: fxUSD --[pool1Fee]--> USDT --[pool2Fee]--> wstETH
        bytes memory path = abi.encodePacked(
            fxUSD,
            pool1Fee,
            usdt,
            pool2Fee,
            wstETH
        );

        IV3SwapRouter.ExactInputParams memory params = IV3SwapRouter.ExactInputParams({
            path: path,
            recipient: address(this),
            amountIn: fxUSDAmount,
            amountOutMinimum: minWstETHOut
        });

        uint256 amountOut = swapRouter.exactInput(params);

        console.log("  [V3SwapTarget] wstETH received:", amountOut);

        // 将 wstETH 转回 caller (MorphoFlashRouter)
        IERC20(wstETH).safeTransfer(msg.sender, amountOut);

        console.log("  [V3SwapTarget] Transferred wstETH to router:", amountOut);
    }

    receive() external payable {}
}

/**
 * @title FlashOpenMorphoWithV3
 * @notice 使用 Morpho Blue 闪电贷 + Uniswap V3 两跳 Swap 执行杠杆开仓
 * @dev 流程:
 *   1. 部署 MorphoFlashRouter
 *   2. 查询 V3 池信息, 确保 fxUSD/USDT 和 USDT/wstETH 池有流动性
 *   3. 部署 UniswapV3MultiHopSwapTarget
 *   4. 执行 Morpho 闪电贷开仓:
 *      - 用户提供 1 wstETH 初始抵押品
 *      - Morpho 闪电贷借入 2 wstETH
 *      - 总共 3 wstETH 存入 FxProtocol, 铸造 7500 fxUSD
 *      - fxUSD 通过 V3 两跳 swap: fxUSD -> USDT -> wstETH
 *      - 用 swap 得到的 wstETH 偿还 Morpho 闪电贷
 *
 * 运行命令:
 *   forge script script/FlashOpenMorphoWithV3.s.sol \
 *     --rpc-url $SEPOLIA_RPC_URL --broadcast -vvv \
 *     --tc FlashOpenMorphoWithV3
 */
contract FlashOpenMorphoWithV3 is Script {
    // ==========================================
    // 常量
    // ==========================================
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;

    // Uniswap V3 Sepolia 地址
    address constant V3_SWAP_ROUTER = 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E;
    address constant V3_POSITION_MANAGER = 0x1238536071E1c677A632429e3655c799b22cDA52;
    address constant V3_FACTORY = 0x0227628f3F023bb0B980b67D528571c95c6DaC1c;

    // V3 LP 池子 (fxUSD/USDT, fee=100)
    address constant V3_POOL_FXUSD_USDT = 0x10D3cA0A500383DC0f501Dd2Ec1893236d06Ccc9;
    uint24 constant FXUSD_USDT_FEE = 100; // 0.01%

    // USDT/wstETH 池参数
    uint24 constant USDT_WSTETH_FEE = 500; // 0.05%
    // 3000 USDT (6 decimals) = 1 wstETH (18 decimals)
    // price = wstETH/USDT = 1e18 / (3000 * 1e6) = 1e18 / 3e9 ≈ 3.33e8
    // USDT < wstETH, so price = token1/token0 = wstETH/USDT
    // sqrtPriceX96 = sqrt(3.33e8) * 2^96 = 18257.42 * 2^96
    // ≈ 1446501726624926402955187851362304
    uint160 constant USDT_WSTETH_SQRT_PRICE_X96 = 1446501726624926402955187851362304;

    // FxProtocol 地址 (从部署文件加载)
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address deployer;

    // 部署的合约
    MorphoFlashRouter router;
    UniswapV3MultiHopSwapTarget swapTarget;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=============================================");
        console.log("  Morpho Flash Loan + Uniswap V3 Multi-Hop");
        console.log("=============================================");
        console.log("User:", deployer);

        _loadAddresses();

        console.log("\nAddresses:");
        console.log("  Morpho Blue:", MORPHO);
        console.log("  V3 SwapRouter:", V3_SWAP_ROUTER);
        console.log("  V3 fxUSD/USDT Pool:", V3_POOL_FXUSD_USDT);
        console.log("  FxProtocol PM:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  USDT:", USDT);
        console.log("  MockWstETH:", MOCK_WSTETH);

        // 查询 V3 池信息
        _queryV3Pool(V3_POOL_FXUSD_USDT, "fxUSD/USDT");

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: 部署 MorphoFlashRouter
        _deployRouter();

        // Step 2: 确保 V3 池有流动性
        _ensureV3Liquidity();

        // Step 3: 部署 V3 SwapTarget
        _deploySwapTarget();

        // Step 4: 配置 Router
        _configureRouter();

        // Step 5: 准备环境 (Morpho + 用户)
        _prepareEnvironment();

        // Step 6: 执行闪电贷开仓
        _executeFlashOpen();

        vm.stopBroadcast();
    }

    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
    }

    function _queryV3Pool(address pool, string memory name) internal view {
        IUniswapV3Pool v3Pool = IUniswapV3Pool(pool);

        address token0 = v3Pool.token0();
        address token1 = v3Pool.token1();
        uint24 fee = v3Pool.fee();
        uint128 liq = v3Pool.liquidity();

        console.log("");
        console.log(string.concat("V3 Pool (", name, "):"));
        console.log("  token0:", token0);
        console.log("  token1:", token1);
        console.log("  fee:", uint256(fee));
        console.log("  liquidity:", uint256(liq));

        (uint160 sqrtPriceX96, int24 tick,,,,,) = v3Pool.slot0();
        console.log("  sqrtPriceX96:", uint256(sqrtPriceX96));
        console.log("  tick:", int256(tick));
    }

    function _deployRouter() internal {
        console.log("\n--- Step 1: Deploy MorphoFlashRouter ---");
        router = new MorphoFlashRouter(
            MORPHO,
            poolManager,
            address(0),
            fxUSD
        );
        console.log("  Router:", address(router));
    }

    function _ensureV3Liquidity() internal {
        console.log("\n--- Step 2: Ensure V3 Pool Liquidity ---");

        // 先获取 fxUSD (通过开仓铸造)
        _obtainFxUSD();

        // 2a. 确保 fxUSD/USDT 池有流动性
        _ensurePoolLiquidity(
            V3_POOL_FXUSD_USDT,
            "fxUSD/USDT",
            fxUSD,
            USDT,
            FXUSD_USDT_FEE,
            100_000 ether,   // 100k fxUSD
            100_000 * 1e6    // 100k USDT
        );

        // 2b. 确保 USDT/wstETH 池有流动性
        // 先检查是否存在
        address usdtWstETHPool = IUniswapV3Factory(V3_FACTORY).getPool(USDT, MOCK_WSTETH, USDT_WSTETH_FEE);
        console.log("  USDT/wstETH V3 pool:", usdtWstETHPool);

        if (usdtWstETHPool == address(0)) {
            // 需要创建并初始化
            console.log("  Creating USDT/wstETH V3 pool...");
            // token0 必须 < token1
            (address t0, address t1) = USDT < MOCK_WSTETH ? (USDT, MOCK_WSTETH) : (MOCK_WSTETH, USDT);
            usdtWstETHPool = INonfungiblePositionManager(V3_POSITION_MANAGER)
                .createAndInitializePoolIfNecessary(t0, t1, USDT_WSTETH_FEE, USDT_WSTETH_SQRT_PRICE_X96);
            console.log("  Created pool:", usdtWstETHPool);
        }

        _ensurePoolLiquidity(
            usdtWstETHPool,
            "USDT/wstETH",
            USDT < MOCK_WSTETH ? USDT : MOCK_WSTETH,
            USDT < MOCK_WSTETH ? MOCK_WSTETH : USDT,
            USDT_WSTETH_FEE,
            USDT < MOCK_WSTETH ? 300_000 * 1e6 : 100 ether,
            USDT < MOCK_WSTETH ? 100 ether : 300_000 * 1e6
        );
    }

    function _obtainFxUSD() internal {
        console.log("  Obtaining fxUSD via position opening...");
        MockERC20(MOCK_WSTETH).mint(deployer, 100 ether);
        MockERC20(MOCK_WSTETH).approve(poolManager, 100 ether);

        uint256 lpPositionId = IPoolManager(poolManager).operate(
            wstETHPool, 0, int256(100 ether), int256(166_000 ether)
        );
        console.log("  Position opened, ID:", lpPositionId);
        console.log("  fxUSD balance:", IERC20(fxUSD).balanceOf(deployer));
    }

    function _ensurePoolLiquidity(
        address pool,
        string memory name,
        address token0,
        address token1,
        uint24 fee,
        uint256 amount0,
        uint256 amount1
    ) internal {
        uint128 liq = IUniswapV3Pool(pool).liquidity();

        if (liq > 0) {
            console.log(string.concat("  ", name, " pool already has liquidity"));
            return;
        }

        console.log(string.concat("  Adding liquidity to ", name, " pool..."));

        // Mint 代币
        if (token0 == MOCK_WSTETH) MockERC20(MOCK_WSTETH).mint(deployer, amount0);
        if (token1 == MOCK_WSTETH) MockERC20(MOCK_WSTETH).mint(deployer, amount1);
        if (token0 == USDT || token1 == USDT) {
            uint256 usdtNeeded = token0 == USDT ? amount0 : amount1;
            uint256 usdtBalance = IERC20(USDT).balanceOf(deployer);
            if (usdtBalance < usdtNeeded) MockERC20(USDT).mint(deployer, usdtNeeded - usdtBalance);
        }

        // Approve
        IERC20(token0).approve(V3_POSITION_MANAGER, type(uint256).max);
        IERC20(token1).approve(V3_POSITION_MANAGER, type(uint256).max);

        {
            // tickSpacing for fee=100 is 1, for fee=500 is 10
            int24 tickSpacing = fee == 100 ? int24(1) : int24(10);

            INonfungiblePositionManager.MintParams memory mintParams = INonfungiblePositionManager.MintParams({
                token0: token0,
                token1: token1,
                fee: fee,
                tickLower: (-887272 / tickSpacing) * tickSpacing,
                tickUpper: (887272 / tickSpacing) * tickSpacing,
                amount0Desired: amount0,
                amount1Desired: amount1,
                amount0Min: 0,
                amount1Min: 0,
                recipient: deployer,
                deadline: block.timestamp + 3600
            });

            (uint256 tokenId, uint128 liquidity, uint256 amt0, uint256 amt1) =
                INonfungiblePositionManager(V3_POSITION_MANAGER).mint(mintParams);
            console.log(string.concat("  ", name, " LP NFT ID:"), tokenId);
            console.log("    Liquidity:", uint256(liquidity));
            console.log("    Amount0 used:", amt0);
            console.log("    Amount1 used:", amt1);
        }
    }

    function _deploySwapTarget() internal {
        console.log("\n--- Step 3: Deploy UniswapV3MultiHopSwapTarget ---");
        swapTarget = new UniswapV3MultiHopSwapTarget(
            V3_SWAP_ROUTER,
            fxUSD,
            USDT,
            MOCK_WSTETH,
            FXUSD_USDT_FEE,
            USDT_WSTETH_FEE
        );
        console.log("  SwapTarget:", address(swapTarget));
    }

    function _configureRouter() internal {
        console.log("\n--- Step 4: Configure Router ---");
        router.approveTarget(address(swapTarget), address(swapTarget));
        router.setRevenuePool(deployer);
        console.log("  SwapTarget approved, RevenuePool set to deployer");
    }

    function _prepareEnvironment() internal {
        console.log("\n--- Step 5: Prepare Environment ---");
        MockERC20 wstETH = MockERC20(MOCK_WSTETH);

        // Morpho 需要有 wstETH 用于闪电贷
        uint256 morphoBalance = wstETH.balanceOf(MORPHO);
        if (morphoBalance < 100 ether) {
            wstETH.mint(MORPHO, 1000 ether);
            console.log("  Minted 1000 wstETH to Morpho");
        } else {
            console.log("  Morpho wstETH balance:", morphoBalance / 1e18, "ether");
        }

        // 用户需要初始抵押品
        wstETH.mint(deployer, 10 ether);
        wstETH.approve(address(router), type(uint256).max);
        console.log("  Minted 10 wstETH to user, approved Router");
    }

    function _executeFlashOpen() internal {
        console.log("\n--- Step 6: Execute Flash Open Position ---");

        uint256 initialCollateral = 1 ether;
        uint256 flashLoanAmount = 2 ether;
        uint256 fxUSDToMint = 7500 ether;

        console.log("  Initial Collateral: 1 wstETH");
        console.log("  Flash Loan: 2 wstETH");
        console.log("  Total Collateral: 3 wstETH");
        console.log("  fxUSD to Mint: 7500");
        console.log("  Leverage: 3x");
        console.log("  Swap Path: fxUSD -> USDT -> wstETH (V3)");

        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: MOCK_WSTETH,
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });

        bytes memory swapData = abi.encode(fxUSDToMint, flashLoanAmount);

        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);

        bytes memory hookData = abi.encode(
            miscData,
            fxUSDToMint,
            address(swapTarget),
            swapData
        );

        console.log("\n  Executing Morpho flash loan...");
        console.log("    -> onMorphoFlashLoan()");
        console.log("      -> onOpenOrAddPositionFlashLoanV2()");
        console.log("        -> PoolManager.operate(+3 wstETH, +7500 fxUSD)");
        console.log("        -> _swap(fxUSD -> USDT -> wstETH via V3)");

        try router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0,
            flashLoanAmount,
            hookData
        ) {
            console.log("\n  Flash open position executed successfully!");
            _verifyPosition();
        } catch Error(string memory reason) {
            console.log("\n  Error:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("\n  Error (low-level):");
            console.logBytes(lowLevelData);
        }
    }

    function _verifyPosition() internal view {
        console.log("\n--- Verification ---");

        uint256 nftBalance = AaveFundingPool(wstETHPool).balanceOf(deployer);
        console.log("  User Position NFT Balance:", nftBalance);

        if (nftBalance > 0) {
            for (uint256 i = 60; i >= 1; i--) {
                try AaveFundingPool(wstETHPool).ownerOf(i) returns (address owner) {
                    if (owner == deployer) {
                        (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(i);
                        console.log("\n  Position Details:");
                        console.log("    Position ID:", i);
                        console.log("    Collateral:", coll / 1e18, "wstETH");
                        console.log("    Debt:", debt / 1e18, "fxUSD");

                        if (coll > 0) {
                            uint256 collValueUSD = coll * 3000;
                            uint256 debtRatio = debt * 1e18 / collValueUSD;
                            console.log("    Debt Ratio:", debtRatio * 100 / 1e18, "%");
                        }
                        break;
                    }
                } catch {
                    continue;
                }
            }
        }

        console.log("\n  User Balances:");
        console.log("    wstETH:", IERC20(MOCK_WSTETH).balanceOf(deployer) / 1e18, "ether");
        console.log("    fxUSD:", IERC20(fxUSD).balanceOf(deployer) / 1e18, "ether");
        console.log("    USDT:", IERC20(USDT).balanceOf(deployer) / 1e6, "USDT");

        console.log("\n=============================================");
        console.log("  Flash Open Complete (V3)!");
        console.log("=============================================");
    }
}
