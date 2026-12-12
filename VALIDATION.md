# 测试与验证说明

本文汇总波吉（Boji）服务端、MCP 协议、官网契约与 iOS 原生端的自动化测试与验证入口，便于本地开发与 CI 回归检查。

---

## 一、后端、MCP 与官网契约测试

```bash
# TypeScript 类型检查与编译
pnpm build

# 全量后端测试（含多租户账号、OAuth 2.1、MCP 工具、变更提案、配额限流、在线备份与官网工具契约）
pnpm test

# 静态官网构建
pnpm site:build
```

---

## 二、iOS 纯逻辑单测（无需启动模拟器）

以下脚本会直接编译生产代码中的纯逻辑模块与合成 SwiftData 容器并运行断言：

```bash
# 训练完成、灵动岛命令日志、智能休息、3-Way 合并、Agent 变更摘要与离线恢复
python3 scripts/validate-workout-logic.py

# 训练计划、日历热力、报告、力竭表盘与课前简报
python3 scripts/validate-plan-logic.py

# Apple Watch 心率节流、会话同步与旧版数据兼容
python3 scripts/validate-watch-logic.py
```

---

## 三、iOS 全目标编译验证

```bash
# 验证 iOS App + Live Activity Widget + Apple Watch 三个目标
xcodebuild -project ios/Boji.xcodeproj -scheme Boji \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

如需真机签名构建，请先复制 `ios/LocalSigning.xcconfig.example` 为 `ios/LocalSigning.xcconfig`（已加入 `.gitignore`），填入你自己的 Apple Developer Team ID 后在 Xcode 或命令行构建。

---

## 四、端到端与 UI 自动化脚本

`package.json` 中提供了按模块拆分的验证命令（例如 `validate:training-ui`、`validate:plan-ui`、`validate:sync-ui`、`validate:account-ui`、`validate:backup`），均使用临时隔离目录与合成数据，不会触碰真实个人数据库。
