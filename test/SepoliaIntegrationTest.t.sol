// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Test.sol";
import "forge-std/console.sol";

import {ITransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import "../contracts/interfaces/IPoolManager.sol";
import "../contracts/interfaces/IFxUSDRegeneracy.sol";
import "../contracts/interfaces/IPoolConfiguration.sol";
import "../contracts/mocks/MockERC20.sol";

interface IProxyAdmin {
    function upgrade(ITransparentUpgradeableProxy proxy, address implementation) external;
}

interface IMockAaveV3Pool {
    function setReserveNormalizedVariableDebt(uint256 _reserveNormalizedVariableDebt) external;
}

// Define an interface that includes admin functions not in the standard IPoolManager
interface IPoolManagerWithAdmin is IPoolManager {
    function updateRateProvider(address token, address provider) external;
}

interface IPoolConfigurationWithAdmin is IPoolConfiguration {
    function updateOracle(address newOracle) external;
    function updatePoolFeeRatio(
        address pool,
        address recipient,
        uint256 supplyRatio,
        uint256 supplyRatioStep,
        uint256 withdrawFeeRatio,
        uint256 borrowFeeRatio,
        uint256 repayFeeRatio
    ) external;
    function oracle() external view returns (address);
    // isBorrowAllowed is already in IPoolConfiguration
}

interface IAaveFundingPool {
    function configuration() external view returns (address);
}

contract MockFxUSDPriceOracle {
    function isPriceBelowMaxDeviation() external pure returns (bool) { return false; }
    function isPriceAboveMaxDeviation() external pure returns (bool) { return false; }
    function getPrice() external pure returns (bool, uint256) { return (true, 1e18); }
    function getExchangePrice() external pure returns (uint256) { return 1e18; }
    function getLiquidatePrice() external pure returns (uint256) { return 1e18; }
    function getRedeemPrice() external pure returns (uint256) { return 1e18; }
}

contract SepoliaIntegrationTest is Test {
    address public poolManager; // Proxy
    address public fxUSD; // Proxy
    address public wstETHPool; // Proxy
    address public mockWstETH;
    address public mockUSDC;
    address public pegKeeper; // Proxy
    address public fxUSDBasePool; // Proxy
    address public fxUSDPriceOracle; // Proxy
    
    address public proxyAdmin; // Address
    address public poolConfiguration; // Proxy
    address public mockAavePool;

    address public deployer = 0xE8055E0fAb02Ceb32D30DA3540Cf97BE1FBf244A;
    address public user;

    function setUp() public {
        if (block.chainid != 11155111) {
            return;
        }

        string memory root = vm.projectRoot();
        string memory path = string.concat(root, "/deployments/sepolia-latest.json");
        
        try vm.readFile(path) returns (string memory json) {
            poolManager = vm.parseJsonAddress(json, ".PoolManager");
            fxUSD = vm.parseJsonAddress(json, ".FxUSD");
            wstETHPool = vm.parseJsonAddress(json, ".WstETHPool");
            mockWstETH = vm.parseJsonAddress(json, ".MockWstETH");
            mockUSDC = vm.parseJsonAddress(json, ".MockUSDC");
            pegKeeper = vm.parseJsonAddress(json, ".PegKeeper");
            fxUSDBasePool = vm.parseJsonAddress(json, ".FxUSDBasePool");
            // fxUSDPriceOracle address from logs (will be replaced by mock)
            fxUSDPriceOracle = 0x10a37C46C2C40b1976AFdcf1e3c4280f54c4eADF;
            proxyAdmin = vm.parseJsonAddress(json, ".ProxyAdmin");

            console.log("Loaded addresses from sepolia-latest.json");
        } catch {
            console.log("Could not load sepolia-latest.json, skipping setup");
            return;
        }

        user = makeAddr("user");
        vm.deal(user, 100 ether);

        console.log("Fixing Deployment Configuration...");
        
        vm.startPrank(deployer);

        // 1. Deploy Mock Aave V3 Pool
        bytes memory mockAaveArgs = abi.encode(0); // constructor(uint128 _variableBorrowRate)
        mockAavePool = deployCode("MockAaveV3Pool.sol:MockAaveV3Pool", mockAaveArgs);
        IMockAaveV3Pool(mockAavePool).setReserveNormalizedVariableDebt(1e27);
        console.log("Deployed MockAaveV3Pool at", mockAavePool);

        // 2. Deploy PoolConfiguration Implementation & Proxy
        bytes memory poolConfigArgs = abi.encode(
            fxUSDBasePool,
            mockAavePool,
            mockUSDC,
            poolManager,
            address(0)
        );
        address poolConfigImpl = deployCode("PoolConfiguration.sol:PoolConfiguration", poolConfigArgs);
        
        // Initialize data with temporary oracle
        bytes memory initData = abi.encodeWithSignature(
            "initialize(address,address)",
            deployer,
            fxUSDPriceOracle
        );
        
        // Deploy Proxy for PoolConfiguration
        bytes memory proxyArgs = abi.encode(
            poolConfigImpl,
            proxyAdmin,
            initData
        );
        poolConfiguration = deployCode("TransparentUpgradeableProxyV4.sol:TransparentUpgradeableProxyV4", proxyArgs);
        console.log("Deployed PoolConfiguration at", poolConfiguration);

        // 3. Re-deploy PoolManager Implementation
        bytes memory poolManagerArgs = abi.encode(
            fxUSD,
            fxUSDBasePool,
            pegKeeper,
            poolConfiguration,
            address(0)
        );
        address poolManagerImpl = deployCode("PoolManager.sol:PoolManager", poolManagerArgs);
        console.log("Deployed new PoolManager Implementation at", poolManagerImpl);

        // 4. Upgrade PoolManager Proxy (Force update storage)
        bytes32 implSlot = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
        vm.store(poolManager, implSlot, bytes32(uint256(uint160(poolManagerImpl))));
        console.log("Forced upgrade of PoolManager Proxy");

        // 5. Fix Rate Provider for MockWstETH
        IPoolManagerWithAdmin(poolManager).updateRateProvider(mockWstETH, address(0));
        console.log("Updated Rate Provider for MockWstETH");
        
        // 6. Replace Oracle with MockFxUSDPriceOracle (via PoolConfiguration admin function)
        MockFxUSDPriceOracle mockOracle = new MockFxUSDPriceOracle();
        IPoolConfigurationWithAdmin(poolConfiguration).updateOracle(address(mockOracle));
        console.log("Updated PoolConfiguration Oracle to MockFxUSDPriceOracle");

        // 6b. Set Pool Fee Ratio (Required to avoid ErrorInvalidPool in checkpoint)
        IPoolConfigurationWithAdmin(poolConfiguration).updatePoolFeeRatio(
            wstETHPool,
            address(0),
            0,
            1, // supplyRatioStep
            0,
            0,
            0
        );
        console.log("Updated Pool Fee Ratio");

        // 7. Re-deploy AaveFundingPool Implementation with valid configuration
        bytes memory poolImplArgs = abi.encode(poolManager, poolConfiguration);
        address poolImpl = deployCode("AaveFundingPool.sol:AaveFundingPool", poolImplArgs);
        console.log("Deployed new AaveFundingPool Implementation at", poolImpl);

        // 8. Upgrade wstETHPool Proxy (Force update storage)
        vm.store(wstETHPool, implSlot, bytes32(uint256(uint160(poolImpl))));
        console.log("Forced upgrade of wstETHPool Proxy");
        
        bytes32 currentImpl = vm.load(wstETHPool, implSlot);
        console.log("Current Impl in Storage:", address(uint160(uint256(currentImpl))));
        console.log("Expected Impl:", poolImpl);
        
        // 9. Unpause Borrowing and Redeeming (It was paused in deployment script!)
        (bool success, ) = wstETHPool.call(
            abi.encodeWithSignature("updateBorrowAndRedeemStatus(bool,bool)", false, false)
        );
        require(success, "Failed to unpause pool");
        console.log("Unpaused wstETHPool");

        // Debug: Check configuration address in Pool
        address configInPool = IAaveFundingPool(wstETHPool).configuration();
        console.log("Configuration in Pool:", configInPool);
        console.log("Expected Configuration:", poolConfiguration);

        // Debug: Check Oracle and isBorrowAllowed
        address oracle = IPoolConfigurationWithAdmin(poolConfiguration).oracle();
        console.log("Oracle in PoolConfiguration:", oracle);
        bool allowed = IPoolConfiguration(poolConfiguration).isBorrowAllowed();
        console.log("isBorrowAllowed:", allowed);

        vm.stopPrank();
    }

    function testOpenPosition() public {
        if (poolManager == address(0)) {
            console.log("Skipping test: not on Sepolia fork or config missing");
            return;
        }

        console.log("Testing Open Position on Sepolia Fork");

        vm.startPrank(user);

        // 1. Mint Mock wstETH
        deal(mockWstETH, user, 10 ether);
        
        uint256 balance = MockERC20(mockWstETH).balanceOf(user);
        assertEq(balance, 10 ether, "Mint failed");
        console.log("User wstETH balance:", balance);

        // 2. Approve
        MockERC20(mockWstETH).approve(poolManager, type(uint256).max);
        
        // 3. Open Position
        uint256 collateralAmount = 1 ether;
        uint256 debtAmount = 1800 ether; // 1800 fxUSD (Ratio = 1800/3000 = 60% > 50%)

        // Debug before operate
        console.log("Pre-operate debug:");
        console.log("isBorrowAllowed:", IPoolConfiguration(poolConfiguration).isBorrowAllowed());
        
        IPoolManager(poolManager).operate(
            wstETHPool,
            0, // new position
            int256(collateralAmount),
            int256(debtAmount)
        );

        // 4. Verify
        uint256 fxUSDBalance = MockERC20(fxUSD).balanceOf(user);
        assertGe(fxUSDBalance, debtAmount, "User should have received fxUSD");
        
        console.log("User fxUSD balance:", fxUSDBalance);
        console.log("Open Position Test Passed");

        vm.stopPrank();
    }
}
