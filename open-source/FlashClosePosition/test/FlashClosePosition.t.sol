// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import "forge-std/Test.sol";
import "../contracts/FlashClosePosition.sol";

/**
 * @title FlashClosePositionTest
 * @notice Flash Close Position 合约的测试套件
 */
contract FlashClosePositionTest is Test {
    FlashClosePosition public flashClose;
    address public morpho;
    address public poolManager;
    address public fxUSD;
    address public revenuePool;

    function setUp() public {
        // 部署测试合约
        morpho = address(new MockMorpho());
        poolManager = address(new MockPoolManager());
        fxUSD = address(new MockERC20("fxUSD", "fxUSD", 18));
        revenuePool = address(new MockERC20("RevenuePool", "RP", 18));

        flashClose = new FlashClosePosition(
            morpho,
            poolManager,
            fxUSD,
            revenuePool
        );
    }

    function testDeployment() public {
        assertEq(address(flashClose.morpho()), morpho);
        assertEq(address(flashClose.poolManager()), poolManager);
        assertEq(address(flashClose.fxUSD()), fxUSD);
        assertEq(address(flashClose.revenuePool()), revenuePool);
    }

    // 添加更多测试...
}

// Mock 合约
contract MockMorpho {
    function flashLoan(address, uint256, bytes calldata) external {}
}

contract MockPoolManager {
    function operate(address, uint256, int256, int256) external returns (uint256) {
        return 1;
    }
}

contract MockERC20 {
    string public name;
    string public symbol;
    uint8 public decimals;
    mapping(address => uint256) public balanceOf;

    constructor(string memory _name, string memory _symbol, uint8 _decimals) {
        name = _name;
        symbol = _symbol;
        decimals = _decimals;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function approve(address, uint256) external returns (bool) {
        return true;
    }
}


