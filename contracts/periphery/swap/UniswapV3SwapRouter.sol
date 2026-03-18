// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title ISwapRouter
/// @notice Uniswap V3 SwapRouter 接口
interface ISwapRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    struct ExactInputParams {
        bytes path;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);
    function exactInput(ExactInputParams calldata params) external payable returns (uint256 amountOut);
}

/// @title UniswapV3SwapRouter
/// @notice Uniswap V3 路由适配器，支持 WRMB 和其他代币的兑换
/// @dev 封装 Uniswap V3 SwapRouter，提供统一的兑换接口
contract UniswapV3SwapRouter {
    using SafeERC20 for IERC20;

    /*************
     * Constants *
     *************/

    /// @notice Uniswap V3 SwapRouter 地址
    /// @dev Sepolia: 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E
    /// @dev Mainnet: 0xE592427A0AEce92De3Edee1F18E0157C05861564
    address public immutable swapRouter;

    /// @notice WETH 地址
    address public immutable WETH;

    /// @notice WRMB 代币地址
    address public immutable WRMB;

    /// @notice fxUSD 代币地址
    address public immutable fxUSD;

    /// @notice USDT 代币地址
    address public immutable USDT;

    /*********
     * Events *
     *********/

    /// @notice 代币兑换事件
    /// @param tokenIn 输入代币地址
    /// @param tokenOut 输出代币地址
    /// @param amountIn 输入数量
    /// @param amountOut 输出数量
    /// @param recipient 接收者地址
    event TokenSwapped(
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        address indexed recipient
    );

    /**********
     * Errors *
     **********/

    /// @dev 输出数量不足
    error InsufficientOutputAmount();

    /// @dev 无效的代币地址
    error InvalidTokenAddress();

    /// @dev 交换失败
    error SwapFailed();

    /***************
     * Constructor *
     ***************/

    /// @notice 构造函数
    /// @param _swapRouter Uniswap V3 SwapRouter 地址
    /// @param _weth WETH 地址
    /// @param _wrmb WRMB 代币地址
    /// @param _fxUSD fxUSD 代币地址
    /// @param _usdt USDT 代币地址
    constructor(address _swapRouter, address _weth, address _wrmb, address _fxUSD, address _usdt) {
        swapRouter = _swapRouter;
        WETH = _weth;
        WRMB = _wrmb;
        fxUSD = _fxUSD;
        USDT = _usdt;
    }

    /****************************
     * Public Mutated Functions *
     ****************************/

    /// @notice 单跳兑换（直接交易对）
    /// @param tokenIn 输入代币地址
    /// @param tokenOut 输出代币地址
    /// @param fee 交易池费率 (500, 3000, 10000)
    /// @param amountIn 输入数量
    /// @param amountOutMinimum 最小输出数量
    /// @param recipient 接收者地址
    /// @return amountOut 实际输出数量
    function swapExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn,
        uint256 amountOutMinimum,
        address recipient
    ) external returns (uint256 amountOut) {
        if (tokenIn == address(0) || tokenOut == address(0)) revert InvalidTokenAddress();

        // 转入代币
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenIn).forceApprove(swapRouter, amountIn);

        // 执行兑换
        ISwapRouter.ExactInputSingleParams memory params = ISwapRouter.ExactInputSingleParams({
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            fee: fee,
            recipient: recipient,
            deadline: block.timestamp,
            amountIn: amountIn,
            amountOutMinimum: amountOutMinimum,
            sqrtPriceLimitX96: 0
        });

        amountOut = ISwapRouter(swapRouter).exactInputSingle(params);

        if (amountOut < amountOutMinimum) revert InsufficientOutputAmount();

        emit TokenSwapped(tokenIn, tokenOut, amountIn, amountOut, recipient);
    }

    /// @notice 多跳兑换（通过中间代币）
    /// @param path 编码的路径 (tokenIn, fee, tokenMid, fee, tokenOut)
    /// @param amountIn 输入数量
    /// @param amountOutMinimum 最小输出数量
    /// @param recipient 接收者地址
    /// @return amountOut 实际输出数量
    function swapExactInput(
        bytes calldata path,
        uint256 amountIn,
        uint256 amountOutMinimum,
        address recipient
    ) external returns (uint256 amountOut) {
        // 解码第一个代币地址
        address tokenIn;
        assembly {
            tokenIn := shr(96, calldataload(path.offset))
        }

        // 转入代币
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenIn).forceApprove(swapRouter, amountIn);

        // 执行兑换
        ISwapRouter.ExactInputParams memory params = ISwapRouter.ExactInputParams({
            path: path,
            recipient: recipient,
            deadline: block.timestamp,
            amountIn: amountIn,
            amountOutMinimum: amountOutMinimum
        });

        amountOut = ISwapRouter(swapRouter).exactInput(params);

        if (amountOut < amountOutMinimum) revert InsufficientOutputAmount();
    }

    /// @notice WRMB 兑换为抵押品代币（用于开仓）
    /// @param collateralToken 抵押品代币地址
    /// @param wrmbAmount WRMB 数量
    /// @param minCollateralOut 最小抵押品输出数量
    /// @param recipient 接收者地址
    /// @return collateralAmount 实际抵押品数量
    function swapWRMBToCollateral(
        address collateralToken,
        uint256 wrmbAmount,
        uint256 minCollateralOut,
        address recipient
    ) external returns (uint256 collateralAmount) {
        // WRMB -> WETH -> collateralToken 路径
        // 使用 0.3% 费率池
        bytes memory path = abi.encodePacked(
            WRMB,
            uint24(3000), // 0.3% fee
            WETH,
            uint24(3000), // 0.3% fee
            collateralToken
        );

        // 转入 WRMB
        IERC20(WRMB).safeTransferFrom(msg.sender, address(this), wrmbAmount);
        IERC20(WRMB).forceApprove(swapRouter, wrmbAmount);

        // 执行兑换
        ISwapRouter.ExactInputParams memory params = ISwapRouter.ExactInputParams({
            path: path,
            recipient: recipient,
            deadline: block.timestamp,
            amountIn: wrmbAmount,
            amountOutMinimum: minCollateralOut
        });

        collateralAmount = ISwapRouter(swapRouter).exactInput(params);

        emit TokenSwapped(WRMB, collateralToken, wrmbAmount, collateralAmount, recipient);
    }

    /// @notice 抵押品代币兑换为 WRMB（用于平仓）
    /// @param collateralToken 抵押品代币地址
    /// @param collateralAmount 抵押品数量
    /// @param minWRMBOut 最小 WRMB 输出数量
    /// @param recipient 接收者地址
    /// @return wrmbAmount 实际 WRMB 数量
    function swapCollateralToWRMB(
        address collateralToken,
        uint256 collateralAmount,
        uint256 minWRMBOut,
        address recipient
    ) external returns (uint256 wrmbAmount) {
        // collateralToken -> WETH -> WRMB 路径
        bytes memory path = abi.encodePacked(
            collateralToken,
            uint24(3000), // 0.3% fee
            WETH,
            uint24(3000), // 0.3% fee
            WRMB
        );

        // 转入抵押品
        IERC20(collateralToken).safeTransferFrom(msg.sender, address(this), collateralAmount);
        IERC20(collateralToken).forceApprove(swapRouter, collateralAmount);

        // 执行兑换
        ISwapRouter.ExactInputParams memory params = ISwapRouter.ExactInputParams({
            path: path,
            recipient: recipient,
            deadline: block.timestamp,
            amountIn: collateralAmount,
            amountOutMinimum: minWRMBOut
        });

        wrmbAmount = ISwapRouter(swapRouter).exactInput(params);

        emit TokenSwapped(collateralToken, WRMB, collateralAmount, wrmbAmount, recipient);
    }

    /// @notice fxUSD 兑换为抵押品代币（路径：fxUSD -> USDT -> collateral）
    /// @param collateralToken 抵押品代币地址（如 wstETH）
    /// @param fxUSDAmount fxUSD 数量
    /// @param minCollateralOut 最小抵押品输出数量
    /// @param fxUSDToUSDTFee fxUSD-USDT 池费率
    /// @param usdtToCollateralFee USDT-collateral 池费率
    /// @param recipient 接收者地址
    /// @return collateralAmount 实际抵押品数量
    function swapFxUSDToCollateral(
        address collateralToken,
        uint256 fxUSDAmount,
        uint256 minCollateralOut,
        uint24 fxUSDToUSDTFee,
        uint24 usdtToCollateralFee,
        address recipient
    ) external returns (uint256 collateralAmount) {
        // fxUSD -> USDT -> collateralToken 路径
        bytes memory path = abi.encodePacked(
            fxUSD,
            fxUSDToUSDTFee,
            USDT,
            usdtToCollateralFee,
            collateralToken
        );

        // 转入 fxUSD
        IERC20(fxUSD).safeTransferFrom(msg.sender, address(this), fxUSDAmount);
        IERC20(fxUSD).forceApprove(swapRouter, fxUSDAmount);

        // 执行兑换
        ISwapRouter.ExactInputParams memory params = ISwapRouter.ExactInputParams({
            path: path,
            recipient: recipient,
            deadline: block.timestamp,
            amountIn: fxUSDAmount,
            amountOutMinimum: minCollateralOut
        });

        collateralAmount = ISwapRouter(swapRouter).exactInput(params);

        emit TokenSwapped(fxUSD, collateralToken, fxUSDAmount, collateralAmount, recipient);
    }

    /// @notice 抵押品代币兑换为 fxUSD（路径：collateral -> USDT -> fxUSD）
    /// @param collateralToken 抵押品代币地址（如 wstETH）
    /// @param collateralAmount 抵押品数量
    /// @param minFxUSDOut 最小 fxUSD 输出数量
    /// @param collateralToUSDTFee collateral-USDT 池费率
    /// @param usdtToFxUSDFee USDT-fxUSD 池费率
    /// @param recipient 接收者地址
    /// @return fxUSDAmount 实际 fxUSD 数量
    function swapCollateralToFxUSD(
        address collateralToken,
        uint256 collateralAmount,
        uint256 minFxUSDOut,
        uint24 collateralToUSDTFee,
        uint24 usdtToFxUSDFee,
        address recipient
    ) external returns (uint256 fxUSDAmount) {
        // collateralToken -> USDT -> fxUSD 路径
        bytes memory path = abi.encodePacked(
            collateralToken,
            collateralToUSDTFee,
            USDT,
            usdtToFxUSDFee,
            fxUSD
        );

        // 转入抵押品
        IERC20(collateralToken).safeTransferFrom(msg.sender, address(this), collateralAmount);
        IERC20(collateralToken).forceApprove(swapRouter, collateralAmount);

        // 执行兑换
        ISwapRouter.ExactInputParams memory params = ISwapRouter.ExactInputParams({
            path: path,
            recipient: recipient,
            deadline: block.timestamp,
            amountIn: collateralAmount,
            amountOutMinimum: minFxUSDOut
        });

        fxUSDAmount = ISwapRouter(swapRouter).exactInput(params);

        emit TokenSwapped(collateralToken, fxUSD, collateralAmount, fxUSDAmount, recipient);
    }

    /*************************
     * Public View Functions *
     *************************/

    /// @notice 编码单跳路径
    /// @param tokenIn 输入代币
    /// @param fee 费率
    /// @param tokenOut 输出代币
    /// @return path 编码后的路径
    function encodePath(
        address tokenIn,
        uint24 fee,
        address tokenOut
    ) external pure returns (bytes memory path) {
        path = abi.encodePacked(tokenIn, fee, tokenOut);
    }

    /// @notice 编码多跳路径
    /// @param tokens 代币地址数组
    /// @param fees 费率数组
    /// @return path 编码后的路径
    function encodeMultiHopPath(
        address[] calldata tokens,
        uint24[] calldata fees
    ) external pure returns (bytes memory path) {
        require(tokens.length == fees.length + 1, "Invalid path length");
        
        path = abi.encodePacked(tokens[0]);
        for (uint256 i = 0; i < fees.length; i++) {
            path = abi.encodePacked(path, fees[i], tokens[i + 1]);
        }
    }
}
