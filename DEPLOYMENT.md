# Boji 自托管与云端部署指南

本文面向自托管部署与开源贡献者，介绍如何在 Linux 服务器（或本地 Mac + 反向代理）上部署波吉（Boji）资料服务、OAuth 2.1 + MCP 公网网关以及每日 SQLite 在线自动备份。

---

## 一、架构概览

```text
iPhone App  ──HTTPS──▶  Nginx / TLS ──▶  /phone/*  ──▶  boji-data (127.0.0.1:28787)
External Agent (MCP) ─▶  Nginx / TLS ──▶  /boji/*   ──▶  OAuth Gateway (127.0.0.1:28788) ──▶ boji-data
```

- **资料服务（`boji-data`）**：单体 Node.js（>= 24.15）+ 内置 SQLite（WAL 模式），存储多租户账号、训练/饮食/体重记录、附件照片与变更提案（`workout_proposals`）。
- **公网 MCP + OAuth 2.1 网关**：支持动态客户端注册、PKCE S256、一次性邀请链接与手机端确认审批。
- **零外部数据库依赖**：无需 Postgres 或 Redis，备份只需对 SQLite 执行在线快照与完整性校验。

---

## 二、快速启动（Docker Compose）

```bash
cp .env.example .env
# 按需填写域名、邮箱发信密钥等环境变量
docker compose up -d --build
```

---

## 三、Linux 生产部署（Node.js + systemd + Nginx）

### 1. 构建服务
```bash
pnpm install --frozen-lockfile
pnpm build
```

### 2. 配置 `boji-data.service`
将以下内容保存为 `/etc/systemd/system/boji-data.service`（运行用户建议独立的 `boji-service`）：

```ini
[Unit]
Description=Boji Data Service
After=network.target

[Service]
User=boji-service
WorkingDirectory=/opt/boji/app
Environment=BOJI_RUNTIME_DIR=/var/lib/boji
Environment=BOJI_HOST=127.0.0.1
Environment=BOJI_PORT=28787
Environment=BOJI_PUBLIC_ISSUER=https://your-domain.example/boji
ExecStart=/usr/bin/env node /opt/boji/app/dist/service/account-main.js
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
UMask=0077

[Install]
WantedBy=multi-user.target
```

### 3. Nginx 反向代理路由
对外仅暴露 HTTPS 入口：
- `/phone/` → 代理到 `http://127.0.0.1:28787`（iOS App 同步、账号登录/删除与变更提案确认）；
- `/boji/`、`/.well-known/oauth-protected-resource/boji/`、`/.well-known/oauth-authorization-server/boji` → 代理到 OAuth/MCP 网关（如 `http://127.0.0.1:28788`）；
- 建议对 `/boji/` 路由关闭访问日志，并传递 `X-Forwarded-For` / `X-Forwarded-Proto`。

### 4. 邮箱登录发信（可选）
若启用邮箱验证码登录，可通过环境变量 `BOJI_RESEND_API_KEY` 与 `BOJI_EMAIL_FROM` 配置，或将密钥 JSON 置于 `BOJI_EMAIL_CONFIG_FILE` 指定路径（权限 `0600`，切勿提交到仓库）。

---

## 四、每日 SQLite 在线自动备份（systemd timer）

仓库已内置面向单租户与多租户服务器的在线备份脚本 [`scripts/backup-server.ts`](scripts/backup-server.ts) 及 systemd 模板：
- [`docs/deployment/boji-backup.service`](docs/deployment/boji-backup.service)
- [`docs/deployment/boji-backup.timer`](docs/deployment/boji-backup.timer)

特性：
- 使用 SQLite 在线备份 API（`DatabaseSync` + `backup()`），**无需停服**，WAL 模式下完全一致；
- 自动发现并备份 `accounts.sqlite`、各租户 `workspace.sqlite`、`oauth.sqlite` 以及全部 `attachments/`；
- 对每个备份库执行 `PRAGMA integrity_check`，校验失败立即返回非零退出码；
- 备份目录权限 `0700`、数据库文件 `0600`，默认保留最近 `14` 天（可通过 `BOJI_BACKUP_KEEP_DAYS` 调整）。

### 安装与启用步骤
```bash
sudo mkdir -p /var/backups/boji-daily
sudo chown boji-service:boji-service /var/backups/boji-daily
sudo chmod 0700 /var/backups/boji-daily

sudo cp docs/deployment/boji-backup.service /etc/systemd/system/
sudo cp docs/deployment/boji-backup.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now boji-backup.timer

# 立即手测一次备份并查看结果
sudo systemctl start boji-backup.service
sudo ls -la /var/backups/boji-daily/
```

---

## 五、通过 SSH 隧道连接本机 Mac（个人单机模式）

如果希望数据仅留在个人 Mac 而通过公网服务器中转 MCP，先生成独立的专用隧道密钥 `~/.ssh/boji_tunnel_ed25519`，然后通过环境变量运行：

```bash
export BOJI_PUBLIC_SSH_HOST="your-server.example"
export BOJI_PUBLIC_DOMAIN="your-domain.example"
export BOJI_PUBLIC_ISSUER="https://your-domain.example/boji"
export BOJI_PUBLIC_ADMIN_KEY="$HOME/.ssh/your_admin_key"
export BOJI_PUBLIC_KNOWN_HOSTS="$HOME/.ssh/boji_public_known_hosts"

pnpm build
pnpm deploy:public-server
pnpm install:public
```
