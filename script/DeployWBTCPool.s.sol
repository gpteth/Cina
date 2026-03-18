// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Script.sol";
import "forge-std/console.sol";

// Helper contracts
import "../contracts/helpers/ProxyAdmin.sol";
import "../contracts/helpers/TransparentUpgradeableProxyV4.sol";

// Mock contracts
import "../contracts/mocks/MockERC20.sol";
import "../contracts/mocks/MockMorpho.sol";
import "../contracts/mocks/MockPoolConfiguration.sol";

// Core contracts
import "../contracts/core/pool/AaveFundingPool.sol";
import "../contracts/core/PoolManager.sol";

// Periphery contracts
import "../contracts/periphery/facets/PositionOperateFlashLoanFacetV2.sol";
import "../contracts/periphery/facets/MorphoFlashLoanCallbackFacet.sol";
import "../contracts/periphery/libraries/LibRouter.sol";

import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {ITransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

/**
 * @title WBTCTestRouter
 * @notice 测试用的路由器合约，用于 WBTC 闪贷开仓
 * @dev 继承闪贷开仓功能和 Morpho 闪贷回调功能
 */
contract WBTCTestRouter is PositionOperateFlashLoanFacetV2, MorphoFlashLoanCallbackFacet {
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
        LibRouter.RouterStorage storage $ = LibRouter.routerStorage();
        $.approvedTargets.add(target);
        $.spenders[target] = spender;
    }
}

/**
 * @title WBTCPoolManager
 * @notice 测试用的池管理器合约，支持 WBTC 池
 */
contract WBTCPoolManager is PoolManager {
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
 * @title WBTCAaveFundingPool
 * @notice WBTC 资金池合约
 */
contract WBTCAaveFundingPool is AaveFundingPool {
    constructor(address _poolManager, address _configuration) AaveFundingPool(_poolManager, _configuration) {}

    function upgradeToV2() external {}
}

/**
 * @title MockWBTCSwapTarget
 * @notice 模拟交换目标合约，用于处理 fxUSD -> WBTC 的交换
 */
contract MockWBTCSwapTarget {
    address public fxUSD;
    address public wbtc;
    
    constructor(address _fxUSD, address _wbtc) {
        fxUSD = _fxUSD;
        wbtc = _wbtc;
    }
    
    receive() external payable {}

    fallback() external payable {
        uint256 returnAmount = abi.decode(msg.data, (uint256));
        IERC20(wbtc).transfer(msg.sender, returnAmount);
    }
}


/**
 * @title DeployWBTCPool
 * @notice 部署 WBTC 池到 Sepolia 测试网
 * @dev 部署流程：
 *      1. 加载现有部署地址
 *      2. 部署 MockPoolConfiguration
 *      3. 升级 PoolManager 以支持新配置
 *      4. 部署 WBTC 池（AaveFundingPool）
 *      5. 配置池参数（债务比率、清算参数等）
 *      6. 注册池到 PoolManager
 *      7. 部署 MockMorpho 和 WBTCTestRouter
 *      8. 部署 MockWBTCSwapTarget
 *      9. 保存部署地址
 */
contract DeployWBTCPool is Script {
    // 从 sepolia-latest.json 加载的地址
    address public poolManager;
    address public fxUSD;
    address public fxUSDBasePool;
    address public pegKeeper;
    address public proxyAdmin;
    
    // WBTC 代币和预言机（从 sepolia-tokens.json）
    address public constant WBTC_ADDRESS = 0x69986580089DCae38F0Dcf004d0ddc7803E7b614;
    address public constant WBTC_ORACLE = 0x8621d9Ebd75D9D187C9c311A51a11c8D42d4e0FD;
    
    // 新部署的合约
    address public wbtcPool;
    address public wbtcRouter;
    address public wbtcMorpho;
    address public wbtcSwapTarget;
    MockPoolConfiguration public config;
    
    // WBTC 池配置参数
    // WBTC 有 8 位小数，所以容量单位是 satoshi
    uint256 constant WBTC_COLLATERAL_CAPACITY = 100 * 1e8;     // 100 WBTC
    uint256 constant WBTC_DEBT_CAPACITY = 5_000_000 * 1e18;    // 5,000,000 fxUSD
    
    // 债务比率范围（与 wstETH 池相同）
    uint256 constant DEBT_RATIO_LOWER = 10_000_000_000_000_000;   // 1% (0.01)
    uint256 constant DEBT_RATIO_UPPER = 900_000_000_000_000_000;  // 90% (0.90)
    
    // 再平衡参数
    uint256 constant REBALANCE_DEBT_RATIO = 800_000_000_000_000_000; // 80%
    uint256 constant REBALANCE_BONUS_RATIO = 20_000_000;             // 2%
    
    // 清算参数
    uint256 constant LIQUIDATE_DEBT_RATIO = 950_000_000_000_000_000; // 95%
    uint256 constant LIQUIDATE_BONUS_RATIO = 40_000_000;             // 4%

    function run() external {
        // 加载现有部署地址
        string memory json = vm.readFile("./deployments/sepolia-latest.json");
        
        poolManager = vm.parseJsonAddress(json, ".PoolManager");
        fxUSD = vm.parseJsonAddress(json, ".FxUSD");
        fxUSDBasePool = vm.parseJsonAddress(json, ".FxUSDBasePool");
        pegKeeper = vm.parseJsonAddress(json, ".PegKeeper");
        proxyAdmin = vm.parseJsonAddress(json, ".ProxyAdmin");
        
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        console.log("\n=== Deploying WBTC Pool to Sepolia ===");
        console.log("Deployer:", deployer);
        console.log("Deployer balance:", deployer.balance);
        console.log("");
        console.log("Existing contracts:");
        console.log("  PoolManager:", poolManager);
        console.log("  FxUSD:", fxUSD);
        console.log("  ProxyAdmin:", proxyAdmin);
        console.log("");
        console.log("WBTC Token:", WBTC_ADDRESS);
        console.log("WBTC Oracle:", WBTC_ORACLE);
        
        vm.startBroadcast(deployerPrivateKey);
        
        // Step 1: 部署 MockPoolConfiguration
        console.log("\n=== Step 1: Deploy MockPoolConfiguration ===");
        deployConfiguration();
        
        // Step 2: 升级 PoolManager
        console.log("\n=== Step 2: Upgrade PoolManager ===");
        upgradePoolManager();
        
        // Step 3: 部署 WBTC 池
        console.log("\n=== Step 3: Deploy WBTC Pool ===");
        deployWBTCPool(deployer);
        
        // Step 4: 配置池参数
        console.log("\n=== Step 4: Configure Pool Parameters ===");
        configurePoolParameters(deployer);
        
        // Step 5: 注册池到 PoolManager
        console.log("\n=== Step 5: Register Pool with PoolManager ===");
        registerPool();
        
        // Step 6: 部署 Morpho 和 Router
        console.log("\n=== Step 6: Deploy Morpho and Router ===");
        deployMorphoAndRouter(deployer);
        
        // Step 7: 部署 SwapTarget
        console.log("\n=== Step 7: Deploy SwapTarget ===");
        deploySwapTarget(deployer);
        
        vm.stopBroadcast();
        
        // Step 8: 打印部署摘要
        console.log("\n=== Deployment Summary ===");
        printDeploymentSummary();
        
        // Step 9: 保存部署地址
        saveDeploymentAddresses();
    }
    
    function deployConfiguration() internal {
        config = new MockPoolConfiguration();
        console.log("MockPoolConfiguration:", address(config));
    }
    
    function upgradePoolManager() internal {
        // 部署新的 PoolManager 实现
        WBTCPoolManager newImpl = new WBTCPoolManager(
            fxUSD,
            fxUSDBasePool,
            pegKeeper,
            address(config),
            address(0) // 无白名单限制
        );
        console.log("New PoolManager Impl:", address(newImpl));
        
        // 升级代理
        bytes memory upgradeData = abi.encodeWithSignature("upgradeToV2()");
        ProxyAdmin(proxyAdmin).upgradeAndCall(
            ITransparentUpgradeableProxy(poolManager),
            address(newImpl),
            upgradeData
        );
        console.log("PoolManager upgraded");
    }
    
    function deployWBTCPool(address admin) internal {
        // 部署 WBTC 池实现
        WBTCAaveFundingPool poolImpl = new WBTCAaveFundingPool(
            poolManager,
            address(config)
        );
        console.log("WBTCAaveFundingPool Impl:", address(poolImpl));
        
        // 准备初始化数据
        bytes memory poolInitData = abi.encodeWithSignature(
            "initialize(address,string,string,address,address)",
            admin,
            "f(x) WBTC Position",
            "xWBTC",
            WBTC_ADDRESS,
            WBTC_ORACLE
        );
        
        // 部署代理
        wbtcPool = address(new TransparentUpgradeableProxyV4(
            address(poolImpl),
            proxyAdmin,
            poolInitData
        ));
        console.log("WBTC Pool:", wbtcPool);
    }
    
    function configurePoolParameters(address admin) internal {
        // 授予 EMERGENCY_ROLE 给 admin
        bytes32 EMERGENCY_ROLE = keccak256("EMERGENCY_ROLE");
        (bool success, ) = wbtcPool.call(
            abi.encodeWithSignature("grantRole(bytes32,address)", EMERGENCY_ROLE, admin)
        );
        require(success, "Failed to grant EMERGENCY_ROLE");
        console.log("EMERGENCY_ROLE granted to:", admin);
        
        // 设置债务比率范围
        (success, ) = wbtcPool.call(
            abi.encodeWithSignature("updateDebtRatioRange(uint256,uint256)", DEBT_RATIO_LOWER, DEBT_RATIO_UPPER)
        );
        require(success, "Failed to update debt ratio range");
        console.log("Debt ratio range: 1% - 90%");
        
        // 设置再平衡参数
        (success, ) = wbtcPool.call(
            abi.encodeWithSignature("updateRebalanceRatios(uint256,uint256)", REBALANCE_DEBT_RATIO, REBALANCE_BONUS_RATIO)
        );
        require(success, "Failed to update rebalance ratios");
        console.log("Rebalance ratios configured");
        
        // 设置清算参数
        (success, ) = wbtcPool.call(
            abi.encodeWithSignature("updateLiquidateRatios(uint256,uint256)", LIQUIDATE_DEBT_RATIO, LIQUIDATE_BONUS_RATIO)
        );
        require(success, "Failed to update liquidate ratios");
        console.log("Liquidate ratios configured");
        
        // 启用借贷功能
        (success, ) = wbtcPool.call(
            abi.encodeWithSignature("updateBorrowAndRedeemStatus(bool,bool)", false, false)
        );
        require(success, "Failed to enable borrow and redeem");
        console.log("Borrow and redeem enabled");
    }
    
    function registerPool() internal {
        (bool success, ) = poolManager.call(
            abi.encodeWithSignature(
                "registerPool(address,uint96,uint96)",
                wbtcPool,
                uint96(WBTC_COLLATERAL_CAPACITY),
                uint96(WBTC_DEBT_CAPACITY)
            )
        );
        require(success, "Failed to register pool");
        console.log("Pool registered with PoolManager");
        console.log("  Collateral capacity: 100 WBTC");
        console.log("  Debt capacity: 5,000,000 fxUSD");
    }
    
    function deployMorphoAndRouter(address deployer) internal {
        // 部署 MockMorpho
        MockMorpho morpho = new MockMorpho();
        wbtcMorpho = address(morpho);
        console.log("MockMorpho:", wbtcMorpho);
        
        // 为 Morpho 铸造 WBTC（用于闪贷）
        MockERC20(WBTC_ADDRESS).mint(wbtcMorpho, 1000 * 1e8); // 1000 WBTC
        console.log("Minted 1000 WBTC to Morpho");
        
        // 部署 WBTCTestRouter
        WBTCTestRouter router = new WBTCTestRouter(
            wbtcMorpho,
            poolManager,
            address(0),
            fxUSD
        );
        wbtcRouter = address(router);
        console.log("WBTCTestRouter:", wbtcRouter);
        
        // 为部署者铸造 WBTC（用于测试）
        MockERC20(WBTC_ADDRESS).mint(deployer, 100 * 1e8); // 100 WBTC
        console.log("Minted 100 WBTC to deployer");
    }
    
    function deploySwapTarget(address deployer) internal {
        // 部署 MockWBTCSwapTarget
        MockWBTCSwapTarget swapTarget = new MockWBTCSwapTarget(fxUSD, WBTC_ADDRESS);
        wbtcSwapTarget = address(swapTarget);
        console.log("MockWBTCSwapTarget:", wbtcSwapTarget);
        
        // 批准 SwapTarget
        WBTCTestRouter(payable(wbtcRouter)).approveTarget(wbtcSwapTarget, wbtcSwapTarget);
        console.log("SwapTarget approved in Router");
        
        // 为 SwapTarget 铸造 WBTC（用于交换）
        MockERC20(WBTC_ADDRESS).mint(wbtcSwapTarget, 1000 * 1e8); // 1000 WBTC
        console.log("Minted 1000 WBTC to SwapTarget");
    }
    
    function printDeploymentSummary() internal view {
        console.log("WBTC Pool:", wbtcPool);
        console.log("WBTC Router:", wbtcRouter);
        console.log("WBTC Morpho:", wbtcMorpho);
        console.log("WBTC SwapTarget:", wbtcSwapTarget);
        console.log("MockPoolConfiguration:", address(config));
        console.log("");
        console.log("WBTC Token:", WBTC_ADDRESS);
        console.log("WBTC Oracle:", WBTC_ORACLE);
    }
    
    function saveDeploymentAddresses() internal {
        // 读取现有部署
        string memory existingJson = vm.readFile("./deployments/sepolia-latest.json");
        
        // 创建新的 JSON 对象
        string memory json = "deployment";
        
        // 保留现有地址
        vm.serializeAddress(json, "ProxyAdmin", vm.parseJsonAddress(existingJson, ".ProxyAdmin"));
        vm.serializeAddress(json, "EmptyContract", vm.parseJsonAddress(existingJson, ".EmptyContract"));
        vm.serializeAddress(json, "MockUSDC", vm.parseJsonAddress(existingJson, ".MockUSDC"));
        vm.serializeAddress(json, "MockWstETH", vm.parseJsonAddress(existingJson, ".MockWstETH"));
        vm.serializeAddress(json, "MockUSDCOracle", vm.parseJsonAddress(existingJson, ".MockUSDCOracle"));
        vm.serializeAddress(json, "MockETHOracle", vm.parseJsonAddress(existingJson, ".MockETHOracle"));
        vm.serializeAddress(json, "PoolManager", poolManager);
        vm.serializeAddress(json, "FxUSD", fxUSD);
        vm.serializeAddress(json, "FxUSDBasePool", fxUSDBasePool);
        vm.serializeAddress(json, "PegKeeper", pegKeeper);
        vm.serializeAddress(json, "ReservePool", vm.parseJsonAddress(existingJson, ".ReservePool"));
        vm.serializeAddress(json, "RevenuePool", vm.parseJsonAddress(existingJson, ".RevenuePool"));
        vm.serializeAddress(json, "WstETHPool", vm.parseJsonAddress(existingJson, ".WstETHPool"));
        vm.serializeAddress(json, "WstETHPriceOracle", vm.parseJsonAddress(existingJson, ".WstETHPriceOracle"));
        
        // 添加 WBTC 相关地址
        vm.serializeAddress(json, "WBTCPool", wbtcPool);
        vm.serializeAddress(json, "WBTCRouter", wbtcRouter);
        vm.serializeAddress(json, "WBTCMorpho", wbtcMorpho);
        vm.serializeAddress(json, "WBTCSwapTarget", wbtcSwapTarget);
        string memory finalJson = vm.serializeAddress(json, "MockPoolConfiguration", address(config));
        
        vm.writeJson(finalJson, "./deployments/sepolia-latest.json");
        console.log("\nDeployment addresses saved to: ./deployments/sepolia-latest.json");
    }
}
