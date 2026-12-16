# 設定ファイル読み込み用の共通関数（各スクリプトから source して使う）
#
# KEY=value 形式のファイルを読み、まだ設定されていない環境変数だけを export する。
# 優先順位: すでに設定されている環境変数 > 設定ファイル > 各スクリプトの既定値
#
# ファイルはシェルとして実行しないので、$HOME などの変数展開は行われない。
# 値は絶対パスなどをそのまま書くこと。前後の " や ' は外して読み込む。

load_config() {
    local file="$1" line key value
    [[ -f "$file" ]] || return 0

    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"                              # CRLF 対策
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue   # コメント・空行
        [[ "$line" == *=* ]] || continue

        key="${line%%=*}"
        value="${line#*=}"
        key="${key#export }"
        key="${key//[[:space:]]/}"

        if [[ ! "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
            echo "警告: ${file} の不正な行を無視しました: ${line}" >&2
            continue
        fi

        if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then
            value="${BASH_REMATCH[1]}"
        fi

        # 環境変数がすでにあればそちらを優先
        [[ -n "${!key+x}" ]] || export "${key}=${value}"
    done < "$file"
}
