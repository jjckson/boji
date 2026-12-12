# TestFlight 与 App Store 发布清单

更新：2026-10-22。本文记录从开发签名走向 TestFlight 分发需要的配置与步骤。脚本和配置已在仓库中，**实际归档和上传需要在登录了 Apple Developer 账号的 Mac 上由人执行**；本轮没有上传。

## 已准备好的内容

| 项目 | 位置 | 说明 |
| --- | --- | --- |
| 归档脚本 | `scripts/archive-ios.sh` | 重新生成工程后用 Release 归档并上传；`--no-upload` 只导出 IPA |
| 导出配置 | `ios/ExportOptions.plist` | `app-store-connect` + 自动签名 + 上传符号；团队 `<YOUR_TEAM_ID>` |
| 权限文件 | `ios/Boji/Boji.entitlements` | HealthKit 与 Sign in with Apple；由 `scripts/generate-xcode-project.py` 写入 `CODE_SIGN_ENTITLEMENTS` |
| 隐私清单 | `ios/Boji/PrivacyInfo.xcprivacy` | 声明健身、健康、照片、用户标识与邮箱地址五类资料，用于 App 功能，不追踪 |
| 用途说明 | `ios/Boji/Info.plist` | 相机、相册、本地网络、Apple 健康读写 |
| 出口合规 | `ios/Boji/Info.plist` | `ITSAppUsesNonExemptEncryption = false`（只用系统 TLS） |

## 发布前要做的事

1. **开发者账号**：Sign in with Apple 与 TestFlight 需要付费的 Apple Developer Program；免费个人团队不能用。复制 `ios/LocalSigning.xcconfig.example` 为 `ios/LocalSigning.xcconfig` 并填入你自己的 `DEVELOPMENT_TEAM`，同时将 `ios/ExportOptions.plist` 中的 `YOUR_TEAM_ID` 替换为实际团队 ID。
2. **App ID 能力**：在 developer.apple.com 为 `com.jakksey.boji.fitness` 打开 HealthKit 与 Sign in with Apple；`-allowProvisioningUpdates` 会自动更新描述文件。Widget 扩展 `com.jakksey.boji.fitness.widgets` 不需要额外能力。
3. **App Store Connect**：新建 App（名称「波吉」，主要语言简体中文，Bundle ID 同上），填写隐私政策网址与「App 隐私」问卷；问卷内容应与 `PrivacyInfo.xcprivacy` 一致。
4. **版本号**：`MARKETING_VERSION` 在 `scripts/generate-xcode-project.py` 的 `common` 里（当前 0.1.0）；构建号用 `--build-number` 传入或让 App Store Connect 自动管理（`manageAppVersionAndBuildNumber`）。
5. **托管服务**：TestFlight 用户没有自己的 Mac 服务时，需要 `pnpm server:hosted` 部署在 HTTPS 域名后，并把地址写进 App 内「波吉账号」页的默认值或引导文案。本机 `.local` 地址只在 Debug 构建允许。
6. **审核说明**：在 App Review 备注里说明 Agent 功能通过用户自己的 ChatGPT / Claude 使用，App 内不含聊天；提供一个测试账号（Apple 登录可用审核员自己的 Apple ID）。HealthKit 用途说明要与实际行为一致（写入训练、读取体重与心率）。

## 执行

```sh
scripts/archive-ios.sh
```

或先本地验证不上传：

```sh
scripts/archive-ios.sh --no-upload
```

归档成功后在 App Store Connect › TestFlight 等待处理，添加内部测试员即可安装；外部测试需要提交 Beta App Review。

## 已验证

- `xcodebuild -configuration Release -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO`：见 `VALIDATION.md` 当日记录。
- 模拟器 Debug 构建通过。

## 未验证

- 真实归档、签名与上传（需要账号与二次验证）。
- HealthKit 写入在真机上的授权弹窗与「健康」App 中的显示。
- Sign in with Apple 在真机与审核环境的完整流程。
