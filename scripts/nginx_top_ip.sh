#!/usr/bin/env bash
# ============================================================
# nginx_top_ip.sh —— 统计 Nginx access.log 访问量最高的 IP
# 原理：combined 格式第一列就是客户端 IP
# 1. awk 取出第一列
# 2. sort 排序（让相同 IP 相邻）
# 3. uniq -c 数每行出现次数
# 4. sort -rn 按次数倒序
# 5. head -n 取前 N
# 用法：
# ./nginx_top_ip.sh /var/log/nginx/access.log
# ./nginx_top_ip.sh -n 20 -f access.log
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

TOP=10
LOG_FILE=""

usage() {
cat <<'EOF'
用法: nginx_top_ip.sh [-n 数量] [-f 日志文件]

-n 显示前几名，默认 10
-f Nginx access.log 路径（也可作为第一个位置参数给出）
-h 显示本帮助
EOF
}

while getopts ":n:f:h" opt; do
case "$opt" in
n) TOP="$OPTARG" ;;
f) LOG_FILE="$OPTARG" ;;
h) usage; exit 0 ;;
:) die "选项 -$OPTARG 需要参数值" 1 ;;
?) die "未知选项 -$OPTARG" 1 ;;
esac
done
shift $((OPTIND - 1))
# 位置参数优先被当作日志文件，兼容 ./nginx_top_ip.sh access.log 这种写法
LOG_FILE="${LOG_FILE:-${1:-}}"

# 修正：校验 TOP 是纯数字
case "$TOP" in
""|*[!0-9]*) die "数量必须是整数，收到：$TOP" 1 ;;
esac

[ -n "$LOG_FILE" ] || die "未指定日志文件，用 -h 看用法" 1
[ -r "$LOG_FILE" ] || die "日志文件不存在或不可读：$LOG_FILE" 1

require_cmd awk sort uniq head

log_info "分析文件：$LOG_FILE"

# 常见异常行（空行、以 # 开头的注释）用 NF>=1 与 !/^#/ 过滤掉
printf '%s\n' "$(awk 'NF >= 1 && !/^#/ { print $1 }' "$LOG_FILE" \
| sort \
| uniq -c \
| sort -rn \
| head -n "$TOP")" \
| awk '{ printf "%2d. %-16s %s 次\n", NR, $2, $1 }'

exit 0
