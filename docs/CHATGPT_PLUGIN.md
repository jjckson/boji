# 波吉公开插件

本实现采用 OpenAI 支持的 Codex 兼容 ZIP。按个人开发者身份准备。公开插件与原有 Personal Agent 邀请使用独立的发行者、令牌库、工具清单和回调白名单。没有启用自动订阅。目录发现、用户安装、波吉授权、接收后台事件是四种独立状态。

## 本机验证

运行 `node --import tsx --test --test-concurrency=1 tests/chatgpt-*.test.ts`。测试使用本机端口、临时数据目录、测试邮件发送器和自动销毁的审核账号。无需个人凭据。

- `list_workouts` 限制在授权账号按训练日期排序的最近十次未归档记录。引用与当前账号的连接、训练和版本绑定。
- `get_workout_progress` 返回标准动作名、结构化进度和负荷。自定义名称降级为通用名称。未完成草稿不返回实际输入。
- `get_exercise_alternatives` 只查询内置动作库。
- `propose_workout_change` 批量删减后续空白组的提案需要用户在波吉确认。不开放直接修改、删除、自由文本记录、原始附件和通用查询接口。

用户可以在波吉撤销连接，也可从平台断开。访问令牌最长一小时，连接最长三十天，浏览器复用登录状态最长十五分钟。发信使用已配置的波吉登录服务，授权只匹配已绑定邮箱的账号，不新建个人账号。纯本地或未绑定邮箱的用户无法直接登录此公开插件。

## 包与审核

1. `node --import tsx scripts/prepare-chatgpt-review.ts` 在本机私有目录生成随机审核凭据和隔离训练。运行第二次不会覆盖原密码。仅把 `private-data/chatgpt-review/verifier.json` 通过私有通道放到运行环境，文件权限 0600。不要上传同目录的数据库、密码或个人记录。运行端会自行建立示例库。
2. `node scripts/package-chatgpt-plugin.mjs` 创建本地草稿。`node scripts/check-chatgpt-plugin.mjs` 检查包内容、公开 URL、图标、用例与凭据泄漏标志。草稿中的 Boji 是品牌占位，最终目录发布者应与个人验证身份一致。默认分类 Productivity 需要与后台分类核对。
3. 在[身份设置](https://platform.openai.com/settings/organization/general)完成个人身份验证后确认姓名展示。进入[提交门户](https://platform.openai.com/plugins)，使用个人开发者身份。根据控制台给出的域名挑战，在正确主机的 `/.well-known/openai-apps-challenge` 返回精确纯文本。不得覆盖其他有效验证。核准 OAuth 回调并扫描工具。
4. 审核人员在授权页选择 “Use a review account”，使用单独交给审核后台的账号和密码。无需手机、邮箱验证码或真实个人账号。仅在控制台专用凭据字段填入，不放到 ZIP、录像、工单或聊天中。
5. 用审核账号在实际 ChatGPT 中演示 5 个正常行为、3 个限制行为以及授权和撤销，核对真实工具调用，录制可访问的视频。用 `BOJI_VERIFIED_PUBLISHER` 指定通过验证的个人发布者，`BOJI_REVIEW_VIDEO_URL` 指定公开的无敏感内容的 HTTPS 视频地址。根据门户的分类可设置 `BOJI_PLUGIN_CATEGORY`。运行 `node scripts/package-chatgpt-plugin.mjs --release` 与 `node scripts/check-chatgpt-plugin.mjs --release --public`。后者只检查固定公开路径，不能替代控制台扫描或人工审核。
6. 后台检查发布范围、隐私文本、审核材料和所有声明后再提交。审核通过后需要另行发布。

## 部署条件

适用于运行 `service/account-main.ts` 的托管服务。验证实际进程、域名和账号数据库路径，切勿为了试连启动另一套指向空库的生产服务。当前入口仅在指定 `BOJI_CHATGPT_VIEWS` 时启动。该目录应包含经确认的双语页面、外部样式、脚本及资源，加载约定见 [launch.ts](../service/chatgpt/launch.ts)。没有批准的页面时保持未设置。使用原有 `BOJI_PUBLIC_ISSUER=https://getboji.com/boji` 和发信配置。

| 配置 | 用途 |
|---|---|
| BOJI_CHATGPT_PORT | 独立回环端口，默认 8791 |
| BOJI_CHATGPT_VIEWS | 已批准的授权页目录，不能来自用户上传目录 |
| BOJI_CHATGPT_REVIEW_VERIFIER | 审核验证文件绝对路径，缺省禁用审核登录 |
| BOJI_CHATGPT_CALLBACKS | 平台显示的完整回调白名单，逗号分隔，默认使用 ChatGPT 的标准回调。只允许匹配的 HTTPS 回调 |

[反向代理示例](deployment/chatgpt-plugin.nginx.conf)仅适合同机网关。确认转发不会落到旧邀请服务，保留现有网站和其他服务。网站支持、隐私、条款页面需在中英文路径均可访问。备份配置，先检查语法再重载。回滚时恢复代理配置、取消插件入口环境变量，保留原服务和授权库。

上线前运行 `node scripts/check-chatgpt-plugin.mjs --public`，逐项核对官网、域名、OAuth 回调和未登录的访问挑战。使用全新账号确认授权与断开，并验证手机查看、采纳、拒绝及继续训练后的版本冲突。

参考 [OpenAI 提交指南](https://developers.openai.com/plugins/deploy/submission)、[授权指南](https://developers.openai.com/plugins/build/auth)、[插件包配置](https://developers.openai.com/plugins/build/plugins)和[审核规则](https://developers.openai.com/plugins/plugin-guidelines)。
