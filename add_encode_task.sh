#!/bin/bash
# 録画TSファイルを Amatsukaze のエンコードキューに追加するスクリプト
#
# 使い方:
#   ./add_encode_task.sh <TSファイル>
#
# TSファイルが入っているフォルダ名ごとにプロファイルを対応表で管理する。
# 未登録のフォルダは端末から実行したときだけ選択を求め、結果を対応表に記録する。
#
# 設定はすべて環境変数（TVREC_*）で指定する。スクリプトと同じ場所の
# config.env（または TVREC_CONFIG で指定したファイル）にも書ける。
# 項目の一覧は config.env.example を参照。
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "使い方: $0 <TSファイル>" >&2
    exit 1
fi

script_dir="$(dirname "$(realpath "$0")")"
# shellcheck source=_load_config.sh
source "${script_dir}/_load_config.sh"
load_config "${TVREC_CONFIG:-${script_dir}/config.env}"

# ===== 設定（環境変数 > config.env > 既定値） =====
AMATSUKAZE_DIR="${TVREC_AMATSUKAZE_DIR:-$HOME/Amatsukaze}"
ADDTASK="${TVREC_ADDTASK:-${AMATSUKAZE_DIR}/exe_files/AmatsukazeAddTask}"
ENCODED_ROOT="${TVREC_ENCODED_ROOT:-}"
SERVER_HOST="${TVREC_SERVER_HOST:-127.0.0.1}"
SERVER_PORT="${TVREC_SERVER_PORT:-32768}"
PRIORITY="${TVREC_PRIORITY:-3}"

# フォルダ名 → プロファイル の対応表
map_file="${TVREC_FOLDER_PROFILES:-${script_dir}/folder_profiles.tsv}"
lock_file="${map_file}.lock"

# 選択肢として出すプロファイル（TVREC_PROFILES に「|」区切りで指定）
profiles=()
IFS='|' read -r -a _raw_profiles <<< "${TVREC_PROFILES:-}"
for p in "${_raw_profiles[@]}"; do
    [[ -n "$p" ]] && profiles+=("$p")
done

# Enterだけ押したとき／対話できないときに使うプロファイルの番号（1始まり）
default_no="${TVREC_DEFAULT_PROFILE:-1}"

# 「処理しない」を選んだときに対応表へ書く値
SKIP="SKIP"

# ===== 設定チェック =====
if [[ -z "$ENCODED_ROOT" ]]; then
    echo "エラー: TVREC_ENCODED_ROOT（エンコード後の出力先）が設定されていません" >&2
    exit 1
fi
if (( ${#profiles[@]} == 0 )); then
    echo "エラー: TVREC_PROFILES（プロファイル名を「|」区切り）が設定されていません" >&2
    exit 1
fi
if ! [[ "$default_no" =~ ^[0-9]+$ ]] || (( default_no < 1 || default_no > ${#profiles[@]} )); then
    echo "エラー: TVREC_DEFAULT_PROFILE は 1〜${#profiles[@]} の番号で指定してください（現在: ${default_no}）" >&2
    exit 1
fi
default_index=$((default_no - 1))

# ===== 関数 =====

# 対応表からフォルダ名を検索（同じフォルダが複数行あれば最後の行を採用）
lookup_profile() {
    awk -F'\t' -v d="$1" 'NR > 1 && $1 == d { p = $2 } END { if (p != "") print p }' "$map_file"
}

# 対応表に1行追記（同時実行されても行が混ざらないようにロック）
record_profile() {
    (
        flock 9
        printf '%s\t%s\t%s\n' "$1" "$2" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$map_file"
    ) 9> "$lock_file"
}

# 端末でプロファイルを選ばせる。選んだプロファイル名を標準出力に返す
ask_profile() {
    local ans
    {
        echo "フォルダ「$1」は未登録です。使用するプロファイルを選んでください："
        for i in "${!profiles[@]}"; do
            printf '  %d) %s\n' $((i + 1)) "${profiles[$i]}"
        done
        echo "  0) 処理しない（このフォルダは今後もスキップ）"
    } >&2

    while true; do
        read -r -u 3 -p "番号 [0-${#profiles[@]}]（Enterで $((default_index + 1))）: " ans
        ans="${ans:-$((default_index + 1))}"
        if [[ "$ans" == "0" ]]; then
            echo "$SKIP"
            return 0
        fi
        if [[ "$ans" =~ ^[0-9]+$ ]] && (( ans >= 1 && ans <= ${#profiles[@]} )); then
            echo "${profiles[$((ans - 1))]}"
            return 0
        fi
        echo "0〜${#profiles[@]} の番号を入力してください。" >&2
    done
}

# ===== 本体 =====

src="$(realpath "$1")"

# 1. TSファイルが入っているフォルダ名を取得
dir_name="$(basename "$(dirname "$src")")"

# 対応表がなければヘッダー付きで作る
if [[ ! -f "$map_file" ]]; then
    mkdir -p "$(dirname "$map_file")"
    printf 'folder\tprofile\tregistered_at\n' > "$map_file"
fi

# 2. 対応表からプロファイルを決定。未登録なら聞いて記録する
profile="$(lookup_profile "$dir_name")"

if [[ -z "$profile" ]]; then
    if { exec 3< /dev/tty; } 2> /dev/null; then
        # 端末から実行されている → 聞いて記録
        profile="$(ask_profile "$dir_name")"
        exec 3<&-
        record_profile "$dir_name" "$profile"
        echo "「$dir_name」→「$profile」を ${map_file} に記録しました。" >&2
    else
        # 録画ソフトのフックなど、端末がない状態で呼ばれた → 聞けないので既定値で続行（記録はしない）
        profile="${profiles[$default_index]}"
        echo "警告: 「$dir_name」は未登録で対話もできないため「$profile」を使います（未記録）。" >&2
    fi
fi

# 「処理しない」に登録されているフォルダは何もせず終了
if [[ "$profile" == "$SKIP" ]]; then
    echo "「$dir_name」は処理しない設定のためスキップしました: $src" >&2
    exit 0
fi

# 3. 出力先フォルダを作成（すでにあればそのまま使う）
out_dir="${ENCODED_ROOT}/${dir_name}"
mkdir -p "$out_dir"

# 4. エンコードタスクを追加
"$ADDTASK" \
    -r "$AMATSUKAZE_DIR" \
    -f "$src" \
    -ip "$SERVER_HOST" -p "$SERVER_PORT" \
    -o "$out_dir" \
    -s "$profile" \
    --priority "$PRIORITY" --no-move
