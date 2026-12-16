#!/usr/bin/env bash
# 空のフォルダを削除するスクリプト
# 使い方:
#   ./remove_empty_dirs.sh            # TVREC_CLEAN_ROOT（未設定ならカレントディレクトリ）以下を対象
#   ./remove_empty_dirs.sh DIR        # 指定ディレクトリ以下を対象
#   ./remove_empty_dirs.sh -n [DIR]   # 削除せず対象を表示するだけ（ドライラン）
#
# ・サブフォルダも含めて再帰的に調べる
# ・空のサブフォルダしか入っていないフォルダも、中身を消した結果空になれば削除される
# ・隠しファイル（.DS_Store など）が入っているフォルダは空とみなさない
# ・指定したディレクトリ自体は削除しない

set -euo pipefail

script_dir="$(dirname "$(realpath "$0")")"
# shellcheck source=_load_config.sh
source "${script_dir}/_load_config.sh"
load_config "${TVREC_CONFIG:-${script_dir}/config.env}"

dry_run=false
if [[ "${1:-}" == "-n" ]]; then
    dry_run=true
    shift
fi

# 優先順位: 引数 > 環境変数 TVREC_CLEAN_ROOT > カレントディレクトリ
target="${1:-${TVREC_CLEAN_ROOT:-.}}"

if [[ ! -d "$target" ]]; then
    echo "エラー: '$target' はディレクトリではありません" >&2
    exit 1
fi

if $dry_run; then
    echo "[ドライラン] ${target} 以下の削除対象の空フォルダ:"
    # -depth で深い階層から順に表示（実際の削除順と同じ）
    find "$target" -mindepth 1 -depth -type d -empty -print
    echo "（空フォルダだけを含むフォルダは、実行時に連鎖的に削除される場合があります）"
else
    # -delete は深い階層から処理するため、空になった親フォルダも続けて削除される
    count=$(find "$target" -mindepth 1 -type d -empty -print -delete | tee /dev/stderr | wc -l)
    echo "削除したフォルダ数: $count"
fi
