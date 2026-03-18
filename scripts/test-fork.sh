#!/bin/bash

# Load environment variables
source .env

if [ -z "$SEPOLIA_RPC_URL" ]; then
    echo "Error: SEPOLIA_RPC_URL is not set in .env file"
    exit 1
fi

echo "Running integration tests on Sepolia Fork..."
forge clean
forge test --match-contract SepoliaIntegrationTest --fork-url $SEPOLIA_RPC_URL -vvvv

