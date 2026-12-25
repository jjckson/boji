# getboji.com 静态官网

中英文首页、品牌故事、Docs、Skills、Security 与 Privacy 共用 Astro 布局。官网使用自己的 pnpm 工作区、锁文件与本地字体。构建产物在 `website/dist/`，由现有 Nginx 按目录提供服务。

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

## 首页与影片《下一组》 / The Next Set

首屏在 `src/components/LaunchCover.astro`，按「为你，也为你的 AI 而生。」展示波吉玩偶、预约和短片入口。两张场景卡分别直达影片复盘章节与「只剩 20 分钟」互动。影片区保留「记录训练，是第一步。让你的 AI 参与训练，是下一步。」。已完成两组高位下拉，剩余 8 组。采纳建议后再做两组下拉和两组划船，今天跳过弯举，共记 6 组。保留原安排则记 10 组。交互使用浏览器内示例数据。其他标签保留减载、冲突与增量同步演示。

片尾和官网落款使用「为你，也为你的 AI 而生。」与英文 “Built for you and your AI.”。文案位于 `src/lib/brand.ts`，原始产品问题在 `/story/` 和 `/zh/story/`。更新片尾时同步核对播放器的无障碍摘要、`FilmSignoff.astro`、`src/media/boji-{en,zh}.jpg` 分享图和双语测试。

`src/components/FilmHero.astro` 根据路由选择 `src/media/workout-help-{en,zh}` 对应的 MP4 与 WebP。保留 16:9 画幅，海报为 960 × 540，网站视频为 1280 × 720、30 fps、H.264 + AAC，时长 27 秒，19.59 秒进入连接演示。替换影片时一起更新时长、海报、文字描述与 `scripts/validate-ui.mjs` 的播放检查。

触屏、小窗口、减少动态效果和浏览器报告的低速或省流量连接只加载海报，用户主动播放或跳转后才请求影片。语言切换常驻顶栏，影片在页面内播放，音量、全屏和章节可以独立控制。桌面预览默认静音，离开可视区自动暂停。发布后检查静态主机能返回正确的 `video/mp4` 和 `image/webp` 类型，并能用 HTTP 206 响应视频范围请求。可用 `BOJI_SITE_VALIDATION_DIR` 指定另一套截图目录。

片中高位下拉使用合成记录。中文界面来自 iOS 模拟器，英文界面按同一流程重绘。两个 Agent 都是本地测试身份，演示压缩了等待时间。配乐按埃里克·萨蒂 1888 年[《第一号吉姆诺佩迪》钢琴谱](https://imslp.org/wiki/3_Gymnop%C3%A9dies_(Satie%2C_Erik))第 3–10 小节重新渲染，节奏与淡出适配片长，未使用第三方录音。

## 维护入口

- `src/layouts/InstrumentLayout.astro`、`src/styles/` 和 `src/lib/motion.ts` 管理导航、BojiStyle 令牌与动效降级。
- `src/pages/` 提供十二个静态入口，内容和交互在 `src/views/`、`src/components/`。
- `scripts/sync-assets.mjs` 在开发与构建前复制原始图标、统计动作，并从工具目录生成公开技能入口与索引和兼容下载文件。
- `src/data/mcp-contract.json` 保存无范围限制的外部 Agent 通过 `tools/list` 获取的目录摘要。根目录网站测试用临时空数据库逐项比对注册名称、读写分类、必填和可选参数、返回说明。工具注册变化时同步更新目录和英文说明。
- `deploy/nginx-getboji.conf` 为既有静态路由与网关分流模板。
