#!/usr/bin/env bash
#
# Aquamap 房间联机服务端 · 卸载脚本
# ---------------------------------------------------------------------------
#   bash uninstall.sh                                   # 停服务+删 unit，保留代码与数据
#   bash uninstall.sh --purge                           # 连代码目录一起删
#   bash uninstall.sh --purge --keep-data               # 删代码但保留 data/（标注落盘）
#   bash uninstall.sh --service-name foo --dir /srv/foo
# ---------------------------------------------------------------------------
set -Eeuo pipefail

SERVICE_NAME=tarkov-room
INSTALL_DIR=/opt/tarkov-room
PURGE=0
KEEP_DATA=0
NON_INTERACTIVE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --service-name) SERVICE_NAME="${2:?}"; shift 2 ;;
    --dir)          INSTALL_DIR="${2:?}"; shift 2 ;;
    --purge)        PURGE=1; shift ;;
    --keep-data)    KEEP_DATA=1; shift ;;
    -y|--yes|--non-interactive) NON_INTERACTIVE=1; shift ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 1 ;;
  esac
done

[ "$(id -u)" -eq 0 ] || { echo "请用 root 运行" >&2; exit 1; }

echo "将执行："
echo "  停止并禁用服务 : $SERVICE_NAME"
echo "  删除 unit 文件 : /etc/systemd/system/${SERVICE_NAME}.service"
[ "$PURGE" -eq 1 ] && echo "  删除安装目录   : $INSTALL_DIR $([ "$KEEP_DATA" -eq 1 ] && echo '（保留 data/）')"
echo

if [ "$NON_INTERACTIVE" -eq 0 ]; then
  read -rp "确认？[y/N]: " _v
  case "${_v:-n}" in [Yy]*) ;; *) echo "已取消"; exit 0 ;; esac
fi

if systemctl list-unit-files 2>/dev/null | grep -q "^${SERVICE_NAME}.service"; then
  systemctl disable --now "$SERVICE_NAME" >/dev/null 2>&1 || true
fi
rm -f "/etc/systemd/system/${SERVICE_NAME}.service"
systemctl daemon-reload
echo "[✓] 服务已移除（$SERVICE_NAME）"

if [ "$PURGE" -eq 1 ]; then
  if [ "$KEEP_DATA" -eq 1 ] && [ -d "$INSTALL_DIR/data" ]; then
    tmp=$(mktemp -d)
    cp -a "$INSTALL_DIR/data" "$tmp/data"
    rm -rf "$INSTALL_DIR"
    mkdir -p "$INSTALL_DIR"
    mv "$tmp/data" "$INSTALL_DIR/data"
    rmdir "$tmp"
    echo "[✓] 代码已删除，保留 $INSTALL_DIR/data"
  else
    rm -rf "$INSTALL_DIR"
    echo "[✓] 安装目录已删除：$INSTALL_DIR"
  fi
fi
echo "完成。"
