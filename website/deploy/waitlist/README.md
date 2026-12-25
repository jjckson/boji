# 官网内测预约

中英文首页和品牌故事的 `#waitlist` 打开同一预约组件。表单将 JSON 提交到 `/api/waitlist`。仅邮箱必填。另存页面语言、首次预约时间，以及可用的渠道、素材和用户选填的 AI 意向与地区。重复提交返回相同结果，不验证邮箱归属，不发信，不创建 App 账号。

## 管理

在 HTTPS 官网访问 `/admin/waitlist`，使用独立的 boji 管理账号。每页 25 条，按首次预约时间倒序，显示 UTC+8。支持按邮箱、进度、来源或意向筛选，并导出筛选结果 CSV。邀请、安装和训练进度需人工确认。建议使用私人浏览窗口，结束后关闭窗口以清除浏览器缓存的 HTTP Basic 凭证。密码丢失时在服务器交互执行 `htpasswd -B -C 10 /etc/nginx/boji-waitlist.htpasswd boji`，保持文件为 root:www-data 0640，不把密码写入项目或命令行。

## 部署与数据

独立 Python 3 服务位于 `/opt/boji-waitlist/server.py`，由同目录源码中的 systemd 单元管理。Nginx 的 getboji.com 站点使用 routes.conf 中的三个精确匹配路径，通过 Unix socket 访问服务。预约、后台、匿名统计分别使用独立的限速区。生产站仅经 HTTPS 反代进入。修改前先备份实际配置，运行 nginx -t 后再 reload。

SQLite 文件位于 `/var/lib/boji-waitlist/waitlist.sqlite3`，与静态站和训练服务隔离。静态站备份不包含预约记录。备份请使用 SQLite 在线备份接口，保存在访问受限的目录。取消预约时核实申请邮箱，使用参数化查询删除该邮箱对应的 signups 行。网站回滚应保留服务和数据目录。
