#!/usr/bin/env bash
# ============================================================
# mysql_restore.sh —— 从 .sql.gz 备份恢复数据库
# 设计原则：恢复是不可逆操作，所以每一步都先校验再执行
#   1. 文件存在、非空、gzip 完整
#   2. 目标库存在性检查
#   3. 除非加 -y，否则必须人工输入 yes 确认
# 账号说明：备份账号 backup_user 只有 SELECT，恢复要做 CREATE/INSERT/DROP，
#   所以恢复必须用有写权限的账号（默认 root，走本机 socket）。
# 用法：
#   sudo ./mysql_restore.sh -f /var/backups/mysql/ops_demo_20261209_020000.sql.gz -d ops_demo
#   sudo ./mysql_restore.sh -f xxx.sql.gz -d ops_demo -y     # 跳过确认（仅限自动化）
#   sudo RESTORE_PASS='root密码' ./mysql_restore.sh -f ...   # root 设了密码时
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

ENV_FILE=""
BACKUP_FILE=""
TARGET_DB=""
ASSUME_YES="no"

usage() {
  cat <<'EOF'
用法: mysql_restore.sh -f 备份文件 -d 目标库 [-c 配置文件] [-y]

  -f 备份文件（.sql.gz 或 .sql）
  -d 目标数据库名（备份里若是 --all-databases，则不需要本参数）
  -c 配置文件路径（默认 conf/backup.env）
  -y 跳过交互确认
  -h 显示本帮助
EOF
}

while getopts ":f:d:c:yh" opt; do
  case "$opt" in
    f) BACKUP_FILE="$OPTARG" ;;
    d) TARGET_DB="$OPTARG" ;;
    c) ENV_FILE="$OPTARG" ;;
    y) ASSUME_YES="yes" ;;
    h) usage; exit 0 ;;
    :) die "选项 -$OPTARG 需要参数值" 1 ;;
    \?) die "未知选项 -$OPTARG" 1 ;;
  esac
done

[ -n "$BACKUP_FILE" ] || die "未指定备份文件，用 -h 看用法" 1
[ -f "$BACKUP_FILE" ] || die "备份文件不存在：$BACKUP_FILE" 1
[ -s "$BACKUP_FILE" ] || die "备份文件为空：$BACKUP_FILE" 1

ENV_FILE="${ENV_FILE:-$SCRIPT_DIR/../conf/backup.env}"
[ -f "$ENV_FILE" ] || die "配置文件不存在：$ENV_FILE" 1

perm="$(stat -c '%a' "$ENV_FILE")"
[ "$perm" = "600" ] || die "配置文件权限应为 600，当前为 $perm，请执行：chmod 600 $ENV_FILE" 1

# shellcheck disable=SC1090
source "$ENV_FILE"

: "${DB_HOST:=127.0.0.1}"
: "${DB_PORT:=3306}"
: "${DB_USER:?配置文件缺少 DB_USER}"
: "${DB_PASS:?配置文件缺少 DB_PASS}"

# 恢复要用「有写权限」的账号，不能用只读的备份账号
# 默认 root + 本机 socket（所以脚本要用 sudo 跑）；root 有密码时用 RESTORE_PASS 传入
RESTORE_USER="${RESTORE_USER:-root}"
RESTORE_PASS="${RESTORE_PASS:-${MYSQL_PWD:-}}"

if [ "$RESTORE_USER" = "root" ] && [ "$(id -u)" != "0" ] && [ -z "$RESTORE_PASS" ]; then
  die "恢复需要写权限账号：请用 sudo 执行，或设置 RESTORE_USER / RESTORE_PASS" 1
fi

require_cmd mysql gzip

# 根据扩展名决定解压方式；gzip 先做完整性校验，坏文件直接拦下
case "$BACKUP_FILE" in
  *.gz)
    gzip -t "$BACKUP_FILE" 2>/dev/null || die "gzip 校验失败，文件可能损坏：$BACKUP_FILE" 1
    UNZIP_CMD=(gzip -dc)
    ;;
  *.sql)
    UNZIP_CMD=(cat)
    ;;
  *)
    die "只支持 .sql 或 .sql.gz 文件" 1
    ;;
esac

# 目标库存在性检查：不存在就提示先建库，避免 mysql 报一个看不懂的错
if [ -n "$TARGET_DB" ]; then
  exists="$(
    MYSQL_PWD="$RESTORE_PASS" mysql --no-defaults --user="$RESTORE_USER" \
      --batch --skip-column-names \
      -e "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='${TARGET_DB}'" \
      2>/tmp/restore_err.$$
  )" || {
    err="$(cat /tmp/restore_err.$$ 2>/dev/null || true)"
    rm -f "/tmp/restore_err.$$"
    die "连不上数据库，请检查 RESTORE_USER / RESTORE_PASS：$err" 1
  }
  rm -f "/tmp/restore_err.$$"
  if [ -z "$exists" ]; then
    die "目标库 ${TARGET_DB} 不存在，请先执行：CREATE DATABASE ${TARGET_DB} DEFAULT CHARSET utf8mb4;" 1
  fi
fi

log_warn "即将把 $BACKUP_FILE 以 $RESTORE_USER 身份导入到 ${TARGET_DB:-（备份内的全部库）}"
if [ "$ASSUME_YES" != "yes" ]; then
  printf '确认继续请输入 yes（其它任意输入将取消）：'
  read -r answer
  [ "$answer" = "yes" ] || die "已取消，未做任何改动" 1
fi

# 导入：解压后直接喂给 mysql
# --default-character-set=utf8mb4 防止中文变问号
if [ -n "$TARGET_DB" ]; then
  MYSQL_PWD="$RESTORE_PASS" "${UNZIP_CMD[@]}" "$BACKUP_FILE" \
    | MYSQL_PWD="$RESTORE_PASS" mysql --no-defaults \
        --user="$RESTORE_USER" --default-character-set=utf8mb4 "$TARGET_DB"
else
  MYSQL_PWD="$RESTORE_PASS" "${UNZIP_CMD[@]}" "$BACKUP_FILE" \
    | MYSQL_PWD="$RESTORE_PASS" mysql --no-defaults \
        --user="$RESTORE_USER" --default-character-set=utf8mb4
fi

log_info "恢复完成，建议抽查数据：SELECT COUNT(*) FROM <表名>;"
exit 0