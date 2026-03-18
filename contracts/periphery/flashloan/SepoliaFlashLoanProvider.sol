// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title IFlashLoanCallback
/// @notice 闪电贷回调接口
interface IFlashLoanCallback {
    /// @notice 闪电贷回调函数
    /// @param token 借入的代币地址
    /// @param amount 借入的数量
    /// @param fee 闪电贷费用
    /// @param data 回调数据
    function onFlashLoan(
        address token,
        uint256 amount,
        uint256 fee,
        bytes calldata data
    ) external;
}

/// @title ISepoliaFlashLoanProvider
/// @notice Sepolia 闪电贷提供者接口
interface ISepoliaFlashLoanProvider {
    /// @notice 执行闪电贷
    /// @param token 要借入的代币地址
    /// @param amount 要借入的数量
    /// @param data 回调数据
    function flashLoan(address token, uint256 amount, bytes calldata data) external;

    /// @notice 获取闪电贷费率
    /// @return 费率（基点，1 = 0.01%）
    function flashLoanFeeRate() external view returns (uint256);

    /// @notice 获取代币的最大可借数量
    /// @param token 代币地址
    /// @return 最大可借数量
    function maxFlashLoan(address token) external view returns (uint256);
}

/// @title SepoliaFlashLoanProvider
/// @notice Sepolia 测试网闪电贷提供者
/// @dev 支持多种闪电贷来源：Morpho Blue、Aave V3、Balancer
contract SepoliaFlashLoanProvider is ISepoliaFlashLoanProvider {
    using SafeERC20 for IERC20;

    /*************
     * Constants *
     *************/

    /// @notice Morpho Blue 地址 (Sepolia)
    /// @dev 主网和 Sepolia 使用相同地址
    address public constant MORPHO_BLUE = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;

    /// @notice Aave V3 Pool 地址 (Sepolia)
    address public constant AAVE_V3_POOL = 0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951;

    /// @notice Balancer Vault 地址 (Sepolia)
    address public constant BALANCER_VAULT = 0xBA12222222228d8Ba445958a75a0704d566BF2C8;

    /// @notice 闪电贷费率（基点）
    /// @dev 0 = 免费（Morpho Blue 和 Balancer 免费）
    uint256 public constant FLASH_LOAN_FEE_RATE = 0;

    /*********
     * Enums *
     *********/

    /// @notice 闪电贷来源枚举
    enum FlashLoanSource {
        MORPHO_BLUE,    // Morpho Blue（免费）
        AAVE_V3,        // Aave V3（0.05% 费用）
        BALANCER        // Balancer（免费）
    }

    /*********
     * Events *
     *********/

    /// @notice 闪电贷执行事件
    /// @param borrower 借款人地址
    /// @param token 代币地址
    /// @param amount 借入数量
    /// @param fee 费用
    /// @param source 闪电贷来源
    event FlashLoanExecuted(
        address indexed borrower,
        address indexed token,
        uint256 amount,
        uint256 fee,
        FlashLoanSource source
    );

    /**********
     * Errors *
     **********/

    /// @dev 闪电贷失败
    error FlashLoanFailed();

    /// @dev 回调失败
    error CallbackFailed();

    /// @dev 还款不足
    error InsufficientRepayment();

    /// @dev 无效的调用者
    error InvalidCaller();

    /***********
     * Storage *
     ***********/

    /// @dev 闪电贷上下文标志
    uint8 private _flashLoanContext;

    /// @dev 当前闪电贷借款人
    address private _currentBorrower;

    /****************************
     * Public Mutated Functions *
     ****************************/

    /// @inheritdoc ISepoliaFlashLoanProvider
    function flashLoan(
        address token,
        uint256 amount,
        bytes calldata data
    ) external override {
        _currentBorrower = msg.sender;
        _flashLoanContext = 1;

        // 优先使用 Morpho Blue（免费）
        if (_hasMorphoLiquidity(token, amount)) {
            _flashLoanFromMorpho(token, amount, data);
        }
        // 其次使用 Balancer（免费）
        else if (_hasBalancerLiquidity(token, amount)) {
            _flashLoanFromBalancer(token, amount, data);
        }
        // 最后使用 Aave V3（有费用）
        else {
            _flashLoanFromAave(token, amount, data);
        }

        _flashLoanContext = 0;
        _currentBorrower = address(0);
    }

    /// @notice 指定来源的闪电贷
    /// @param source 闪电贷来源
    /// @param token 代币地址
    /// @param amount 借入数量
    /// @param data 回调数据
    function flashLoanFrom(
        FlashLoanSource source,
        address token,
        uint256 amount,
        bytes calldata data
    ) external {
        _currentBorrower = msg.sender;
        _flashLoanContext = 1;

        if (source == FlashLoanSource.MORPHO_BLUE) {
            _flashLoanFromMorpho(token, amount, data);
        } else if (source == FlashLoanSource.BALANCER) {
            _flashLoanFromBalancer(token, amount, data);
        } else {
            _flashLoanFromAave(token, amount, data);
        }

        _flashLoanContext = 0;
        _currentBorrower = address(0);
    }

    /*************************
     * Public View Functions *
     *************************/

    /// @inheritdoc ISepoliaFlashLoanProvider
    function flashLoanFeeRate() external pure override returns (uint256) {
        return FLASH_LOAN_FEE_RATE;
    }

    /// @inheritdoc ISepoliaFlashLoanProvider
    function maxFlashLoan(address token) external view override returns (uint256) {
        uint256 morphoBalance = _getMorphoBalance(token);
        uint256 balancerBalance = _getBalancerBalance(token);
        uint256 aaveBalance = _getAaveBalance(token);

        // 返回最大可用余额
        uint256 maxBalance = morphoBalance;
        if (balancerBalance > maxBalance) maxBalance = balancerBalance;
        if (aaveBalance > maxBalance) maxBalance = aaveBalance;

        return maxBalance;
    }

    /// @notice 获取各来源的可用流动性
    /// @param token 代币地址
    /// @return morpho Morpho Blue 可用余额
    /// @return balancer Balancer 可用余额
    /// @return aave Aave V3 可用余额
    function getAvailableLiquidity(address token) external view returns (
        uint256 morpho,
        uint256 balancer,
        uint256 aave
    ) {
        morpho = _getMorphoBalance(token);
        balancer = _getBalancerBalance(token);
        aave = _getAaveBalance(token);
    }

    /**********************
     * Callback Functions *
     **********************/

    /// @notice Morpho Blue 闪电贷回调
    /// @param assets 借入数量
    /// @param data 回调数据
    function onMorphoFlashLoan(uint256 assets, bytes calldata data) external {
        if (msg.sender != MORPHO_BLUE) revert InvalidCaller();
        if (_flashLoanContext != 1) revert InvalidCaller();

        (address token, bytes memory userData) = abi.decode(data, (address, bytes));

        // 将代币转给借款人
        IERC20(token).safeTransfer(_currentBorrower, assets);

        // 调用借款人回调
        IFlashLoanCallback(_currentBorrower).onFlashLoan(token, assets, 0, userData);

        // 从借款人收回代币
        IERC20(token).safeTransferFrom(_currentBorrower, address(this), assets);

        // 还款给 Morpho
        IERC20(token).safeTransfer(MORPHO_BLUE, assets);

        emit FlashLoanExecuted(_currentBorrower, token, assets, 0, FlashLoanSource.MORPHO_BLUE);
    }

    /// @notice Balancer 闪电贷回调
    /// @param tokens 代币地址数组
    /// @param amounts 借入数量数组
    /// @param feeAmounts 费用数组
    /// @param userData 用户数据
    function receiveFlashLoan(
        address[] calldata tokens,
        uint256[] calldata amounts,
        uint256[] calldata feeAmounts,
        bytes calldata userData
    ) external {
        if (msg.sender != BALANCER_VAULT) revert InvalidCaller();
        if (_flashLoanContext != 1) revert InvalidCaller();

        address token = tokens[0];
        uint256 amount = amounts[0];
        uint256 fee = feeAmounts[0];

        // 将代币转给借款人
        IERC20(token).safeTransfer(_currentBorrower, amount);

        // 调用借款人回调
        IFlashLoanCallback(_currentBorrower).onFlashLoan(token, amount, fee, userData);

        // 从借款人收回代币（包含费用）
        IERC20(token).safeTransferFrom(_currentBorrower, address(this), amount + fee);

        // 还款给 Balancer
        IERC20(token).safeTransfer(BALANCER_VAULT, amount + fee);

        emit FlashLoanExecuted(_currentBorrower, token, amount, fee, FlashLoanSource.BALANCER);
    }

    /// @notice Aave V3 闪电贷回调
    /// @param asset 代币地址
    /// @param amount 借入数量
    /// @param premium 费用
    /// @param initiator 发起者
    /// @param params 参数
    /// @return 成功标志
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata params
    ) external returns (bool) {
        if (msg.sender != AAVE_V3_POOL) revert InvalidCaller();
        if (initiator != address(this)) revert InvalidCaller();
        if (_flashLoanContext != 1) revert InvalidCaller();

        // 将代币转给借款人
        IERC20(asset).safeTransfer(_currentBorrower, amount);

        // 调用借款人回调
        IFlashLoanCallback(_currentBorrower).onFlashLoan(asset, amount, premium, params);

        // 从借款人收回代币（包含费用）
        IERC20(asset).safeTransferFrom(_currentBorrower, address(this), amount + premium);

        // 授权 Aave 扣款
        IERC20(asset).forceApprove(AAVE_V3_POOL, amount + premium);

        emit FlashLoanExecuted(_currentBorrower, asset, amount, premium, FlashLoanSource.AAVE_V3);

        return true;
    }

    /**********************
     * Internal Functions *
     **********************/

    /// @dev 从 Morpho Blue 借款
    function _flashLoanFromMorpho(address token, uint256 amount, bytes calldata data) internal {
        bytes memory callbackData = abi.encode(token, data);
        
        // 调用 Morpho Blue flashLoan
        (bool success, ) = MORPHO_BLUE.call(
            abi.encodeWithSignature("flashLoan(address,uint256,bytes)", token, amount, callbackData)
        );
        if (!success) revert FlashLoanFailed();
    }

    /// @dev 从 Balancer 借款
    function _flashLoanFromBalancer(address token, uint256 amount, bytes calldata data) internal {
        address[] memory tokens = new address[](1);
        tokens[0] = token;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = amount;

        // 调用 Balancer flashLoan
        (bool success, ) = BALANCER_VAULT.call(
            abi.encodeWithSignature(
                "flashLoan(address,address[],uint256[],bytes)",
                address(this),
                tokens,
                amounts,
                data
            )
        );
        if (!success) revert FlashLoanFailed();
    }

    /// @dev 从 Aave V3 借款
    function _flashLoanFromAave(address token, uint256 amount, bytes calldata data) internal {
        address[] memory assets = new address[](1);
        assets[0] = token;
        uint256[] memory amounts = new uint256[](1);
        amounts[0] = amount;
        uint256[] memory modes = new uint256[](1);
        modes[0] = 0; // 不开启债务模式

        // 调用 Aave V3 flashLoan
        (bool success, ) = AAVE_V3_POOL.call(
            abi.encodeWithSignature(
                "flashLoan(address,address[],uint256[],uint256[],address,bytes,uint16)",
                address(this),
                assets,
                amounts,
                modes,
                address(this),
                data,
                0
            )
        );
        if (!success) revert FlashLoanFailed();
    }

    /// @dev 检查 Morpho 流动性
    function _hasMorphoLiquidity(address token, uint256 amount) internal view returns (bool) {
        return _getMorphoBalance(token) >= amount;
    }

    /// @dev 检查 Balancer 流动性
    function _hasBalancerLiquidity(address token, uint256 amount) internal view returns (bool) {
        return _getBalancerBalance(token) >= amount;
    }

    /// @dev 获取 Morpho 余额
    function _getMorphoBalance(address token) internal view returns (uint256) {
        if (MORPHO_BLUE.code.length == 0) return 0;
        return IERC20(token).balanceOf(MORPHO_BLUE);
    }

    /// @dev 获取 Balancer 余额
    function _getBalancerBalance(address token) internal view returns (uint256) {
        if (BALANCER_VAULT.code.length == 0) return 0;
        return IERC20(token).balanceOf(BALANCER_VAULT);
    }

    /// @dev 获取 Aave 余额
    function _getAaveBalance(address token) internal view returns (uint256) {
        if (AAVE_V3_POOL.code.length == 0) return 0;
        // Aave 的可用流动性需要通过 getReserveData 获取
        // 简化处理：返回代币在 aToken 合约中的余额
        return IERC20(token).balanceOf(AAVE_V3_POOL);
    }
}
