#!/usr/bin/env bash
#
# Aquamap 房间联机服务端 · 一键安装脚本
# ---------------------------------------------------------------------------
# 用法：
#   bash install.sh                  # 交互式安装（推荐）
#   bash install.sh --non-interactive --port 8787
#   bash install.sh --port 9000 --max-peers 24 --no-persist --dir /srv/room
#
# 支持：Debian/Ubuntu/CentOS/Alpine（只要 systemd 或 OpenRC + bash）
# 做的事：检测并安装 Node（>=20）→ 部署服务端 → 生成开机自启 → 健康检查
#
# 服务端来源：github.com/Watermiao1/Aquamap 的 server/ 子目录（MIT）
# 本脚本仓库：github.com/azsummer/aquamap-room-deploy
# ---------------------------------------------------------------------------
set -Eeuo pipefail

# ---------- 默认值 ----------
PORT=8787
MAX_ROOM_PEERS=16
MAX_CONN_PER_IP=8
ROOM_TTL=600
PERSIST=1
INSTALL_DIR=/opt/tarkov-room
SERVICE_NAME=tarkov-room
NODE_VERSION=22.20.0
NODE_PREFIX=/usr/local/node22
LOG_LEVEL=info
NON_INTERACTIVE=0
REPO="${AQUAMAP_ROOM_REPO:-azsummer/aquamap-room-deploy}"

# ---------- 输出 ----------
if [ -t 1 ]; then
  B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; C=$'\033[36m'; N=$'\033[0m'
else
  B=''; G=''; Y=''; R=''; C=''; N=''
fi
info() { printf '%s[i]%s %s\n' "$C" "$N" "$*"; }
ok()   { printf '%s[✓]%s %s\n' "$G" "$N" "$*"; }
warn() { printf '%s[!]%s %s\n' "$Y" "$N" "$*"; }
die()  { printf '%s[x]%s %s\n' "$R" "$N" "$*" >&2; exit 1; }

# ---------- 参数 ----------
while [ $# -gt 0 ]; do
  case "$1" in
    --port)            PORT="${2:?}"; shift 2 ;;
    --max-peers)       MAX_ROOM_PEERS="${2:?}"; shift 2 ;;
    --max-conn)        MAX_CONN_PER_IP="${2:?}"; shift 2 ;;
    --room-ttl)        ROOM_TTL="${2:?}"; shift 2 ;;
    --dir)             INSTALL_DIR="${2:?}"; shift 2 ;;
    --service-name)    SERVICE_NAME="${2:?}"; shift 2 ;;
    --node-version)    NODE_VERSION="${2:?}"; shift 2 ;;
    --log-level)       LOG_LEVEL="${2:?}"; shift 2 ;;
    --persist)         PERSIST=1; shift ;;
    --no-persist)      PERSIST=0; shift ;;
    --non-interactive|-y|--yes) NON_INTERACTIVE=1; shift ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      echo
      echo "参数："
      echo "  --port N          监听端口（默认 $PORT）"
      echo "  --max-peers N     单房间人数上限（默认 $MAX_ROOM_PEERS）"
      echo "  --max-conn N      单 IP 并发连接上限（默认 $MAX_CONN_PER_IP）"
      echo "  --room-ttl N      房间空置保留秒数（默认 $ROOM_TTL，0=立即销毁）"
      echo "  --dir PATH        安装目录（默认 $INSTALL_DIR）"
      echo "  --persist         标注落盘，重启不丢（默认）"
      echo "  --no-persist      纯内存模式"
      echo "  --log-level L     error|warn|info|debug（默认 info）"
      echo "  -y, --non-interactive  全用默认值，不问问题"
      exit 0 ;;
    *) die "未知参数：$1（用 --help 看用法）" ;;
  esac
done

# ---------- 允许 curl|bash / wget -O - | bash ----------
# 管道执行时 bash 的 stdin 是管道（不是终端），交互向导的 read 会读到脚本内容或 EOF。
# 有 /dev/tty 就把它重绑成 stdin；真的没有终端（cron / CI）则自动退化为非交互模式。
if [ ! -t 0 ]; then
  if exec 3</dev/tty 2>/dev/null; then
    exec <&3 3<&-
  else
    NON_INTERACTIVE=1
  fi
fi

# ---------- 前置检查 ----------
[ "$(id -u)" -eq 0 ] || die "请用 root 运行（sudo bash install.sh）"
if command -v curl >/dev/null 2>&1; then
  fetch() { curl -fsSL -m "${2:-180}" "$1" -o "$3"; }
  probe() { curl -fsS -m "${2:-8}" "$1"; }
elif command -v wget >/dev/null 2>&1; then
  fetch() { wget -q --timeout="${2:-180}" -O "$3" "$1"; }
  probe() { wget -q --timeout="${2:-8}" -O - "$1"; }
else
  die "缺少 curl 或 wget，请先安装其一：apt install -y curl"
fi

OS=$(uname -s)
[ "$OS" = "Linux" ] || die "本脚本只支持 Linux（当前：$OS）"
command -v systemctl >/dev/null || die "缺少 systemd，无法配置开机自启"

# ---------- 交互引导 ----------
if [ "$NON_INTERACTIVE" -eq 0 ]; then
  echo
  printf '%s=== Aquamap 房间联机服务端 · 安装向导 ===%s\n' "$B" "$N"
  echo "（直接回车用括号里的默认值）"
  echo

  read -rp "监听端口 ($PORT): " _v; PORT="${_v:-$PORT}"
  read -rp "单房间人数上限 ($MAX_ROOM_PEERS): " _v; MAX_ROOM_PEERS="${_v:-$MAX_ROOM_PEERS}"
  read -rp "单 IP 并发连接上限 ($MAX_CONN_PER_IP): " _v; MAX_CONN_PER_IP="${_v:-$MAX_CONN_PER_IP}"
  read -rp "房间空置保留秒数，0=立即销毁 ($ROOM_TTL): " _v; ROOM_TTL="${_v:-$ROOM_TTL}"

  if [ "$PERSIST" -eq 1 ]; then
    read -rp "标注落盘（重启不丢）？[Y/n]: " _v
    case "${_v:-y}" in [Nn]*) PERSIST=0 ;; *) PERSIST=1 ;; esac
  else
    read -rp "标注落盘（重启不丢）？[y/N]: " _v
    case "${_v:-n}" in [Yy]*) PERSIST=1 ;; *) PERSIST=0 ;; esac
  fi

  read -rp "安装目录 ($INSTALL_DIR): " _v; INSTALL_DIR="${_v:-$INSTALL_DIR}"
  echo
  printf '%s将按以下配置安装：%s\n' "$B" "$N"
  echo "  端口        : $PORT"
  echo "  每房人数    : $MAX_ROOM_PEERS"
  echo "  单IP连接数  : $MAX_CONN_PER_IP"
  echo "  房间保留    : ${ROOM_TTL}s"
  echo "  标注落盘    : $([ "$PERSIST" -eq 1 ] && echo 开 || echo 关)"
  echo "  安装目录    : $INSTALL_DIR"
  echo "  服务名      : $SERVICE_NAME"
  echo
  read -rp "确认安装？[Y/n]: " _v
  case "${_v:-y}" in [Nn]*) die "已取消" ;; esac
fi

# 校验参数
case "$PORT" in ''|*[!0-9]*) die "端口必须是数字" ;; esac
[ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || die "端口必须在 1-65535 之间"
case "$MAX_ROOM_PEERS" in ''|*[!0-9]*) die "人数上限必须是数字" ;; esac
case "$MAX_CONN_PER_IP" in ''|*[!0-9]*) die "单IP连接数必须是数字" ;; esac

# ---------- 1. Node ----------
need_node=1
if command -v node >/dev/null 2>&1; then
  ver=$(node -v | sed 's/^v//; s/\..*//')
  if [ "${ver:-0}" -ge 20 ]; then
    need_node=0
    ok "已有 Node $(node -v)（满足 >=20）"
  else
    warn "已有 Node $(node -v) 版本过低（需 >=20），将另装 v$NODE_VERSION"
  fi
fi

if [ "$need_node" -eq 1 ]; then
  arch=$(uname -m)
  case "$arch" in
    x86_64|amd64) node_arch=x64 ;;
    aarch64|arm64) node_arch=arm64 ;;
    *) die "不支持的架构：$arch" ;;
  esac
  tarball="node-v${NODE_VERSION}-linux-${node_arch}.tar.xz"
  info "安装 Node v$NODE_VERSION ($node_arch)…"
  tmp=$(mktemp -d)
  got=0
  for base in \
    "https://repo.huaweicloud.com/nodejs/v${NODE_VERSION}" \
    "https://mirrors.tuna.tsinghua.edu.cn/nodejs-release/v${NODE_VERSION}" \
    "https://npmmirror.com/mirrors/node/v${NODE_VERSION}" \
    "https://nodejs.org/dist/v${NODE_VERSION}"; do
    info "  尝试 $base"
    if fetch "$base/$tarball" 240 "$tmp/node.tar.xz"; then got=1; break; fi
  done
  [ "$got" -eq 1 ] || die "Node 下载失败，请手动安装 Node >=20 后重跑"
  mkdir -p "$(dirname "$NODE_PREFIX")"
  rm -rf "$NODE_PREFIX" "${NODE_PREFIX%.*}-v${NODE_VERSION}-linux-${node_arch}"
  tar xJf "$tmp/node.tar.xz" -C "$(dirname "$NODE_PREFIX")"
  mv "$(dirname "$NODE_PREFIX")/node-v${NODE_VERSION}-linux-${node_arch}" "$NODE_PREFIX"
  rm -rf "$tmp"
  for b in node npm npx; do ln -sf "$NODE_PREFIX/bin/$b" "/usr/local/bin/$b"; done
  ok "Node $(node -v) 装到 $NODE_PREFIX"
fi
NODE_BIN=$(command -v node)
[ -n "$NODE_BIN" ] || die "找不到 node"
ok "使用 Node：$NODE_BIN ($(node -v))"

# ---------- 2. 部署服务端代码 ----------
mkdir -p "$INSTALL_DIR"
SRC_DIR=""
# 优先用脚本同目录的 server/
if [ -f "$(dirname "$0")/server/server.js" ]; then
  SRC_DIR="$(cd "$(dirname "$0")/server" && pwd)"
  info "使用本地 server/ 目录：$SRC_DIR"
else
  info "下载服务端代码（$REPO）…"
  tmp=$(mktemp -d)
  got=0
  for url in \
    "https://github.com/${REPO}/archive/refs/heads/main.tar.gz" \
    "https://ghfast.top/https://github.com/${REPO}/archive/refs/heads/main.tar.gz" \
    "https://gh-proxy.com/https://github.com/${REPO}/archive/refs/heads/main.tar.gz"; do
    info "  尝试 $url"
    if fetch "$url" 180 "$tmp/repo.tar.gz"; then got=1; break; fi
  done
  [ "$got" -eq 1 ] || die "服务端代码下载失败（网络受限？）可先 git clone 本仓库再运行 bash install.sh"
  tar xzf "$tmp/repo.tar.gz" -C "$tmp"
  SRC_DIR=$(find "$tmp" -maxdepth 2 -type d -name server | head -1)
  [ -n "$SRC_DIR" ] && [ -f "$SRC_DIR/server.js" ] || die "下载包里没找到 server/ 目录"
  info "已解压到 $SRC_DIR"
fi

info "复制服务端文件到 $INSTALL_DIR…"
for f in server.js protocol.js package.json package-lock.json; do
  [ -f "$SRC_DIR/$f" ] && cp -f "$SRC_DIR/$f" "$INSTALL_DIR/"
done
[ -f "$INSTALL_DIR/server.js" ] || die "复制失败：缺少 server.js"
mkdir -p "$INSTALL_DIR/data"

# ---------- 3. 依赖（只有 ws） ----------
info "安装依赖（ws）…"
( cd "$INSTALL_DIR" && npm ci --omit=dev --registry=https://registry.npmmirror.com --no-audit --no-fund >/dev/null 2>&1 ) \
  || npm install --omit=dev --registry=https://registry.npmmirror.com --no-audit --no-fund --prefix "$INSTALL_DIR" >/dev/null 2>&1 \
  || die "依赖安装失败"
[ -d "$INSTALL_DIR/node_modules/ws" ] || die "依赖安装后缺少 ws 模块"
ok "依赖就绪"

# ---------- 4. systemd 服务 ----------
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
info "写入 systemd 服务：$SERVICE_FILE"
cat > "$SERVICE_FILE" <<UNIT
[Unit]
Description=Aquamap Room Server (Tarkov map co-op, port ${PORT})
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
Environment=NODE_ENV=production
Environment=HOST=0.0.0.0
Environment=PORT=${PORT}
Environment=MAX_ROOM_PEERS=${MAX_ROOM_PEERS}
Environment=MAX_CONN_PER_IP=${MAX_CONN_PER_IP}
Environment=ROOM_TTL=${ROOM_TTL}
Environment=PERSIST=${PERSIST}
Environment=DATA_DIR=${INSTALL_DIR}/data
Environment=LOG_LEVEL=${LOG_LEVEL}
ExecStart=${NODE_BIN} server.js
Restart=always
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT

# 已存在同名服务则先停
if systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
  systemctl stop "$SERVICE_NAME" || true
fi

systemctl daemon-reload
systemctl enable --now "$SERVICE_NAME" >/dev/null 2>&1 || die "服务启动失败，查看：journalctl -u $SERVICE_NAME -n 40"
ok "服务已设为开机自启并启动"

# ---------- 5. 健康检查 ----------
info "健康检查…"
healthy=0
for i in $(seq 1 20); do
  sleep 1
  if body=$(probe "http://127.0.0.1:${PORT}/healthz" 5 2>/dev/null); then
    healthy=1; break
  fi
done
if [ "$healthy" -eq 1 ]; then
  ok "自检通过：$body"
else
  warn "健康检查未通过，查看日志：journalctl -u $SERVICE_NAME -n 50 --no-pager"
fi

# ---------- 6. 打印客户端填法 ----------
PUBIP=$(probe https://ipinfo.io/ip 8 2>/dev/null || probe https://api.ipify.org 8 2>/dev/null || echo "<你的公网IP>")
echo
printf '%s════════ 安装完成 ════════%s\n' "$G" "$N"
echo "服务名   : $SERVICE_NAME（已开机自启）"
echo "安装目录 : $INSTALL_DIR"
echo "监听     : 0.0.0.0:$PORT"
echo
printf '%s在 Aquamap 客户端「设置 → 房间（联机）」里填：%s\n' "$B" "$N"
echo "  服务器地址 : ${PUBIP}"
echo "  端口       : ${PORT}"
echo "  房间号     : 你们约定的暗号"
echo "  口令       : 可选（房间号+口令一起哈希）"
echo "  昵称       : 你的名字"
echo
echo "常用运维："
echo "  看状态   : systemctl status $SERVICE_NAME --no-pager"
echo "  看日志   : journalctl -u $SERVICE_NAME -f"
echo "  重启     : systemctl restart $SERVICE_NAME"
echo "  改配置   : 编辑 /etc/systemd/system/${SERVICE_NAME}.service 后 systemctl daemon-reload && systemctl restart $SERVICE_NAME"
echo "  卸载     : bash uninstall.sh --service-name $SERVICE_NAME --dir $INSTALL_DIR"
echo
echo "状态页   : http://${PUBIP}:${PORT}/   健康检查: /healthz   WebSocket: /ws"
if [ "$healthy" -eq 0 ]; then
  warn "服务未通过自检，先看日志再排查；若是云服务器，记得在安全组放行 TCP $PORT"
fi