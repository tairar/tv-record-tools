#!/usr/bin/env bash
# safe_move.sh - ドライブをまたいで安全に移動する
#   1. タイムスタンプ・権限を保持してコピー
#   2. 全ファイルの SHA-256 と更新日時(mtime)を移動元と比較
#   3. すべて一致した場合のみ移動元を削除
#
# 使い方: safe_move.sh [-y] [-k] [-t 秒] 移動元 移動先
#   -y    削除前の確認をしない
#   -k    検証後も移動元を削除しない（コピー＋検証のみ）
#   -t N  mtime の許容誤差（秒）。FAT32/exFAT 宛てなら -t 2 を推奨（既定 0）
#
# 移動先が既存のディレクトリなら、その中に「移動元の名前」で置く（mv と同じ）。
# 最終的な置き場所に同名のものが既にあれば、上書きせずに中止する。

set -euo pipefail

ASSUME_YES=0
KEEP_SRC=0
TOL=0

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
die()   { echo "エラー: $*" >&2; exit 1; }

while getopts "ykt:h" opt; do
  case "$opt" in
    y) ASSUME_YES=1 ;;
    k) KEEP_SRC=1 ;;
    t) [[ "$OPTARG" =~ ^[0-9]+$ ]] || die "-t には整数（秒）を指定してください"; TOL="$OPTARG" ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -eq 2 ]] || usage

SRC="${1%/}"
DST="${2%/}"
[[ -z "$SRC" ]] && SRC="/"
[[ -e "$SRC" || -L "$SRC" ]] || die "移動元が存在しません: $SRC"

# --- 最終的な置き場所を決める（mv と同じ挙動） ---
if [[ -d "$DST" && ! -L "$DST" ]]; then
  TARGET="$DST/$(basename "$SRC")"
else
  TARGET="$DST"
  [[ -d "$(dirname "$TARGET")" ]] || die "移動先の親ディレクトリがありません: $(dirname "$TARGET")"
fi
[[ -e "$TARGET" || -L "$TARGET" ]] && die "移動先に既に存在します（上書きしません）: $TARGET"

# 移動元の中に移動先がある、などの事故を防ぐ
SRC_ABS="$(cd "$(dirname "$SRC")" && pwd -P)/$(basename "$SRC")"
TGT_PARENT_ABS="$(cd "$(dirname "$TARGET")" && pwd -P)"
case "$TGT_PARENT_ABS/" in
  "$SRC_ABS"/*) die "移動先が移動元の内側にあります" ;;
esac

# --- OS 差の吸収（Linux / macOS） ---
if command -v sha256sum >/dev/null 2>&1; then
  hash_of() { sha256sum -- "$1" | awk '{print $1}'; }
elif command -v shasum >/dev/null 2>&1; then
  hash_of() { shasum -a 256 -- "$1" | awk '{print $1}'; }
else
  die "sha256sum も shasum も見つかりません"
fi
if stat -c %Y / >/dev/null 2>&1; then
  mtime_of() { stat -c %Y -- "$1"; }      # GNU (Linux)
else
  mtime_of() { stat -f %m -- "$1"; }      # BSD (macOS)
fi

# --- 1. コピー ---
echo "▶ コピー中: $SRC → $TARGET"
if command -v rsync >/dev/null 2>&1; then
  if [[ -d "$SRC" && ! -L "$SRC" ]]; then
    rsync -a -- "$SRC/" "$TARGET/"
  else
    rsync -a -- "$SRC" "$TARGET"
  fi
else
  cp -pPR -- "$SRC" "$TARGET"
fi

# --- 2. 検証 ---
echo "▶ 検証中（SHA-256 と mtime）..."
fail=0
count=0

check_one() {   # $1 = 移動元のパス, $2 = 移動先のパス
  local s="$1" d="$2"
  if [[ -L "$s" ]]; then
    [[ -L "$d" && "$(readlink "$s")" == "$(readlink "$d")" ]] \
      || { echo "  ✗ シンボリックリンク不一致: $s"; return 1; }
    return 0
  fi
  if [[ -d "$s" ]]; then
    [[ -d "$d" ]] || { echo "  ✗ ディレクトリがない: $d"; return 1; }
    return 0
  fi
  [[ -f "$d" ]] || { echo "  ✗ ファイルがない: $d"; return 1; }
  local hs hd
  hs="$(hash_of "$s")"; hd="$(hash_of "$d")"
  [[ "$hs" == "$hd" ]] || { echo "  ✗ ハッシュ不一致: $s"; return 1; }
  local ms md diff
  ms="$(mtime_of "$s")"; md="$(mtime_of "$d")"
  diff=$(( ms > md ? ms - md : md - ms ))
  (( diff <= TOL )) || { echo "  ✗ mtime 不一致（${diff}秒差）: $s"; return 1; }
  return 0
}

if [[ -d "$SRC" && ! -L "$SRC" ]]; then
  while IFS= read -r -d '' p; do
    rel="${p#"$SRC"}"
    count=$((count + 1))
    check_one "$p" "$TARGET$rel" || fail=$((fail + 1))
  done < <(find "$SRC" -mindepth 1 -print0)
  # 移動先に余分なものがないか（数の一致）
  n_src=$(find "$SRC" -mindepth 1 -print0 | tr -cd '\0' | wc -c)
  n_dst=$(find "$TARGET" -mindepth 1 -print0 | tr -cd '\0' | wc -c)
  [[ "$n_src" -eq "$n_dst" ]] || { echo "  ✗ 項目数が違います（元 $n_src / 先 $n_dst）"; fail=$((fail + 1)); }
else
  count=1
  check_one "$SRC" "$TARGET" || fail=$((fail + 1))
fi

if (( fail > 0 )); then
  echo "✗ 検証失敗: ${fail} 件。移動元は削除していません。" >&2
  echo "  移動先のコピーを確認・削除してから再実行してください: $TARGET" >&2
  exit 2
fi
echo "✓ ${count} 項目すべて一致"

# --- 3. 移動元の削除 ---
if (( KEEP_SRC )); then
  echo "（-k 指定のため移動元は残します）"
  exit 0
fi
if (( ! ASSUME_YES )); then
  read -r -p "移動元を削除しますか？ [$SRC] (y/N): " ans
  [[ "$ans" == "y" || "$ans" == "Y" ]] || { echo "削除しませんでした。"; exit 0; }
fi
rm -rf -- "$SRC"
echo "✓ 移動完了: $TARGET"
