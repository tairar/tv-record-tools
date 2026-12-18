#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
録画TSファイルを番組名ごとのフォルダに振り分けるスクリプト

使い方:
  ./sort_ts.py <ディレクトリ>          … 振り分け結果を表示するだけ（移動しない）
  ./sort_ts.py <ディレクトリ> --move   … 実際にフォルダを作って移動する
  ディレクトリを省略すると TVREC_TS_ROOT が対象。どちらもなければエラー
  （誤動作防止のため、カレントディレクトリを暗黙に対象にはしない）

振り分けルールは TVREC_SORT_RULES で指定したTSVファイル
（既定: スクリプトと同じ場所の sort_rules.tsv）から読み込む。
書式は sort_rules.example.tsv を参照。
"""
import argparse
import os
import re
import shutil
import sys
import unicodedata
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent


def load_config(path: Path) -> None:
    """KEY=value 形式の設定ファイルを読み、未設定の環境変数だけを設定する
    （シェル版 _load_config.sh と同じ規則。変数展開はしない）"""
    if not path.is_file():
        return
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.rstrip("\r")
        if not line.strip() or line.lstrip().startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        if key.startswith("export "):
            key = key[len("export "):].strip()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            print(f"警告: {path} の不正な行を無視しました: {line}", file=sys.stderr)
            continue
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        os.environ.setdefault(key, value)


def load_rules(path: Path) -> list[tuple[str, str]]:
    """振り分けルール（判定キーワード<TAB>フォルダ名）を読み込む。上の行ほど優先"""
    if not path.is_file():
        sys.exit(
            f"エラー: 振り分けルールのファイルが見つかりません: {path}\n"
            "sort_rules.example.tsv をコピーして作成するか、TVREC_SORT_RULES で場所を指定してください。"
        )
    rules = []
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.rstrip("\r")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        cols = line.split("\t")
        key = unicodedata.normalize("NFKC", cols[0].strip())
        folder = cols[1].strip() if len(cols) > 1 and cols[1].strip() else cols[0].strip()
        if not key:
            print(f"警告: {path}:{n} のキーワードが空のため無視しました", file=sys.stderr)
            continue
        rules.append((key, folder))
    return rules


def extract_title(filename: str) -> str:
    """ファイル名から番組タイトル部分を取り出し、全角→半角に正規化する"""
    stem = Path(filename).stem
    stem = re.sub(r"-\(\d+\)$", "", stem)                  # 重複録画の -(1)
    stem = unicodedata.normalize("NFKC", stem)              # 全角英数・記号を半角に
    m = re.match(r"^\d{8}_(.+)_[^_]+$", stem)               # 20260321_番組名_局名
    if m:
        return m.group(1)
    m = re.match(r"^\d{12,}-(.+)$", stem)                   # 202610140745000102-番組名
    if m:
        return m.group(1)
    return stem


def folder_for(filename: str, rules: list[tuple[str, str]], fallback: str) -> str:
    title = extract_title(filename)
    for key, folder in rules:
        if key in title:
            return folder
    return fallback


def main():
    load_config(Path(os.environ.get("TVREC_CONFIG", SCRIPT_DIR / "config.env")))

    parser = argparse.ArgumentParser(
        description="録画TSファイルを番組名ごとのフォルダに振り分ける",
    )
    parser.add_argument(
        "root", nargs="?", default=os.environ.get("TVREC_TS_ROOT") or None,
        help="対象ディレクトリ（省略時は TVREC_TS_ROOT。どちらもなければエラー）",
    )
    parser.add_argument(
        "--move", action="store_true",
        help="実際にフォルダを作って移動する（付けなければ確認のみ）",
    )
    args = parser.parse_args()

    if not args.root:
        parser.error("対象ディレクトリを指定してください（引数または TVREC_TS_ROOT）")
    root = Path(args.root)
    if not root.is_dir():
        parser.error(f"ディレクトリが見つかりません: {root}")
    do_move = args.move

    rules = load_rules(Path(os.environ.get("TVREC_SORT_RULES", SCRIPT_DIR / "sort_rules.tsv")))
    fallback = os.environ.get("TVREC_SORT_FALLBACK") or "その他"

    files = sorted(p for p in root.iterdir() if p.is_file() and p.suffix.lower() == ".ts")
    counts = {}
    for p in files:
        folder = folder_for(p.name, rules, fallback)
        counts[folder] = counts.get(folder, 0) + 1
        dest_dir = root / folder
        dest = dest_dir / p.name
        print(f"[{folder}] {p.name}")
        if do_move:
            dest_dir.mkdir(exist_ok=True)
            if dest.exists():
                print(f"  ※ 同名ファイルがあるためスキップ: {dest}")
                continue
            shutil.move(str(p), str(dest))

    print("\n--- フォルダ別件数 ---")
    for folder, n in sorted(counts.items(), key=lambda x: -x[1]):
        print(f"{n:4d}  {folder}")
    print(f"合計 {len(files)} 件" + ("（移動しました）" if do_move else "（確認のみ。移動するには --move を付けて実行）"))


if __name__ == "__main__":
    main()
