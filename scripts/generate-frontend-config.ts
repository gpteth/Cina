import fs from 'fs';
import path from 'path';

// Configuration
const DEPLOYMENT_FILE = path.resolve(process.cwd(), 'deployments/sepolia-latest.json');
const ARTIFACTS_DIR = path.resolve(process.cwd(), 'artifacts-hardhat/contracts');
const OUTPUT_DIR = path.resolve(process.cwd(), 'frontend-export');

// Ensure output directory exists
if (!fs.existsSync(OUTPUT_DIR)) {
    fs.mkdirSync(OUTPUT_DIR, { recursive: true });
}

// Mapping from Deployment Key to Artifact Path (relative to artifacts/contracts)
// If the artifact is nested, specify the subpath.
// NOTE: Hardhat artifacts are usually in <File.sol>/<Contract.json>
const CONTRACT_MAPPING: Record<string, string> = {
    "PoolManager": "core/PoolManager.sol/PoolManager.json",
    "FxUSD": "core/FxUSDRegeneracy.sol/FxUSDRegeneracy.json",
    "FxUSDBasePool": "core/FxUSDBasePool.sol/FxUSDBasePool.json",
    "PegKeeper": "core/PegKeeper.sol/PegKeeper.json",
    "ReservePool": "core/ReservePool.sol/ReservePool.json",
    "RevenuePool": "helpers/RevenuePool.sol/RevenuePool.json",
    "WstETHPool": "core/pool/AaveFundingPool.sol/AaveFundingPool.json",
    "WstETHPriceOracle": "mocks/MockPriceOracle.sol/MockPriceOracle.json",
    "MockUSDC": "mocks/MockERC20.sol/MockERC20.json",
    "MockWstETH": "mocks/MockERC20.sol/MockERC20.json",
    "ProxyAdmin": "helpers/ProxyAdmin.sol/ProxyAdmin.json"
};

// Contract Descriptions for Documentation
const DESCRIPTIONS: Record<string, string> = {
    "PoolManager": "核心管理合约，负责管理所有的 Pool，注册 Pool，以及全局参数配置。",
    "FxUSD": "FxUSD 代币合约 (Stablecoin)，也是系统的核心入口之一，处理 Mint/Burn (Regeneracy logic)。",
    "FxUSDBasePool": "Pool 的基类合约/代理，包含基础的抵押借贷逻辑。",
    "WstETHPool": "具体的 Pool 实例 (wstETH 抵押品)，使用 AaveFundingPool 逻辑。",
    "PegKeeper": "锚定保持器，用于维持 FxUSD 价格锚定。",
    "ReservePool": "储备池，存储系统收益和储备金。",
    "RevenuePool": "收入池，收集系统产生的费用。",
    "WstETHPriceOracle": "预言机适配器 (Mock for Testnet)，提供 wstETH 价格。",
    "MockUSDC": "测试用 USDC 代币。",
    "MockWstETH": "测试用 wstETH 代币。"
};

async function main() {
    console.log(`Reading deployment from: ${DEPLOYMENT_FILE}`);
    
    if (!fs.existsSync(DEPLOYMENT_FILE)) {
        console.error("Deployment file not found!");
        process.exit(1);
    }

    const deployments = JSON.parse(fs.readFileSync(DEPLOYMENT_FILE, 'utf-8'));
    
    const frontendConfig: any = {
        chainId: 11155111,
        network: "sepolia",
        contracts: {}
    };

    let mdContent = `# Fx Protocol Sepolia Deployment Docs

**Date**: ${new Date().toISOString().split('T')[0]}
**Network**: Sepolia (Chain ID: 11155111)

## Summary

| Contract Name | Address | Description |
|Data Type|Address|Description|
|---|---|---|
`;

    for (const [key, address] of Object.entries(deployments)) {
        console.log(`Processing ${key}...`);
        
        let artifactPath = CONTRACT_MAPPING[key];
        
        // Fallback: Try to guess artifact path if not mapped
        if (!artifactPath) {
            // Try exact match in core
            const possiblePath = `core/${key}.sol/${key}.json`;
            if (fs.existsSync(path.join(ARTIFACTS_DIR, possiblePath))) {
                artifactPath = possiblePath;
            }
        }

        if (!artifactPath) {
            console.warn(`⚠️ Warning: No artifact mapping found for ${key}. Creating entry without ABI.`);
             frontendConfig.contracts[key] = {
                address: address,
                abi: [] // Empty ABI
            };
             mdContent += `| ${key} | \`${address}\` | - |\n`;
            continue;
        }

        const fullArtifactPath = path.join(ARTIFACTS_DIR, artifactPath);
        if (!fs.existsSync(fullArtifactPath)) {
             console.warn(`⚠️ Warning: Artifact file not found at ${fullArtifactPath}`);
             frontendConfig.contracts[key] = {
                address: address,
                abi: []
            };
             mdContent += `| ${key} | \`${address}\` | - |\n`;
            continue;
        }

        const artifact = JSON.parse(fs.readFileSync(fullArtifactPath, 'utf-8'));
        
        frontendConfig.contracts[key] = {
            address: address,
            abi: artifact.abi
        };

        const desc = DESCRIPTIONS[key] || "-";
        const explorerLink = `[${address}](https://sepolia.etherscan.io/address/${address})`;
        mdContent += `| ${key} | ${explorerLink} | ${desc} |\n`;
    }

    // Write JSON Config
    const jsonOutputPath = path.join(OUTPUT_DIR, 'frontend-config.json');
    fs.writeFileSync(jsonOutputPath, JSON.stringify(frontendConfig, null, 2));
    console.log(`✅ Generated Frontend Config: ${jsonOutputPath}`);

    // Append Details to Markdown
    mdContent += `\n\n## Contract Details\n`;
    
    for (const [key, data] of Object.entries(frontendConfig.contracts) as [string, any][]) {
        if (data.abi.length === 0) continue;
        
        mdContent += `\n### ${key}\n`;
        mdContent += `- **Address**: \`${data.address}\`\n`;
        mdContent += `- **Source**: ${CONTRACT_MAPPING[key] || "Unknown"}\n`;
        
        // List Write Functions
        const writeFuncs = data.abi.filter((x: any) => x.type === 'function' && (x.stateMutability !== 'view' && x.stateMutability !== 'pure'));
        if (writeFuncs.length > 0) {
            mdContent += `\n#### ✍️ Write Functions\n`;
            writeFuncs.forEach((f: any) => {
                const inputs = f.inputs.map((i: any) => `${i.type} ${i.name}`).join(', ');
                mdContent += `- \`${f.name}(${inputs})\`\n`;
            });
        }

        // List View Functions (Select few or all? All for now)
        const viewFuncs = data.abi.filter((x: any) => x.type === 'function' && (x.stateMutability === 'view' || x.stateMutability === 'pure'));
        if (viewFuncs.length > 0) {
            mdContent += `\n#### 🔍 View Functions\n`;
             viewFuncs.forEach((f: any) => {
                const inputs = f.inputs.map((i: any) => `${i.type} ${i.name}`).join(', ');
                const outputs = f.outputs.map((o: any) => `${o.type} ${o.name}`).join(', ');
                mdContent += `- \`${f.name}(${inputs}) -> (${outputs})\`\n`;
            });
        }
        
        // List Events
        const events = data.abi.filter((x: any) => x.type === 'event');
        if (events.length > 0) {
            mdContent += `\n#### 📡 Events\n`;
            events.forEach((e: any) => {
                 const inputs = e.inputs.map((i: any) => `${i.type} ${i.indexed ? 'indexed ' : ''}${i.name}`).join(', ');
                mdContent += `- \`event ${e.name}(${inputs})\`\n`;
            });
        }
        
        mdContent += `\n---\n`;
    }

    const mdOutputPath = path.join(OUTPUT_DIR, 'CONTRACTS.md');
    fs.writeFileSync(mdOutputPath, mdContent);
    console.log(`✅ Generated Documentation: ${mdOutputPath}`);
}

main().catch(console.error);

