// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/core/PoolManager.sol";
import "../contracts/core/FxUSDRegeneracy.sol";
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/interfaces/ILongPool.sol";
import "../contracts/interfaces/ILongPoolManager.sol";
import "../contracts/interfaces/IPoolConfiguration.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockERC20.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Enumerable} from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Enumerable.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/**
 * @title SimpleFlashRouter
 * @notice 简化的闪电开仓路由器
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

    function setRevenuePool(address revenuePool) external {
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.revenuePool = revenuePool;
    }
}

/**
 * @title MockSwapTarget
 * @notice 模拟交换目标，用于测试
 */
contract MockSwapTarget {
    address public collateralToken;
    uint256 public amountOut;

    constructor() {}

    receive() external payable {}

    function setup(address _collateralToken, uint256 _amountOut) external {
        collateralToken = _collateralToken;
        amountOut = _amountOut;
    }

    function mint(address token, uint256 amount) external {
        MockERC20(token).mint(address(this), amount);
    }

    fallback() external payable {
        if (amountOut > 0 && collateralToken != address(0)) {
            IERC20(collateralToken).transfer(msg.sender, amountOut);
        }
    }
}

/**
 * @title TestFlashOpenWithTokens
 * @notice 使用闪电贷开仓测试
 * @dev 运行命令: forge script script/TestFlashOpenWithTokens.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast -vvv
 */
contract TestFlashOpenWithTokens is Script {
    // 代币地址
    address constant WRMB = 0x795751385C9aB8F832fdA7f69A83e3804eE1d7F3;
    address constant USDT = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;
    address constant CINA = 0xAD87E2353a23fefC6156aA9FC1d1C4258e00E193;
    address constant WBTC = 0x29f2D40B0605204364af54EC677bD022dA425d03;
    address constant WSTETH = 0x4709649873e9EE62B3330cFb35F35c1EB5051B08;

    function run() external {
        // 加载部署地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");

        address poolManager = vm.parseJsonAddress(json, ".PoolManager");
        address fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        address wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");

        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("\n===========================================");
        console.log("      Test Flash Open Position");
        console.log("===========================================");
        console.log("User:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("FxUSD:", fxUSD);
        console.log("WstETH Pool:", wstETHPool);
        console.log("\n");

        vm.startBroadcast(deployerPrivateKey);

        // 部署 MockMorpho 和 Router
        console.log("Deploying MockMorpho and Router...");
        MockMorpho morpho = new MockMorpho();
        SimpleFlashRouter router = new SimpleFlashRouter(
            address(morpho),
            poolManager,
            address(0), // whitelist
            fxUSD
        );
        console.log("MockMorpho deployed:", address(morpho));
        console.log("Router deployed:", address(router));

        // 部署 MockSwapTarget
        MockSwapTarget swapTarget = new MockSwapTarget();
        address collateralToken = ILongPool(wstETHPool).collateralToken();
        swapTarget.setup(collateralToken, 5e18); // 可以输出 5 个抵押品
        console.log("SwapTarget deployed:", address(swapTarget));

        // 给 SwapTarget 铸造代币（如果是 MockERC20）
        try MockERC20(collateralToken).mint(address(swapTarget), 1000e18) {
            console.log("Minted tokens to SwapTarget");
        } catch {
            console.log("Note: Collateral token does not support minting");
        }

        // 给 Morpho 铸造抵押品（用于闪电贷）
        try MockERC20(collateralToken).mint(address(morpho), 10000e18) {
            console.log("Minted tokens to Morpho for flash loan");
        } catch {
            console.log("Note: Could not mint tokens to Morpho");
        }

        // 设置授权
        router.approveTarget(address(swapTarget), address(swapTarget));
        router.setRevenuePool(deployer);
        console.log("Router approvals set");

        // 准备开仓参数
        uint256 initialCollateral = 1e18; // 1 个初始抵押品
        uint256 borrowCollateral = 5e18; // 通过闪电贷借 5 个抵押品
        uint256 fxUSDToMint = 10000e18; // 铸造 10000 fxUSD

        // 设置 SwapTarget 输出量
        swapTarget.setup(collateralToken, borrowCollateral);

        // 授权 Router 使用代币
        IERC20(collateralToken).approve(address(router), type(uint256).max);
        console.log("Approved collateral to Router");

        // 准备转换参数
        LibRouter.ConvertInParams memory convertParams = LibRouter.ConvertInParams({
            tokenIn: collateralToken,
            amount: initialCollateral,
            target: address(swapTarget),
            data: "",
            minOut: 0,
            signature: ""
        });

        // 准备回调数据
        bytes memory swapData = abi.encode(borrowCollateral);
        uint256 maxRatio = 1e18;
        bytes32 miscData = bytes32(maxRatio << 60);

        bytes memory callbackData = abi.encode(
            miscData,
            fxUSDToMint,
            address(swapTarget),
            swapData
        );

        console.log("\n===========================================");
        console.log("      Opening Position with Flash Loan");
        console.log("===========================================");
        console.log("Initial Collateral:", initialCollateral / 1e18);
        console.log("Flash Loan Borrow:", borrowCollateral / 1e18);
        console.log("Minting fxUSD:", fxUSDToMint / 1e18);
        console.log("\n");

        // 执行闪电开仓
        try router.openOrAddPositionFlashLoanV2(
            convertParams,
            wstETHPool,
            0, // 新仓位
            borrowCollateral,
            callbackData
        ) {
            console.log("Flash open position executed successfully!");
        } catch Error(string memory reason) {
            console.log("Error:", reason);
        } catch {
            console.log("Error: Unknown error");
        }

        // 查询仓位
        uint256 positionCount = IERC721(wstETHPool).balanceOf(deployer);
        console.log("\nUser position count:", positionCount);

        if (positionCount > 0) {
            uint256 positionId = IERC721Enumerable(wstETHPool).tokenOfOwnerByIndex(deployer, positionCount - 1);
            console.log("Position ID:", positionId);

            (uint256 colls, uint256 debts) = ILongPool(wstETHPool).getPosition(positionId);
            console.log("Position collateral:", colls / 1e18);
            console.log("Position debt:", debts / 1e18);
        }

        vm.stopBroadcast();

        // 打印最终余额
        console.log("\n===========================================");
        console.log("           Final Balances");
        console.log("===========================================");
        printTokenBalance(WRMB, deployer, "WRMB");
        printTokenBalance(USDT, deployer, "USDT");
        printTokenBalance(CINA, deployer, "CINA");
        printTokenBalance(WBTC, deployer, "WBTC");
        printTokenBalance(WSTETH, deployer, "WSTETH");
        printTokenBalance(fxUSD, deployer, "FxUSD");
        console.log("\n");

        console.log("===========================================");
        console.log("        Test Completed!");
        console.log("===========================================");
    }

    function printTokenBalance(address token, address account, string memory symbol) internal view {
        uint256 balance = IERC20(token).balanceOf(account);
        uint8 decimals = IERC20Metadata(token).decimals();

        uint256 whole = balance / (10 ** decimals);
        uint256 fraction = balance % (10 ** decimals);

        console.log(symbol, "Balance:");
        console.log("  Raw:", balance);
        console.log("  Formatted:", whole);
    }
}
