# aquamap-room-deploy

[《逃离塔科夫》地图助手 Aquamap](https://github.com/Watermiao1/Aquamap) 的**「房间联机」服务端**一键部署脚本。

服务端本体极轻量：**单进程 Node + 只有 `ws` 一个依赖、纯内存、无数据库、无账号**。
实测空载 **内存 58MB**，1 核 1G 的机器挂几百人没问题。

> 本仓库**只含服务端**，不含 Electron 客户端。客户端请去 [上游 Releases](https://github.com/Watermiao1/Aquamap/releases/latest) 下载。

---

## 一键安装

**三种方式都支持**——脚本会自动把 stdin 重绑到 `/dev/tty`，所以管道执行时交互向导照样能读键盘（真的没有终端时——cron/CI——会自动退化成非交互模式）：

```bash
# 方式 1：curl 管道
curl -fsSL https://raw.githubusercontent.com/azsummer/aquamap-room-deploy/main/install.sh | sudo bash

# 方式 2：wget 管道（机器上只有 wget 也行，脚本内部下载也兼容 wget）
wget -qO- https://raw.githubusercontent.com/azsummer/aquamap-room-deploy/main/install.sh | sudo bash

# 方式 3：先落盘再跑（最稳，便于自己看一遍脚本）
curl -fsSL -o /tmp/aq-install.sh https://raw.githubusercontent.com/azsummer/aquamap-room-deploy/main/install.sh && sudo bash /tmp/aq-install.sh
# 或
wget -O /tmp/aq-install.sh https://raw.githubusercontent.com/azsummer/aquamap-room-deploy/main/install.sh && sudo bash /tmp/aq-install.sh
```

> 走 `sudo bash`（而不是 `| bash` 之后再想办法提权）——脚本需要 root 权限改 systemd。

向导会问你：**端口**、**单房间人数上限**、**单 IP 连接上限**、**房间空置保留秒数**、**是否标注落盘**、**安装目录**，确认后自动完成：

1. 检测 Node（**没有就自动装** v22.20.0，走华为云/清华/npmmirror 镜像，不碰 apt）
2. 部署服务端到 `/opt/tarkov-room`
3. 装依赖（只有 `ws`）
4. 生成 systemd 服务 → **开机自启 + 崩溃自动重启**
5. 健康检查，并打印客户端该填什么

### 非交互安装

```bash
sudo bash /tmp/aq-install.sh --non-interactive --port 9000 --max-peers 24
```

### 全部参数

```bash
sudo bash install.sh --help
```

| 参数 | 默认 | 说明 |
|---|---|---|
| `--port N` | `8787` | 监听端口 |
| `--max-peers N` | `16` | 单房间人数上限 |
| `--max-conn N` | `8` | 单 IP 并发连接上限 |
| `--room-ttl N` | `600` | 房间空置后保留秒数（0=立即销毁） |
| `--dir PATH` | `/opt/tarkov-room` | 安装目录 |
| `--service-name NAME` | `tarkov-room` | systemd 服务名 |
| `--persist` / `--no-persist` | 落盘 | 标注是否写盘（重启不丢） |
| `--log-level L` | `info` | error / warn / info / debug |
| `--node-version V` | `22.20.0` | 自动安装的 Node 版本 |
| `-y, --non-interactive` | — | 全用默认值，不问问题 |

---

## 客户端怎么填

游戏里打开 Aquamap → **设置 → 房间（联机）**：

| 字段 | 值 |
|---|---|
| 服务器地址 | 你的公网 IP 或域名（脚本安装完会打印） |
| 端口 | 安装时选的端口（默认 `8787`；用 WSS 反代时填 `443`） |
| 房间号 | 队友之间约定的暗号 |
| 口令 | 可选；**房间号 + 口令一起哈希**，口令不同就是不同房间 |
| 昵称 | 地图上显示昵称的第一个字 |

WebSocket 路径固定 **`/ws`**，客户端支持 `ws://` 与 `wss://`。

> **云服务器记得放行安全组/防火墙的 TCP 端口**（默认 8787）。脚本只能装服务，改不了云平台安全组。

---

## 运维

```bash
systemctl status tarkov-room --no-pager   # 状态
journalctl -u tarkov-room -f              # 实时日志
systemctl restart tarkov-room             # 重启
curl http://127.0.0.1:8787/healthz        # 健康检查（JSON）
curl http://127.0.0.1:8787/                # 状态页：房间数 / 在线人数 / 内存
```

**改配置**：编辑 `/etc/systemd/system/tarkov-room.service` 里的 `Environment=`，然后

```bash
systemctl daemon-reload && systemctl restart tarkov-room
```

**改端口后别忘**：云安全组、防火墙（`ufw allow <port>/tcp` 或 `firewalld`），以及通知队友改客户端端口。

---

## 端到端自检（可选）

不用装 Electron 客户端也能验证联机链路：

```bash
# 本机自检
node scripts/verify-room.js ws://127.0.0.1:8787 测试房

# 公网/域名自检（WSS 也行）
node scripts/verify-room.js ws://<你的IP>:8787 测试房
node scripts/verify-room.js wss://room.example.com 测试房
```

PASS 判据：甲收到 `welcome`、乙收到 `welcome` 且 `peers` 含甲、甲收到 `peer-join`、心跳 `pong`。

---

## 卸载

```bash
sudo bash uninstall.sh                 # 停服务 + 删 unit，保留代码和 data/
sudo bash uninstall.sh --purge         # 连安装目录一起删
sudo bash uninstall.sh --purge --keep-data   # 删代码但保留标注数据
```

---

## 隐私

服务端**只转发**位置点、标注、昵称、勾选的任务——**不碰游戏日志、不碰截图**。
房间号在服务端是 **sha256**（客户端算好再发），服务端不存明文，日志只打前 6 位，反代的 access log 也不会泄露房间名。

---

## 数据来源与许可

- 服务端源码：[@Watermiao1/Aquamap](https://github.com/Watermiao1/Aquamap) 的 `server/` 目录（MIT），本仓库原样收录以便离线部署
- 上游基于 [@NepPure/tarkov-offline-map](https://github.com/NepPure/tarkov-offline-map) 二次开发
- 本仓库的安装脚本同样以 **MIT** 发布，见 [LICENSE](LICENSE)
- 地图/任务数据版权归原作者与 [tarkov.dev](https://tarkov.dev)；本仓库不含游戏资源
