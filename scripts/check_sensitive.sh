#!/bin/bash
# 只检查 Git 索引，日志只列文件名，不回显匹配的值。
set -euo pipefail
cd "$(dirname "$0")/.."

files="$(git ls-files -- ':(glob)**/.env' ':(glob)**/.env.*' ':(glob)**/.ssh/**' \
    ':(glob)**/.workbuddy/**' ':(glob)**/设置.txt' ':(glob)**/gpu-hosts.json*' \
    ':(glob)**/id_rsa' ':(glob)**/id_ed25519' '*.pem' '*.p12' '*.p8' '*.key')"
if [[ -n "$files" ]]; then
    echo "发现本地配置或密钥文件，请检查以下路径：" >&2
    echo "$files" >&2
    exit 1
fi

if git grep --cached -IlE \
    -e '-----BEGIN ([A-Z0-9]+ )?PRIVATE KEY-----' \
    -e '(github_pat_|gh[pousr]_|tskey-|sk-|xox[baprs]-)[A-Za-z0-9_-]{16,}|AKIA[A-Z0-9]{16}' \
    -e '[/]Users/[^/[:space:]]+/|[/]home/[^/[:space:]]+/|tail[0-9a-f]{6,}\.ts\.net' \
    -e '100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[1-9][0-9]{0,2}([^0-9]|$)' \
    --; then
    echo "发现疑似凭据、个人目录或私有节点地址，请检查以上文件。" >&2
    exit 1
else
    # git grep 返回 1 表示没有匹配，其他错误必须让 CI 失败。
    status=$?
    if [[ $status -ne 1 ]]; then exit "$status"; fi
fi
echo "已通过基础敏感信息检查。"
