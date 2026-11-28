#!/usr/bin/env bash
# ============================================================================
# dsh-boot.sh — DeepSeek Harness 一键启动（自举版）
#
# 镜像里不需要预装任何东西。首次运行会把 Node + DSH 装进挂载
# （Node 约 50 MB，DSH 约 1 GB；需要容器能联网）。
#
# 状态目录永远在挂载上，API Key / 会话不会因容器重建丢失。
#
# 用法：
#   bash dsh-boot.sh              启动（默认本机端口 13080）
#   bash dsh-boot.sh 13081        指定本机端口
#   bash dsh-boot.sh --status
#   bash dsh-boot.sh --stop
#   bash dsh-boot.sh --force      强制重启
# ============================================================================
set -uo pipefail

: "${DSH_PVC:=/home/jovyan/bishe}"
export DSH_HOME="${DSH_HOME_OVERRIDE:-$DSH_PVC/.dsh-state}"
LOG="$DSH_HOME/web.log"
NODE_VER="24.9.0"
DSH_VER="0.2.2-rc.5"

ACTION="start"; LOCAL_PORT="13080"; FORCE=""
for a in "${@:-}"; do
  case "$a" in
    --stop) ACTION="stop" ;;
    --status) ACTION="status" ;;
    --force) FORCE="1" ;;
    "") ;;
    *) LOCAL_PORT="$a" ;;
  esac
done

svc_ok() { curl -s -o /dev/null --max-time 3 http://127.0.0.1:3080/ 2>/dev/null; }
pids()   { pgrep -f '/node_modules/\.bin/dsh web ' 2>/dev/null || true; }

kill_all() {
  local p
  for p in $(pids); do kill "$p" 2>/dev/null; done
  for _ in $(seq 1 10); do [ -z "$(pids)" ] && return 0; sleep 1; done
  for p in $(pids); do kill -9 "$p" 2>/dev/null; done
  sleep 1
}

find_node() {
  local d
  for d in /usr/local/node-v$NODE_VER-linux-x64/bin /opt/node/bin \
           "$DSH_PVC/.dsh-node/node-v$NODE_VER-linux-x64/bin"; do
    [ -x "$d/node" ] && { echo "$d"; return 0; }
  done
  command -v node >/dev/null 2>&1 && { dirname "$(command -v node)"; return 0; }
  return 1
}

find_dsh() {
  local d
  for d in /opt/dsh/node_modules/.bin "$DSH_PVC/.dsh-app/node_modules/.bin"; do
    [ -x "$d/dsh" ] && { echo "$d"; return 0; }
  done
  command -v dsh >/dev/null 2>&1 && { dirname "$(command -v dsh)"; return 0; }
  return 1
}

install_node() {
  local dest="$DSH_PVC/.dsh-node" dl="$DSH_PVC/.dsh-downloads"
  local dir="node-v$NODE_VER-linux-x64"
  mkdir -p "$dest" "$dl"
  [ -d "$dest/$dir" ] && return 0

  echo "[setup] installing Node v$NODE_VER (~50 MB) ..."
  cd "$dl" || return 1

  # .tar.gz needs only tar+gzip (always present); .tar.xz needs xz, often absent.
  if [ -d "$dest/$dir" ]; then return 0; fi
  if [ -f "$dir.tar.gz" ] || curl -fsLO "https://nodejs.org/dist/v$NODE_VER/$dir.tar.gz"; then
    if tar -xzf "$dir.tar.gz" -C "$dest" 2>/dev/null; then
      echo "[setup] Node ready"
      return 0
    fi
  fi

  # fall back to .tar.xz only if xz exists
  if command -v xz >/dev/null 2>&1; then
    [ -f "$dir.tar.xz" ] || curl -fsLO "https://nodejs.org/dist/v$NODE_VER/$dir.tar.xz" || return 1
    tar -xJf "$dir.tar.xz" -C "$dest" && { echo "[setup] Node ready"; return 0; }
  fi

  echo "[error] could not install Node. Install xz-utils in the image, or add it manually:" >&2
  echo "        apt-get install -y xz-utils" >&2
  return 1
}

install_dsh() {
  local nb; nb=$(find_node) || return 1
  echo "[setup] installing DeepSeek Harness to PVC (~1 GB, several minutes) ..."
  export PATH="$nb:$PATH"
  mkdir -p "$DSH_PVC/.dsh-app"
  npm install --prefix "$DSH_PVC/.dsh-app" "@deepseek-ai/dsh@$DSH_VER" 2>&1 | tail -4
  [ -x "$DSH_PVC/.dsh-app/node_modules/.bin/dsh" ] || return 1
  echo "[setup] DSH ready"
}

case "$ACTION" in
  stop)
    svc_ok && kill_all
    echo "[stop] DSH stopped"
    exit 0 ;;
  status)
    echo "node   : $(find_node || echo NOT FOUND)"
    echo "dsh    : $(find_dsh || echo NOT FOUND)"
    echo "home   : $DSH_HOME"
    echo "procs  : $(pids | wc -l)"
    if svc_ok; then echo "service: alive (HTTP 401 = ok, token required)"
    else echo "service: down"; fi
    exit 0 ;;
esac

# ---------------- 自举 ----------------
if [ -z "$(find_node || true)" ]; then
  install_node || exit 1
fi
if [ -z "$(find_dsh || true)" ]; then
  install_dsh || exit 1
fi

NODE_BIN=$(find_node) && DSH_BIN=$(find_dsh)
export PATH="$NODE_BIN:$DSH_BIN:$PATH"
mkdir -p "$DSH_HOME" && chmod 700 "$DSH_HOME" 2>/dev/null || true

# ---------------- 复用 ----------------
if svc_ok && [ -z "$FORCE" ]; then
  TOKEN=$(grep -o 'token=[A-Za-z0-9_-]\+' "$LOG" 2>/dev/null | tail -n1 | cut -d= -f2)
  echo "[info] DSH is running, reusing"
  if [ -n "$TOKEN" ]; then
    echo ""
    echo "=================================================="
    echo " http://127.0.0.1:$LOCAL_PORT/?token=$TOKEN"
    echo "=================================================="
    exit 0
  fi
  echo "[warn] no token in log; restarting" >&2
fi

# ---------------- 清理残留 ----------------
[ -n "$(pids)" ] && { echo "[info] clearing stale process"; kill_all; }

# ---------------- 修工作区 ----------------
if [ -f "$DSH_HOME/storages/workspace.json" ]; then
  python3 - "$DSH_HOME/storages/workspace.json" "$DSH_PVC" <<'PY' 2>/dev/null || true
import json, sys, os, tempfile
ws, target = sys.argv[1], sys.argv[2]
try:
    with open(ws, encoding="utf-8") as f: data = json.load(f)
except Exception: sys.exit(0)
tables = (data.get("tables") or {}).get("workspaces") or {}
ch = []
for wid, rec in tables.items():
    p = rec.get("path", "")
    if p and not p.startswith(target):
        rec["path"] = target
        rec["title"] = os.path.basename(target.rstrip("/"))
        ch.append((wid, p))
if ch:
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(ws))
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
    os.replace(tmp, ws)
    for wid, old in ch: print("[ws] %s: %s -> %s" % (wid[:8], old, target))
PY
fi

# ---------------- 代理 ----------------
if ss -ltn 2>/dev/null | grep -q '127.0.0.1:17890'; then
  export HTTP_PROXY=http://127.0.0.1:17890 HTTPS_PROXY=http://127.0.0.1:17890
  export http_proxy="$HTTP_PROXY" https_proxy="$HTTPS_PROXY"
fi

# ---------------- 启动 ----------------
echo "[info] starting DSH ..."
: > "$LOG"
cd "$DSH_PVC" 2>/dev/null || cd /
setsid nohup "$DSH_BIN/dsh" web --no-open --host 127.0.0.1 --port 3080 \
    >> "$LOG" 2>&1 < /dev/null &
disown

TOKEN=""
for _ in $(seq 1 60); do
  TOKEN=$(grep -o 'token=[A-Za-z0-9_-]\+' "$LOG" 2>/dev/null | tail -n1 | cut -d= -f2)
  [ -n "$TOKEN" ] && break
  sleep 1
done

if [ -z "$TOKEN" ]; then
  echo "[error] no token within 60s. Log tail:" >&2
  tail -n 25 "$LOG" >&2
  exit 1
fi

echo ""
echo "=================================================="
echo " http://127.0.0.1:$LOCAL_PORT/?token=$TOKEN"
echo "=================================================="
