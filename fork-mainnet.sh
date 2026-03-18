#!/bin/bash

# ============================================
# ETH 主网 Fork 启动脚本
# ============================================
# 使用 Anvil 启动一个 ETH 主网的本地 fork
# ============================================

# 加载环境变量
source .env

# 检查 MAINNET_RPC_URL 是否设置
if [ -z "$MAINNET_RPC_URL" ]; then
    echo "❌ 错误: MAINNET_RPC_URL 未设置"
    echo "请在 .env 文件中设置 MAINNET_RPC_URL"
    echo "例如: MAINNET_RPC_URL=https://eth-mainnet.g.alchemy.com/v2/yRPbRksrr-6FAXA2IuhxvpYRSZxdvjJQ"
    exit 1
fi

# 默认配置
PORT=${FORK_PORT:-8545}
CHAIN_ID=${FORK_CHAIN_ID:-1}
BLOCK_TIME=${FORK_BLOCK_TIME:-1}

echo "🚀 启动 ETH 主网 Fork..."
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📡 RPC URL: $MAINNET_RPC_URL"
echo "🔗 Chain ID: $CHAIN_ID"
echo "🌐 本地端口: $PORT"
echo "⏱️  区块时间: ${BLOCK_TIME}s"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""


# 启动 Anvil fork
anvil \
    --fork-url "$MAINNET_RPC_URL" \
    --port "$PORT" \
    --chain-id "$CHAIN_ID" \
    --block-time "$BLOCK_TIME" \
    --accounts 10 \
    --balance 10000
