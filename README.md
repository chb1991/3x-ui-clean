# 3X-UI Clean（纯净无广告版）

基于官方开源项目 [MHSanaei/3x-ui](https://github.com/MHSanaei/3x-ui) 构建的纯净无广告衍生版本（遵循 **GNU GPL v3.0** 协议）。

## 一、核心特性

1. **彻底移除推广广告与赞助组件（零远程广告请求、非 CSS 隐藏）**：
   - 物理移除后端 `internal/web/service/panel/sponsor.go` 对 `MHSanaei/sponsors` 的定时外发请求及 `/sponsors`、`/sponsors/logo/:name` 接口。
   - 物理移除前端登录页底部广告位、仪表盘横幅广告位、侧边栏“赞助商（Sponsors）”菜单与页面、快捷键搜索项、侧边栏顶部“捐赠（Donate）”外链、关联无用 CSS 规则、Vite 开发代理及 14 语种废弃翻译键。
2. **100% 保留官方核心功能与数据兼容**：
   - 不修改任何 SQLite / PostgreSQL 数据库表结构，完整保留 MCP、VLESS / REALITY / XTLS-Vision、Hysteria2、TUIC、Trojan、VMess、Shadowsocks-2022、入站管理、客户端与流量统计、订阅服务、Telegram Bot、本地监听及 Cloudflare Tunnel 兼容性。
   - 严格提取上游官方 Release 锁定的 **Xray-core** 版本并校验官方 `.dgst` SHA2-256 摘要，提取失败直接中止构建，绝不静默回退至旧版 Xray-core。
3. **接管面板与 CLI 自更新通道（防覆盖）**：
   - 面板内置在线更新（`panel.go`）与 `x-ui` 命令行菜单更新均指向 `chb1991/3x-ui-clean`，且 `update.sh` 完整兼容上游 v3.13.0 面板出口代理（`XUI_UPDATE_PROXY`），防止在面板点击更新后被覆盖回官方带广告版本。
4. **事务级安全升级、一致性热备与故障自动回滚**：
   - 升级前在持久化暂存目录预校验压缩包、二进制与 SHA256，停机完成 SQLite WAL 一致性全量备份后才替换二进制；升级后自动执行数据库迁移、服务与监听端口健康检查，任一步骤失败立即自动回滚恢复。

---

## 二、快速使用指南

### 1. 在线一键安装 / 现有面板无损切换为纯净版

> **v3.13.0 升级兼容性**　新安装包含 Xray-core v26.12.22。原位升级默认保留已有内核、MTG 和 Geo 数据，设置环境变量 `XUI_UPGRADE_RUNTIME_DEPS=1` 可同时更新。面板会迁移出站配置，旧内核可能失去多路复用。使用 XDRIVE 或 xmc 时，请协调通信两端同时更新。Trojan 和 Shadowsocks JSON 订阅要求客户端内核至少为 25.10.15。PostgreSQL 连接池需使用会话模式或直连。详见[上游升级说明](https://github.com/MHSanaei/3x-ui/releases/tag/v3.13.0)。

> **安全机制**：若检测到 `/etc/x-ui/x-ui.db` 已存在，脚本会**自动进入原位无损升级模式**，完整保留现有数据库、面板端口、监听地址、`webBasePath`、SSL 证书及所有节点！

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/chb1991/3x-ui-clean/main/scripts/install.sh)
```

或者直接执行升级脚本：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/chb1991/3x-ui-clean/main/scripts/update.sh)
```

### 2. 完全离线安装 / 离线升级

1. 从 [GitHub Releases](https://github.com/chb1991/3x-ui-clean/releases) 下载对应架构的离线完整包 `3x-ui-clean-vX.Y.Z-linux-amd64-offline.tar.gz`（或 `arm64`）及 `.sha256` 校验文件，上传至 VPS `/tmp`。
2. 在 VPS 上执行：

```bash
cd /tmp
sha256sum -c 3x-ui-clean-v*-linux-amd64-offline.tar.gz.sha256
tar -xzf 3x-ui-clean-v*-linux-amd64-offline.tar.gz
cd 3x-ui-clean-offline

# 全新安装或原位无损升级（自动识别是否已有 /etc/x-ui/x-ui.db）
bash scripts/install.sh --offline ./x-ui-linux-amd64.tar.gz
```

### 3. 备份与一键回滚

安装或升级后，`backup.sh` 与 `rollback.sh` 会自动安装至 `/usr/local/x-ui/scripts/`，并集成进 `x-ui` 命令：

```bash
# 创建一致性全量备份（保存至 /var/backups/x-ui/）
x-ui backup

# 停机刷新 WAL 后创建冷备份并在备份后自动重启
x-ui backup --stop-service --restart-after

# 交互式选择历史备份进行回滚（同时恢复旧版二进制与旧版数据库）
x-ui rollback

# 一键回滚至最近一次备份
x-ui rollback --latest
```

---

## 三、仓库目录结构

```text
3x-ui-clean/
├── .github/workflows/
│   ├── build-clean.yml           # 可复用核心构建（补丁、代码生成、前后端测试、静态编译与打包）
│   ├── e2e-clean.yml             # 可复用 E2E 测试（Debian 12/13 × AMD64/ARM64 全新安装、升级与回滚）
│   ├── safety-maintenance.yml    # 维护脚本语法、WAL 备份与失败回滚契约门禁
│   ├── ci-verify-patch.yml       # PR / 推送兼容性验证（与正式发布共用 build-clean / e2e-clean）
│   └── sync-and-release.yml      # 每日 02:00 UTC 自动检测官方稳定版，不兼容自动提 Issue，校验通过后发布 Latest
├── patches/
│   ├── PATCH_BASE                # callsites.patch 当前对应的上游基准 Tag
│   ├── remove-files.txt          # 物理移除的 11 个前后端广告/赞助专属文件清单
│   ├── callsites.patch           # 12 个调用点、样式和契约测试文件的最小化 --full-index 3-way 补丁
│   ├── apply-clean.sh            # 补丁应用（含浅克隆补齐）、上下文无关语义清理（CSS/Vite/OpenAPI/14 语种翻译）、冲突诊断与零广告门禁
│   ├── prepare-upstream.sh       # 完整历史克隆 + Tag 校验 + 调用 apply-clean.sh 统一入口
│   ├── xray-core.sh              # 严格提取上游锁定 Xray-core 版本与 SHA2-256 校验下载
│   ├── build-package.sh          # 静态 musl 编译、二进制检查、在线包与离线包封装
│   └── changelog-release.py      # 幂等写入 CHANGELOG-CLEAN.md 与校验和
├── scripts/
│   ├── install.sh                # 在线/离线二合一安装脚本（检测到现有 DB 自动转无损升级）
│   ├── update.sh                 # 事务级安全升级脚本（含预检、自动备份、健康检查、失败回滚）
│   ├── backup.sh                 # SQLite WAL 安全全量备份脚本
│   └── rollback.sh               # 交互式/自动一键回滚脚本
├── tests/
│   ├── patch-clone-modes.sh      # 完整/浅克隆/部分克隆补丁一致性回归测试
│   ├── runtime-smoke.sh          # 编译后真实二进制路由与零广告运行期冒烟测试
│   ├── maintenance-smoke.sh      # WAL 热备与失败守护测试
│   ├── debian13-migration-failure.sh # Debian 13 迁移失败自动回滚测试
│   ├── run-e2e.sh                # 宿主机端 Debian 12/13 systemd 容器 E2E 驱动
│   └── e2e/                      # 容器镜像定义、API 节点种子与升级回滚断言脚本
├── install.sh                    # 根目录安装入口（与 scripts/install.sh 保持字节一致）
├── update.sh                     # 根目录升级入口（与 scripts/update.sh 保持字节一致）
├── x-ui.sh                       # 纯净版 CLI 管理脚本（含 backup / rollback 子命令）
├── UPSTREAM_VERSION              # 当前已同步的官方稳定版 Tag
├── CHANGELOG-CLEAN.md            # GPL-3.0 合规修改记录与版本追踪
└── LICENSE                       # GNU General Public License v3.0
```

---

## 四、维护指南：重新生成最小化补丁（Regenerating the patch）

当上游新版改动了广告调用点附近上下文，导致 `git apply --3way` 出现真实语义冲突时，按以下步骤基于官方目标 Tag 重新生成最小化补丁（严禁直接用旧版完整文件覆盖新版）：

```bash
# 1. 完整克隆官方仓库并在目标 Tag 上建立工作树
git clone https://github.com/MHSanaei/3x-ui.git /tmp/3x-ui-upstream
git -C /tmp/3x-ui-upstream checkout vX.Y.Z

# 2. 移除专属广告文件并按 3-way 尝试应用旧补丁，手工解决冲突（保留所有上游新增功能）
while IFS= read -r f; do
  [[ -z "$f" || "$f" == \#* ]] && continue
  git -C /tmp/3x-ui-upstream rm -r -- "$f"
done < patches/remove-files.txt
git -C /tmp/3x-ui-upstream apply --3way /path/to/3x-ui-clean/patches/callsites.patch || true

# 3. 解决冲突并 git add 修改后的文件后，务必使用 --full-index 生成补丁
git -C /tmp/3x-ui-upstream diff --cached --diff-filter=M --full-index vX.Y.Z > patches/callsites.patch
echo "vX.Y.Z" > patches/PATCH_BASE

# 4. 运行跨克隆模式回归测试验证
bash tests/patch-clone-modes.sh vX.Y.Z
```

---

## 五、GPL-3.0 开源合规声明

本项目严格遵守 **GNU General Public License v3.0 (GPL-3.0)**：
- **上游原始项目**：[MHSanaei/3x-ui](https://github.com/MHSanaei/3x-ui)（版权归原作者 MHSanaei 及贡献者所有）。
- **修改内容声明**：每次构建均通过 [`patches/apply-clean.sh`](./patches/apply-clean.sh) 自动化应用，具体变更文件与日期记录于 [`CHANGELOG-CLEAN.md`](./CHANGELOG-CLEAN.md)。
- **完整对应源码（Corresponding Source）**：每个 GitHub Release 均随附打完补丁后的完整对应源码归档包 `3x-ui-clean-<tag>-source.tar.gz` 及其 SHA256 校验值。
