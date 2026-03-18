# 更新日志

所有重要的项目变更都会记录在这个文件中。

格式基于 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.0.0/)，
版本号遵循 [Semantic Versioning](https://semver.org/lang/zh-CN/)。

## [1.0.0] - 2024-01-XX

### 新增
- ✨ 完全平仓功能 (`closePosition`)
- ✨ 部分平仓功能 (`partiallyClosePosition`)
- ✨ Morpho 闪电贷集成
- ✨ 自动代币兑换支持
- ✨ 滑点保护机制
- ✨ 重入攻击防护
- ✨ 完整的事件记录
- 📚 完整的文档（README, API, EXAMPLES, SECURITY）
- 🧪 基础测试套件
- 📜 部署脚本

### 安全
- 🔒 重入保护（ReentrancyGuard）
- 🔒 访问控制验证
- 🔒 输入参数验证
- 🔒 溢出保护（Solidity 0.8.26+）

### 文档
- 📖 项目 README
- 📖 快速开始指南
- 📖 API 参考文档
- 📖 使用示例
- 📖 安全文档
- 📖 贡献指南

---

## [未发布]

### 计划中
- [ ] 支持更多闪电贷协议（Aave, dYdX）
- [ ] 批量平仓功能
- [ ] Gas 优化改进
- [ ] 更多测试覆盖
- [ ] 安全审计

---

**注意**: 版本号格式为 `[主版本号.次版本号.修订号]`

- **主版本号**: 不兼容的 API 修改
- **次版本号**: 向下兼容的功能性新增
- **修订号**: 向下兼容的问题修正


