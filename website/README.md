# getboji.com 静态官网

中英文首页、Docs、Skills、Security 与 Privacy 共用 Astro 布局。官网使用自己的 pnpm 工作区、锁文件与本地字体。构建产物在 `website/dist/`，由现有 Nginx 按目录提供服务。

## 本地开发与验收

在仓库根目录运行：

```sh
pnpm site:install
pnpm site:dev
```

```sh
pnpm site:build
pnpm --dir website check
pnpm build
pnpm test
node --import tsx scripts/validate-website-ui.ts
```

`pnpm site:preview` 可预览构建产物。浏览器验收脚本自建回环静态服务并关闭，截图写入 `validation/website-redesign/`。macOS 默认使用本机 Chrome，其他平台可安装 Playwright Chromium，或以 `PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` 指定 Chromium 路径。

## 维护入口

- `src/layouts/InstrumentLayout.astro`、`src/styles/` 和 `src/lib/motion.ts` 管理导航、BojiStyle 令牌与动效降级。
- `src/pages/` 提供十个静态入口，内容和交互在 `src/views/`、`src/components/`。
- `scripts/sync-assets.mjs` 在开发与构建前复制原始图标、统计动作，并从工具目录生成公开技能入口与索引和兼容下载文件。
- `src/data/mcp-contract.json` 保存无范围限制的外部 Agent 通过 `tools/list` 获取的目录摘要。根目录网站测试用临时空数据库逐项比对注册名称、读写分类、必填和可选参数、返回说明。工具注册变化时同步更新目录和英文说明。
- `deploy/nginx-getboji.conf` 为既有静态路由与网关分流模板。
