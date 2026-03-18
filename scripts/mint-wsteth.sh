#!/bin/bash
# Mint wstETH to user for testing flash open position on Sepolia
# 
# Usage: ./scripts/mint-wsteth.sh [amount_in_eth] [recipient_address]
# Example: ./scripts/mint-wsteth.sh 10 0xE8055E0fAb02Ceb32D30DA3540Cf97BE1FBf244A

set -e

# Load environment variables
source .env

# Default values
AMOUNT=${1:-10}  # Default 10 wstETH
RECIPIENT=${2:-$DEPLOYER_ADDRESS}

# Contract addresses (Sepolia)
MOCK_WSTETH="0x583e7ceCE9cD65c3d99E1689Fb9Ab1A26d7E0f68"

# Convert amount to wei (18 decimals)
AMOUNT_WEI=$(echo "$AMOUNT * 10^18" | bc)

echo "=== Mint wstETH on Sepolia ==="
echo "MockWstETH: $MOCK_WSTETH"
echo "Recipient: $RECIPIENT"
echo "Amount: $AMOUNT wstETH ($AMOUNT_WEI wei)"
echo ""

# Check if cast is available
if ! command -v cast &> /dev/null; then
    echo "Error: 'cast' command not found. Please install foundry."
    echo "Run: curl -L https://foundry.paradigm.xyz | bash && foundryup"
    exit 1
fi

# Mint wstETH
echo "Minting wstETH..."
cast send "$MOCK_WSTETH" "mint(address,uint256)" "$RECIPIENT" "$AMOUNT_WEI" \
    --rpc-url "$SEPOLIA_RPC_URL" \
    --private-key "$PRIVATE_KEY"

echo ""
echo "=== Done! ==="
echo "Check balance: cast call $MOCK_WSTETH 'balanceOf(address)(uint256)' $RECIPIENT --rpc-url $SEPOLIA_RPC_URL"
