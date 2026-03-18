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
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {MorphoFlashRouter} from "./FlashOpenWithMorpho.s.sol";

/**
 * @title FlashOpenMorphoWithExistingLiquidity
 * @notice 使用 Morpho Blue 闪电贷 + 已部署的 SwapTarget (含流动性) 执行杠杆开仓
 * @dev 流程:
 *   1. 部署 MorphoFlashRouter
 *   2. 配置已部署的 SwapTarget (0x5217ACf5A7F1f4AdD36Ec3f4758c72D3CecF10FA)
 *   3. 准备环境 (确保 Morpho 有足够 wstETH, 用户有初始抵押品)
 *   4. 执行 Morpho 闪电贷开仓:
 *      - 用户提供 1 wstETH 初始抵押品
 *      - Morpho 闪电贷借入 2 wstETH
 *      - 总共 3 wstETH 存入 FxProtocol, 铸造 fxUSD
 *      - fxUSD 通过 SwapTarget 兑换 wstETH
 *      - 用 swap 得到的 wstETH 偿还 Morpho 闪电贷
 *
 * 运行命令:
 *   forge script script/FlashOpenMorphoWithExistingLiquidity.s.sol \
 *     --rpc-url $SEPOLIA_RPC_URL --broadcast -vvv \
 *     --tc FlashOpenMorphoWithExistingLiquidity
 */
contract FlashOpenMorphoWithExistingLiquidity is Script {
    // ==========================================
    // 常量
    // ==========================================
    address constant MORPHO = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant MOCK_WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;
    
    address constant SWAP_TARGET = 0x5217ACf5A7F1f4AdD36Ec3f4758c72D3CecF10FA;

    // FxProtocol 地址 (从部署文件加载)
    address poolManager;
    address fxUSD;
    address wstETHPool;
    address deployer;

    // 部署的合约
    MorphoFlashRouter router;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        deployer = vm.addr(deployerPrivateKey);

        console.log("\n=============================================");
        console.log("  Morpho Flash Loan + Existing Liquidity");
        console.log("=============================================");
        console.log("User:", deployer);

        _loadAddresses();

        console.log("\nAddresses:");
        console.log("  Morpho Blue:", MORPHO);
        console.log("  FxProtocol PM:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  WstETH Pool:", wstETHPool);
        console.log("  MockWstETH:", MOCK_WSTETH);
        console.log("  SwapTarget:", SWAP_TARGET);

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: 部署 MorphoFlashRouter
        _deployRouter();

        // Step 2: 配置 Router (使用已部署的 SwapTarget)
        _configureRouter();

        // Step 3: 准备环境 (Morpho + 用户)
        _prepareEnvironment();

        // Step 4: 执行闪电贷开仓
        _executeFlashOpen();

        vm.stopBroadcast();
    }

    function _loadAddresses() internal {
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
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

    function _configureRouter() internal {
        console.log("\n--- Step 2: Configure Router ---");
        router.approveTarget(SWAP_TARGET, SWAP_TARGET);
        router.setRevenuePool(deployer);
        console.log("  SwapTarget approved:", SWAP_TARGET);
        console.log("  RevenuePool set to deployer");
    }

    function _prepareEnvironment() internal {
        console.log("\n--- Step 3: Prepare Environment ---");
        MockERC20 wstETH = MockERC20(MOCK_WSTETH);

        // Morpho 需要有 wstETH 用于闪电贷
        uint256 morphoBalance = wstETH.balanceOf(MORPHO);
        console.log("  Morpho wstETH balance:", morphoBalance / 1e18, "ether");
        if (morphoBalance < 100 ether) {
            wstETH.mint(MORPHO, 1000 ether);
            console.log("  Minted 1000 wstETH to Morpho");
        }

        // 用户需要初始抵押品
        wstETH.mint(deployer, 10 ether);
        wstETH.approve(address(router), type(uint256).max);
        console.log("  Minted 10 wstETH to user, approved Router");

        // 显示用户当前余额
        console.log("  User wstETH:", wstETH.balanceOf(deployer) / 1e18, "ether");
        console.log("  User fxUSD:", IERC20(fxUSD).balanceOf(deployer) / 1e18, "ether");
    }

    function _executeFlashOpen() internal {
        console.log("\n--- Step 4: Execute Flash Open Position ---");

        // ========================================
        // 开仓参数
        // ========================================
        uint256 initialCollateral = 1 ether;    // 用户提供 1 wstETH
        uint256 flashLoanAmount = 2 ether;      // Morpho 闪电贷 2 wstETH
        uint256 fxUSDToMint = 7500 ether;       // 铸造 7500 fxUSD (~83% debt ratio)

        console.log("  Initial Collateral: 1 wstETH");
        console.log("  Flash Loan: 2 wstETH");
        console.log("  Total Collateral: 3 wstETH");
        console.log("  fxUSD to Mint: 7500");
        console.log("  Leverage: 3x");

        // ConvertInParams: wstETH 作为输入代币 (用户提供的初始抵押品)
        LibRouter.ConvertInParams memory params = LibRouter.ConvertInParams({
            tokenIn: MOCK_WSTETH,
            amount: initialCollateral,
            target: SWAP_TARGET,
            data: "",
            minOut: 0,
            signature: ""
        });

        // swapData: 编码 fxUSD 数量和最小 wstETH 输出
        // _swap() 调用: swapTarget.call(swapData)
        // fallback 解码: (uint256 fxUSDAmount, uint256 minWstETHOut)
        bytes memory swapData = abi.encode(fxUSDToMint, flashLoanAmount);

        // miscData: 债务比率范围 (宽松)
        uint256 maxRatio = 1e18; // 100%
        bytes32 miscData = bytes32(maxRatio << 60);

        // hookData: 传递给 onOpenOrAddPositionFlashLoanV2
        bytes memory hookData = abi.encode(
            miscData,
            fxUSDToMint,
            SWAP_TARGET,
            swapData
        );

        console.log("\n  Executing Morpho flash loan...");
        console.log("    -> onMorphoFlashLoan()");
        console.log("      -> onOpenOrAddPositionFlashLoanV2()");
        console.log("        -> PoolManager.operate(+3 wstETH, +7500 fxUSD)");
        console.log("        -> _swap(fxUSD -> wstETH via existing SwapTarget)");

        try router.openOrAddPositionFlashLoanV2(
            params,
            wstETHPool,
            0,               // positionId = 0: 新仓位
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
            for (uint256 i = 50; i >= 1; i--) {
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

        console.log("\n=============================================");
        console.log("  Flash Open Complete!");
        console.log("=============================================");
    }
}
