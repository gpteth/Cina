// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../contracts/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolManager as UniswapV4PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";

// 复用已有的 Router 和 LiquidityAdder 合约
import {UniswapV4FlashOpenWithSwapRouter, LiquidityAdder} from "./UniswapV4FlashOpenWithSwap.s.sol";

/**
 * @title FlashOpenWithUniV4
 * @notice 使用已部署的 Uniswap V4 PoolManager 执行闪电贷开仓
 * @dev 在已有 V4 PM 上初始化 fxUSD/MockWstETH 池子、添加流动性，然后执行闪电贷开仓
 *
 * 运行命令:
 *   forge script script/FlashOpenWithUniV4.s.sol --rpc-url sepolia --broadcast -vvv --tc FlashOpenWithUniV4
 */
contract FlashOpenWithUniV4 is Script {
    // Uniswap V4 PoolManager (已部署在 Sepolia)
    address constant UNISWAP_V4_PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;

    // FxProtocol 合约地址（从 deployments 加载）
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address mockWstETH;
    address deployer;

    // 部署的合约
    UniswapV4FlashOpenWithSwapRouter internal router;
    PoolKey internal swapPoolKey;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n===========================================");
        console.log("  Flash Open with Existing Uniswap V4 PM");
        console.log("===========================================");
        console.log("User:", deployer);

        // 1. 加载合约地址
        _loadAddresses();

        console.log("\nContract Addresses:");
        console.log("  FxProtocol PoolManager:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  MockWstETH:", mockWstETH);
        console.log("  Uniswap V4 PoolManager:", UNISWAP_V4_PM);

        vm.startBroadcast(deployerPrivateKey);

        // 2. 部署 Router
        _deployRouter();

        // 3. 构建 PoolKey & 初始化池子
        _buildPoolKey();
        _initializePool();

        // 4. 添加流动性
        _addLiquidity();

        // 5. 执行闪电贷开仓
        _executeOpenPosition();

        vm.stopBroadcast();
    }

    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
    }

    function _deployRouter() internal {
        console.log("\n--- Step 1: Deploy Router ---");
        router = new UniswapV4FlashOpenWithSwapRouter(
            poolManager,
            fxUSD,
            UNISWAP_V4_PM
        );
        console.log("  Router deployed:", address(router));
    }

    function _buildPoolKey() internal {
        console.log("\n--- Step 2: Build PoolKey ---");

        // currency0 必须 < currency1（按地址排序）
        Currency currency0;
        Currency currency1;
        if (fxUSD < mockWstETH) {
            currency0 = Currency.wrap(fxUSD);
            currency1 = Currency.wrap(mockWstETH);
        } else {
            currency0 = Currency.wrap(mockWstETH);
            currency1 = Currency.wrap(fxUSD);
        }

        swapPoolKey = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(0))
        });

        console.log("  PoolKey built");
        console.log("    currency0:", Currency.unwrap(currency0));
        console.log("    currency1:", Currency.unwrap(currency1));
        console.log("    fee: 3000, tickSpacing: 60");
    }

    function _initializePool() internal {
        console.log("\n--- Step 3: Initialize Pool ---");

        UniswapV4PoolManager uniV4PM = UniswapV4PoolManager(UNISWAP_V4_PM);

        // 1:1 初始价格
        uint160 initialSqrtPriceX96 = 79228162514264337593543950336;

        try uniV4PM.initialize(swapPoolKey, initialSqrtPriceX96) returns (int24 tick) {
            console.log("  Pool initialized at tick:", int256(tick));
        } catch {
            console.log("  Pool already initialized (skipping)");
        }
    }

    function _addLiquidity() internal {
        console.log("\n--- Step 4: Add Liquidity ---");

        MockERC20 wstETH = MockERC20(mockWstETH);

        // 4a. 先通过 FxProtocol 开仓来获取 fxUSD（fxUSD 只能由 PoolManager 铸造）
        console.log("  4a: Open position to obtain fxUSD for liquidity...");

        uint256 collForLiquidity = 100 ether;
        uint256 fxUSDForLiquidity = 166000 ether; // ~55% debt ratio (166k / 300k)

        wstETH.mint(deployer, collForLiquidity);
        wstETH.approve(poolManager, collForLiquidity);

        uint256 lpPositionId = IPoolManager(poolManager).operate(
            wstETHPool,
            0,
            int256(collForLiquidity),
            int256(fxUSDForLiquidity)
        );
        console.log("  Liquidity position opened, ID:", lpPositionId);
        console.log("  fxUSD balance:", IERC20(fxUSD).balanceOf(deployer));

        // 4b. 准备 MockWstETH 用于流动性
        uint256 wstETHForLiquidity = 100 ether;
        wstETH.mint(deployer, wstETHForLiquidity);

        // 4c. 部署 LiquidityAdder 并添加流动性
        LiquidityAdder liquidityAdder = new LiquidityAdder(UNISWAP_V4_PM);
        console.log("  LiquidityAdder deployed:", address(liquidityAdder));

        // fxUSD (0x2f7A) < mockWstETH (0x4709)，所以 currency0=fxUSD, currency1=mockWstETH
        uint256 liquidityAmount0 = fxUSD < mockWstETH ? fxUSDForLiquidity : wstETHForLiquidity;
        uint256 liquidityAmount1 = fxUSD < mockWstETH ? wstETHForLiquidity : fxUSDForLiquidity;

        IERC20(fxUSD).approve(address(liquidityAdder), type(uint256).max);
        wstETH.approve(address(liquidityAdder), type(uint256).max);

        int24 tickLower = -887220;
        int24 tickUpper = 887220;
        int256 liquidityDelta = 1000000000000000;

        try liquidityAdder.addLiquidity(
            swapPoolKey,
            tickLower,
            tickUpper,
            liquidityDelta,
            Currency.unwrap(swapPoolKey.currency0),
            Currency.unwrap(swapPoolKey.currency1),
            liquidityAmount0,
            liquidityAmount1
        ) returns (BalanceDelta delta) {
            console.log("  Liquidity added successfully");
            console.log("    delta0:", int256(delta.amount0()));
            console.log("    delta1:", int256(delta.amount1()));
        } catch Error(string memory reason) {
            console.log("  Failed to add liquidity:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("  Failed to add liquidity (low-level):");
            console.logBytes(lowLevelData);
        }
    }

    function _executeOpenPosition() internal {
        MockERC20 wstETH = MockERC20(mockWstETH);
        MockERC20 fxUSDToken = MockERC20(fxUSD);

        uint256 initialCollateral = 1 ether;
        uint256 flashLoanAmount = 5 ether;
        uint256 fxUSDToMint = 10000 ether;

        console.log("\n--- Step 5: Prepare Parameters ---");
        console.log("  Initial Collateral:", initialCollateral);
        console.log("  Flash Loan Amount:", flashLoanAmount);
        console.log("  FxUSD to Mint:", fxUSDToMint);

        // Mint MockWstETH 给用户作为初始抵押品（多 mint 一些以防需要额外还款）
        console.log("\n--- Step 6: Mint Initial Collateral ---");
        wstETH.mint(deployer, initialCollateral + 10 ether);
        wstETH.approve(address(router), type(uint256).max);
        console.log("  Minted and approved collateral");

        // 执行闪电贷开仓
        console.log("\n--- Step 7: Execute Flash Open Position ---");

        try router.flashOpenPosition(
            wstETHPool,
            mockWstETH,
            initialCollateral,
            flashLoanAmount,
            fxUSDToMint,
            swapPoolKey,
            0 // minSwapOutput（测试用）
        ) returns (uint256 positionId) {
            console.log("\n===========================================");
            console.log("          Position Opened!");
            console.log("===========================================");
            console.log("  Position ID:", positionId);

            uint256 nftBalance = AaveFundingPool(wstETHPool).balanceOf(deployer);
            console.log("  User NFT Balance:", nftBalance);

            if (nftBalance > 0) {
                (uint256 coll, uint256 debt) = AaveFundingPool(wstETHPool).getPosition(positionId);
                console.log("  Position Collateral:", coll);
                console.log("  Position Debt:", debt);
            }

            console.log("  User wstETH Balance:", wstETH.balanceOf(deployer));
            console.log("  User fxUSD Balance:", fxUSDToken.balanceOf(deployer));
        } catch Error(string memory reason) {
            console.log("  Error:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("  Error (low-level):");
            console.logBytes(lowLevelData);
        }
    }
}
