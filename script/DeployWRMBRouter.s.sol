// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/periphery/swap/UniswapV3SwapRouter.sol";
import "../contracts/periphery/flashloan/SepoliaFlashLoanProvider.sol";
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title WRMBRouter
 * @notice WRMB 路由器合约，支持 WRMB 开仓/平仓
 * @dev 继承闪贷开仓功能和 Morpho 闪贷回调功能
 */
contract WRMBRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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
 * @title DeployWRMBRouter
 * @notice 部署 WRMB 路由器和相关合约到 Sepolia
 */
contract DeployWRMBRouter is Script {
    // Sepolia 地址常量
    address constant UNISWAP_V3_ROUTER_SEPOLIA = 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E;
    address constant WETH_SEPOLIA = 0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14;
    address constant MORPHO_SEPOLIA = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
    address constant USDT_SEPOLIA = 0x45Dd667b7C97F7c7B9135dA7f8674dF7d6662737;

    // 部署的合约地址
    address public wrmb;
    address public uniswapSwapRouter;
    address public flashLoanProvider;
    address public wrmbRouter;

    // 从部署文件加载的地址
    address public poolManager;
    address public fxUSD;
    address public wstETHPool;
    address public mockWstETH;
    address public revenuePool;

    function run() external {
        // 加载现有部署
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
        mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
        revenuePool = vm.parseJsonAddress(json, ".RevenuePool");

        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("\n=== Deploy WRMB Router to Sepolia ===");
        console.log("Deployer:", deployer);
        console.log("PoolManager:", poolManager);
        console.log("FxUSD:", fxUSD);

        vm.startBroadcast(deployerPrivateKey);

        // 1. 部署 WRMB 代币
        deployWRMB();

        // 2. 部署 Uniswap V3 Swap Router 适配器
        deployUniswapSwapRouter();

        // 3. 部署 Sepolia 闪电贷提供者
        deployFlashLoanProvider();

        // 4. 部署 WRMB Router
        deployWRMBRouter();

        // 5. 配置路由器
        configureRouter();

        // 6. 保存部署地址
        saveDeployment();

        vm.stopBroadcast();

        console.log("\n=== Deployment Complete ===");
    }

    function deployWRMB() internal {
        // 检查是否已部署
        try vm.parseJsonAddress(vm.readFile("./deployments/sepolia-latest.json"), ".WRMB") returns (address existing) {
            if (existing != address(0) && existing.code.length > 0) {
                wrmb = existing;
                console.log("Using existing WRMB:", wrmb);
                return;
            }
        } catch {}

        MockERC20 wrmbToken = new MockERC20("Wrapped RMB", "WRMB", 18);
        wrmb = address(wrmbToken);
        console.log("WRMB deployed at:", wrmb);

        // 铸造初始供应
        wrmbToken.mint(msg.sender, 10_000_000 ether);
        console.log("Minted 10M WRMB to deployer");
    }

    function deployUniswapSwapRouter() internal {
        // 检查 Uniswap V3 Router 是否存在
        if (UNISWAP_V3_ROUTER_SEPOLIA.code.length == 0) {
            console.log("Warning: Uniswap V3 Router not found on Sepolia");
            console.log("Using mock swap router instead");
        }

        UniswapV3SwapRouter router = new UniswapV3SwapRouter(
            UNISWAP_V3_ROUTER_SEPOLIA,
            WETH_SEPOLIA,
            wrmb,
            fxUSD,
            USDT_SEPOLIA
        );
        uniswapSwapRouter = address(router);
        console.log("UniswapV3SwapRouter deployed at:", uniswapSwapRouter);
    }

    function deployFlashLoanProvider() internal {
        SepoliaFlashLoanProvider provider = new SepoliaFlashLoanProvider();
        flashLoanProvider = address(provider);
        console.log("SepoliaFlashLoanProvider deployed at:", flashLoanProvider);
    }

    function deployWRMBRouter() internal {
        // 获取或部署 Morpho
        address morphoAddress = getOrDeployMorpho();

        WRMBRouter router = new WRMBRouter(
            morphoAddress,
            poolManager,
            address(0), // 无白名单限制
            fxUSD
        );
        wrmbRouter = address(router);
        console.log("WRMBRouter deployed at:", wrmbRouter);
    }

    function configureRouter() internal {
        WRMBRouter router = WRMBRouter(payable(wrmbRouter));

        // 设置收益池
        router.setRevenuePool(revenuePool);
        console.log("Revenue pool set");

        // 批准交换目标
        router.approveTarget(uniswapSwapRouter, uniswapSwapRouter);
        router.approveTarget(flashLoanProvider, flashLoanProvider);
        console.log("Approved targets");

        // 为 Morpho 准备流动性
        address morphoAddress = getOrDeployMorpho();
        uint256 morphoBalance = IERC20(mockWstETH).balanceOf(morphoAddress);
        if (morphoBalance < 100 ether) {
            MockERC20(mockWstETH).mint(morphoAddress, 10000 ether);
            console.log("Minted wstETH to Morpho for flash loans");
        }
    }

    function getOrDeployMorpho() internal returns (address) {
        if (MORPHO_SEPOLIA.code.length > 0) {
            console.log("Using real Morpho at:", MORPHO_SEPOLIA);
            return MORPHO_SEPOLIA;
        }

        // 部署 MockMorpho
        MockMorpho mockMorpho = new MockMorpho();
        address morphoAddress = address(mockMorpho);
        console.log("MockMorpho deployed at:", morphoAddress);
        return morphoAddress;
    }

    function saveDeployment() internal {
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
        vm.serializeAddress(json, "UniswapV3SwapRouter", uniswapSwapRouter);
        vm.serializeAddress(json, "SepoliaFlashLoanProvider", flashLoanProvider);
        string memory finalJson = vm.serializeAddress(json, "WRMBRouter", wrmbRouter);

        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment saved to: ./deployments/sepolia-latest.json");
    }
}
