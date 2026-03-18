#!/bin/bash
# 快速验证平仓合约脚本

set -e

if [ -z "$ETHERSCAN_API_KEY" ]; then
    echo "❌ 错误: 请设置 ETHERSCAN_API_KEY 环境变量"
    exit 1
fi

echo "=========================================="
echo "  快速验证平仓合约 - Sepolia Etherscan"
echo "=========================================="
echo ""

# ClosePositionRouter 地址
ROUTER_ADDRESS="0xfd3889ef43b38886a3e692eb21922d5c29c16f02"

# SwapTargetForClose 地址
SWAP_TARGET_ADDRESS="0x272b7ef1ebc0c700be243c75e939a90610f8074e"

# 构造函数参数
MORPHO="0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb"
POOL_MANAGER="0x751e5ba2FB508bba6c6D509fd93d610b92729F97"
WHITELIST="0x0000000000000000000000000000000000000000"
FXUSD="0x2f7ADa490AFe60F1be3D7bcEaDD42f5893127D17"
MOCK_WSTETH="0x4709649873e9EE62B3330cFb35F35c1EB5051B08"

echo "1. 验证 ClosePositionRouter..."
echo "   地址: $ROUTER_ADDRESS"
echo ""

CONSTRUCTOR_ARGS=$(cast abi-encode "constructor(address,address,address,address)" \
    "$MORPHO" "$POOL_MANAGER" "$WHITELIST" "$FXUSD")

forge verify-contract \
    "$ROUTER_ADDRESS" \
    script/ClosePositionSepolia.s.sol:ClosePositionRouter \
    --chain sepolia \
    --constructor-args "$CONSTRUCTOR_ARGS" \
    --etherscan-api-key "$ETHERSCAN_API_KEY" \
    --watch || echo "⚠️  验证失败"

echo ""
echo "2. 验证 SwapTargetForClose..."
echo "   地址: $SWAP_TARGET_ADDRESS"
echo ""

CONSTRUCTOR_ARGS=$(cast abi-encode "constructor(address,address)" \
    "$FXUSD" "$MOCK_WSTETH")

forge verify-contract \
    "$SWAP_TARGET_ADDRESS" \
    script/ClosePositionSepolia.s.sol:SwapTargetForClose \
    --chain sepolia \
    --constructor-args "$CONSTRUCTOR_ARGS" \
    --etherscan-api-key "$ETHERSCAN_API_KEY" \
    --watch || echo "⚠️  验证失败"

echo ""
echo "=========================================="
echo "验证完成！"
echo "=========================================="
echo ""
echo "查看验证结果:"
echo "ClosePositionRouter: https://sepolia.etherscan.io/address/$ROUTER_ADDRESS#code"
echo "SwapTargetForClose: https://sepolia.etherscan.io/address/$SWAP_TARGET_ADDRESS#code"
