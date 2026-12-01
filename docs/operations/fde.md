# CMS 快速迭代

源码仓库负责构建镜像，bootstrap 运行平台底座。指定服务更新需要 Bash、Docker Compose V2和已有 `.env`。

在 `.env` 的 `BUSINESS_EXTENSIONS` 中启用 `g2rain-agent,g2rain-cms`，首次按常规流程执行 `./pull.sh`、`./start.sh`。已有安装保留其他业务扩展。每次修改后构建独立标签的镜像，推荐包含提交号，再推送到仓库；私有仓库先执行 `docker login`。

```bash
./update.sh --service g2rain-cms --image registry.example.com/g2rain-cms:dev-abc123
./update.sh --service g2rain-cms-app --image registry.example.com/g2rain-cms-app:dev-def456
# 从 docker save 归档加载，不访问镜像仓库
./update.sh --service g2rain-cms --archive ./cms.tar.gz --image g2rain/g2rain-cms:dev-abc123
# 使用已有本地镜像
./update.sh --service g2rain-cms
```

指定服务必须已启用，也可通过 `--business g2rain-cms` 临时追加。只重建目标服务，不构建、不启动依赖、不删除数据，等待健康检查最多 300 秒。更新有短暂中断。指定镜像成功后写回现有 `.env` 的镜像变量（例如 `CMS_IMAGE`），后续 start/update 继续使用它。不新增镜像环境文件。终端不要导出同名镜像变量，以免覆盖 `.env`。

失败时不自动回退，原 `.env` 保留，但容器可能已使用失败版本。检查目标容器日志，并确认数据库兼容性后显式回退：

```bash
./update.sh --service g2rain-cms --rollback
```

失败更新恢复失败前的镜像；成功更新恢复上一版镜像。回退通过后把旧镜像 ID 写回 `.env`。部署记录位于 `.deployments/`，记录时间、实际镜像 ID、旧镜像 ID 和结果；不要清理需回退的镜像。该命令不恢复数据库、配置文件或业务数据。数据库迁移需单独执行，旧版本不兼容时不得直接回退。连续回退只在最近两个版本间切换。

健康检查后还应验证 CMS 登录、页面、业务数据和 Agent 调用。前后端不兼容修改须安排维护窗口并协调更新。活动期间不要同时执行其他启停脚本或修改 `.env`。异常终止留下 `.deployments/update.lock` 时，先核对实际状态再移除锁。

原有全栈及位置参数更新保持兼容，仍需事先准备镜像；部署记录和回退仅覆盖新的 `--service` 模式。
