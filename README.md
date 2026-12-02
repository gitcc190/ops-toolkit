# ops-toolkit

> 一套自己写的运维小工具集：Shell 与 Python 双实现，统一日志格式，能打成镜像随处跑。

日常运维里那些重复动作——查磁盘、扒日志、备份库、看进程、批量执行——每次都临时敲一遍命令，
下次还得翻历史记录。这个仓库把它们沉淀成脚本：**有参数、有日志、有退出码、有使用说明**。

## 功能列表

| 工具 | 语言 | 一句话说明 |
|---|---|---|
| `disk_alert.sh` | Shell | 磁盘使用率超阈值告警，退出码 3 表示触发 |
| `nginx_top_ip.sh` | Shell | access.log 访问量 Top N 的客户端 IP |
| `nginx_status_code.sh` | Shell | 按状态码统计分布，单独提示 5xx 占比 |
| `mysql_backup.sh` | Shell | mysqldump 一致性备份 + gzip + 自动清理 N 天前 |
| `mysql_restore.sh` | Shell | 恢复前先校验文件与目标库，默认要求人工确认 |
| `disk_monitor.py` | Python | 磁盘监控，支持 JSON 输出与 webhook 告警 |
| `log_analyzer.py` | Python | 日志分析，支持 `--top` `--status` `--since` |
| `proc_guard.py` | Python | 进程守护，挂掉自动拉起并记录次数 |
| `batch_ssh.py` | Python | paramiko 并发批量执行命令 |

## 快速开始

```bash
git clone https://github.com/gitcc190/ops-toolkit.git
cd ops-toolkit

# 1. 给脚本执行权限
chmod +x scripts/*.sh docker/entrypoint.sh

# 2. 跑第一个工具：磁盘告警（不需要任何配置）
./scripts/disk_alert.sh -t 80
echo "退出码：$?"        # 3 表示有分区超阈值，0 表示正常

# 3. 用仓库自带的样例日志试日志分析
./scripts/nginx_top_ip.sh -n 5 -f samples/access.log
python3 python/log_analyzer.py samples/access.log --top 5

# 4. 用 Docker 跑（不用在本机装任何依赖）
docker build -t ops-toolkit:0.1.0 -f docker/Dockerfile .
docker run --rm -v "$PWD/samples:/logs:ro" ops-toolkit:0.1.0 top_ip -f /logs/access.log -n 5
```

MySQL 备份需要先准备配置：

```bash
cp conf/backup.env.example conf/backup.env
chmod 600 conf/backup.env          # 脚本会检查，不是 600 直接拒绝执行
vi conf/backup.env                 # 填 DB_USER / DB_PASS / DB_NAME
./scripts/mysql_backup.sh -c conf/backup.env
```

## 目录结构

```
ops-toolkit/
├── README.md
├── LICENSE
├── .gitignore
├── .dockerignore
├── scripts/                    Shell 工具
│   ├── lib/common.sh           公共函数：日志、die、require_cmd
│   ├── disk_alert.sh
│   ├── nginx_top_ip.sh
│   ├── nginx_status_code.sh
│   ├── mysql_backup.sh
│   └── mysql_restore.sh
├── python/                     Python 工具
│   ├── disk_monitor.py
│   ├── log_analyzer.py
│   ├── proc_guard.py
│   └── batch_ssh.py
├── docker/
│   ├── Dockerfile
│   └── entrypoint.sh           容器入口，按子命令分发
├── conf/
│   ├── ops-toolkit.cron        crontab 示例
│   ├── ops-toolkit.service     systemd 服务单元
│   ├── ops-toolkit.timer       systemd 定时器
│   └── backup.env.example      配置模板（不含真实密码）
├── samples/
│   └── access.log              造的假日志，用于演示
└── docs/
    ├── usage.md                每个工具的参数说明
    └── troubleshooting.md      踩坑记录
```

## 设计取舍

### 1. 为什么同一个「磁盘告警」写了 Shell 和 Python 两个版本

不是为了凑数。两者适用场景不同：

| | `disk_alert.sh` | `disk_monitor.py` |
|---|---|---|
| 依赖 | 只需 `df` `awk`，裸机也能跑 | 需要 Python 3 |
| 启动开销 | 毫秒级，适合 cron 每 5 分钟跑 | 百毫秒级 |
| 告警方式 | 只输出到 stdout/stderr，靠 cron 邮件或日志采集 | 可直接 POST webhook |
| 输出 | 人类可读文本 | 可 `--json` 给别的程序消费 |
| 跨平台 | 只能在 Linux | 思路可移植到 Windows |

结论：**定时巡检用 Shell 版，需要接入告警平台用 Python 版**。

### 2. 为什么统一退出码

| 码 | 含义 |
|---|---|
| 0 | 正常 |
| 1 | 参数错误 / 未预期错误 |
| 2 | 依赖缺失 |
| 3 | 检查项触发告警 |
| 4 | 放弃（仅 `proc_guard.py`） |

`3` 这个约定很关键：磁盘超阈值不是"脚本出错"，而是"检查出问题了"。
把它和真正的错误区分开，cron 或 Jenkins 才能正确判断——否则每次告警都会被当成脚本故障。

### 3. 为什么日志格式统一成 `时间 [级别] 消息`

```
2026-12-09 02:00:01 [INFO ] 开始备份：数据库 ops_demo -> /var/backups/mysql/ops_demo_20261209_020001.sql.gz
2026-12-09 02:00:03 [INFO ] 备份完成，文件大小 1.2M
```

好处很直接：

- `grep '\[ERROR\]' *.log` 就能捞出所有错误，不用记每个脚本各自的格式；
- 要接 ELK / Loki 时，正则写一次就够；
- 时间戳带秒且可排序，多脚本日志 `sort` 后就是一条时间线。

### 4. 为什么密码必须放 `backup.env` 且权限 600

脚本会显式检查配置文件权限，不是 600 直接 `die`。原因：备份配置文件一旦被组内其他用户读到，
等于把数据库密码交出去了。这条检查是在防"三个月后接手的人随手 `chmod 644`"。

同时密码通过 `MYSQL_PWD` 环境变量传给 `mysqldump`，而不是 `-p密码`。
后者会出现在 `ps aux` 里，同机器任何用户都能看到。

### 5. 容器里的磁盘使用率和宿主机不一样，这是设计而非 bug

容器有自己的挂载命名空间。`df` 在容器里只能看到容器的 overlay 文件系统，看不到宿主机的真实磁盘。

所以：**容器的磁盘巡检只能看容器自己**。要监控宿主机磁盘，应该在宿主机上跑 cron，或者用 `node-exporter` 这类工具。

## 踩坑记录

完整版见 [docs/troubleshooting.md](docs/troubleshooting.md)，这里挑四条最典型的：

1. **`df` 用 `-h` 解析会翻车**：`df -h` 的容量列带单位（`19G`），awk 比大小会按字符串比较，
   `100%` 反而小于 `9%`。必须用 `df -P` 拿纯数字列，再去掉 `%` 转数值。
2. **`mysqldump` 成功但备份是空的**：管道 `| gzip` 时，mysqldump 的失败不会传给整个管道
   （`$?` 只取最后一个命令）。所以必须开 `pipefail`，再叠加上"文件非空 + `gzip -t`"两道校验。
3. **`pgrep -f` 会匹配到自己**：用 `pgrep -f 'sleep 300'` 做进程检测时，守护脚本自己的
   命令行里就含这串字符，导致永远判定"进程在"，守护形同虚设。应该用 `pgrep -x 进程名`。
4. **cron 里脚本跑不起来**：cron 的 `PATH` 只有 `/usr/bin:/bin`，
   `mysqldump` 在 `/usr/local/mysql/bin` 时就会 "command not found"。要么写绝对路径，要么在 crontab 顶部补 `PATH=`。

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
