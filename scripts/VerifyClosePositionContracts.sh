#!/bin/bash
# 平仓合约验证脚本 - 在 Sepolia Etherscan 上开源合约代码
# 使用方法: ./scripts/VerifyClosePositionContracts.sh

set -e

# 检查环境变量
if [ -z "$ETHERSCAN_API_KEY" ]; then
    echo "错误: 请设置 ETHERSCAN_API_KEY 环境变量"
    echo "export ETHERSCAN_API_KEY=your_api_key"
    exit 1
fi

# 从部署文件读取合约地址
DEPLOYMENT_FILE="./deployments/sepolia-latest.json"

if [ ! -f "$DEPLOYMENT_FILE" ]; then
    echo "错误: 部署文件不存在: $DEPLOYMENT_FILE"
    exit 1
fi

echo "=========================================="
echo "  平仓合约验证脚本 - Sepolia Etherscan"
echo "=========================================="
echo ""

# 读取合约地址（如果存在）
CLOSE_POSITION_ROUTER=$(jq -r '.ClosePositionRouter // empty' "$DEPLOYMENT_FILE" 2>/dev/null || echo "")
SWAP_TARGET_FOR_CLOSE=$(jq -r '.SwapTargetForClose // empty' "$DEPLOYMENT_FILE" 2>/dev/null || echo "")

# 如果部署文件中没有，尝试从部署日志中获取
if [ -z "$CLOSE_POSITION_ROUTER" ] || [ "$CLOSE_POSITION_ROUTER" == "null" ]; then
    echo "从部署日志中查找 ClosePositionRouter 地址..."
    CLOSE_POSITION_ROUTER=$(find broadcast -name "*.json" -path "*/ClosePositionSepolia*" -exec jq -r '.transactions[] | select(.contractName == "ClosePositionRouter") | .contractAddress' {} \; 2>/dev/null | head -1)
fi

if [ -z "$SWAP_TARGET_FOR_CLOSE" ] || [ "$SWAP_TARGET_FOR_CLOSE" == "null" ]; then
    echo "从部署日志中查找 SwapTargetForClose 地址..."
    SWAP_TARGET_FOR_CLOSE=$(find broadcast -name "*.json" -path "*/ClosePositionSepolia*" -exec jq -r '.transactions[] | select(.contractName == "SwapTargetForClose") | .contractAddress' {} \; 2>/dev/null | head -1)
fi

# 如果仍然没有找到，使用已知的部署地址
if [ -z "$CLOSE_POSITION_ROUTER" ] || [ "$CLOSE_POSITION_ROUTER" == "null" ]; then
    echo "⚠️  警告: 未找到 ClosePositionRouter 地址"
    echo "使用已知地址: 0xfd3889ef43b38886a3e692eb21922d5c29c16f02"
    CLOSE_POSITION_ROUTER="0xfd3889ef43b38886a3e692eb21922d5c29c16f02"
fi

if [ -z "$SWAP_TARGET_FOR_CLOSE" ] || [ "$SWAP_TARGET_FOR_CLOSE" == "null" ]; then
    echo "⚠️  警告: 未找到 SwapTargetForClose 地址"
    echo "使用已知地址: 0x272b7ef1ebc0c700be243c75e939a90610f8074e"
    SWAP_TARGET_FOR_CLOSE="0x272b7ef1ebc0c700be243c75e939a90610f8074e"
fi

echo ""
echo "开始验证合约..."
echo ""

# 验证 ClosePositionRouter
if [ -n "$CLOSE_POSITION_ROUTER" ] && [ "$CLOSE_POSITION_ROUTER" != "null" ]; then
    echo "=========================================="
    echo "验证 ClosePositionRouter"
    echo "地址: $CLOSE_POSITION_ROUTER"
    echo "=========================================="
    
    # 读取构造函数参数（需要从部署日志中获取）
    MORPHO_ADDRESS="0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb"
    POOL_MANAGER=$(jq -r '.PoolManager' "$DEPLOYMENT_FILE")
    FXUSD=$(jq -r '.FxUSD' "$DEPLOYMENT_FILE")
    
    # 编码构造函数参数
    CONSTRUCTOR_ARGS=$(cast abi-encode \
        "constructor(address,address,address,address)" \
        "$MORPHO_ADDRESS" \
        "$POOL_MANAGER" \
        "0x0000000000000000000000000000000000000000" \
        "$FXUSD" \
    )
    
    echo "构造函数参数: $CONSTRUCTOR_ARGS"
    echo ""
    
    # 验证合约
    forge verify-contract \
        "$CLOSE_POSITION_ROUTER" \
        script/ClosePositionSepolia.s.sol:ClosePositionRouter \
        --chain sepolia \
        --constructor-args "$CONSTRUCTOR_ARGS" \
        --etherscan-api-key "$ETHERSCAN_API_KEY" \
        --watch || echo "⚠️  验证失败，请检查参数"
    
    echo ""
fi

# 验证 SwapTargetForClose
if [ -n "$SWAP_TARGET_FOR_CLOSE" ] && [ "$SWAP_TARGET_FOR_CLOSE" != "null" ]; then
    echo "=========================================="
    echo "验证 SwapTargetForClose"
    echo "地址: $SWAP_TARGET_FOR_CLOSE"
    echo "=========================================="
    
    FXUSD=$(jq -r '.FxUSD' "$DEPLOYMENT_FILE")
    MOCK_WSTETH=$(jq -r '.MockWstETH' "$DEPLOYMENT_FILE")
    
    # 编码构造函数参数
    CONSTRUCTOR_ARGS=$(cast abi-encode \
        "constructor(address,address)" \
        "$FXUSD" \
        "$MOCK_WSTETH" \
    )
    
    echo "构造函数参数: $CONSTRUCTOR_ARGS"
    echo ""
    
    # 验证合约
    forge verify-contract \
        "$SWAP_TARGET_FOR_CLOSE" \
        script/ClosePositionSepolia.s.sol:SwapTargetForClose \
        --chain sepolia \
        --constructor-args "$CONSTRUCTOR_ARGS" \
        --etherscan-api-key "$ETHERSCAN_API_KEY" \
        --watch || echo "⚠️  验证失败，请检查参数"
    
    echo ""
fi

echo "=========================================="
echo "验证完成！"
echo "=========================================="
echo ""
echo "查看验证结果:"
if [ -n "$CLOSE_POSITION_ROUTER" ] && [ "$CLOSE_POSITION_ROUTER" != "null" ]; then
    echo "ClosePositionRouter: https://sepolia.etherscan.io/address/$CLOSE_POSITION_ROUTER#code"
fi
if [ -n "$SWAP_TARGET_FOR_CLOSE" ] && [ "$SWAP_TARGET_FOR_CLOSE" != "null" ]; then
    echo "SwapTargetForClose: https://sepolia.etherscan.io/address/$SWAP_TARGET_FOR_CLOSE#code"
fi

