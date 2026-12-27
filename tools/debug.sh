#!/bin/bash
# Missho:M の詳しい記録を始める・やめる。Missho:M の開き直しは要らない
#   tools/debug.sh on    始める
#   tools/debug.sh off   やめて、詳しい記録のファイルも消す
set -euo pipefail
SWITCH="$HOME/Library/Application Support/MisshoReceiver/debug"
DETAIL="$HOME/Library/Logs/MisshoReceiver.debug.jsonl"
case "${1:-}" in
  on)
    mkdir -p "$(dirname "$SWITCH")"
    echo on > "$SWITCH"
    echo "詳しい記録を始めました（コピーの先頭も残ります）" ;;
  off)
    rm -f "$SWITCH" "$DETAIL"
    echo "詳しい記録をやめ、ファイルを消しました" ;;
  *)
    if [ -f "$SWITCH" ]; then echo "今はオン"; else echo "今はオフ"; fi
    echo "使い方: tools/debug.sh on | off" ;;
esac
