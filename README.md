# tv-record-tools

録画したTSファイルを整理して、[Amatsukaze](https://github.com/nekopanda/Amatsukaze) にエンコードを登録するための小さなスクリプト集です。

| スクリプト | やること |
|---|---|
| `sort_ts.py` | TSファイルを番組名ごとのフォルダに振り分ける |
| `add_encode_task.sh` | TSファイルを Amatsukaze のエンコードキューに追加する（プロファイルはフォルダごとに管理） |
| `remove_empty_dirs.sh` | 空になったフォルダを削除する |

## 必要なもの

- Linux（bash、`flock` が使えること。`flock` は util-linux に含まれます）
- Python 3.9 以上
- Amatsukaze（`AmatsukazeAddTask` と、起動済みの Amatsukaze サーバー）

## セットアップ

```bash
git clone <このリポジトリのURL> ~/tv-record-tools
cd ~/tv-record-tools
cp config.env.example config.env
cp sort_rules.example.tsv sort_rules.tsv
```

`config.env` と `sort_rules.tsv` を自分の環境に合わせて書き換えます。この2つと `folder_profiles.tsv` は環境ごとのファイルなので、Git では管理しません（`.gitignore` 済み）。

## 設定

すべての設定は `TVREC_` で始まる環境変数で指定します。スクリプトと同じ場所に置いた `config.env` にも書けます。

**優先順位：環境変数 ＞ `config.env` ＞ 既定値**

録画ソフトのフックから呼ぶ場合は `.bashrc` の環境変数が引き継がれないことが多いので、`config.env` に書いておくのがおすすめです。

| 変数 | 内容 | 既定値 |
|---|---|---|
| `TVREC_AMATSUKAZE_DIR` | Amatsukaze のインストール先 | `$HOME/Amatsukaze` |
| `TVREC_ADDTASK` | `AmatsukazeAddTask` の場所 | `<TVREC_AMATSUKAZE_DIR>/exe_files/AmatsukazeAddTask` |
| `TVREC_ENCODED_ROOT` | エンコード後の出力先 | **必須** |
| `TVREC_SERVER_HOST` | Amatsukaze サーバーのアドレス | `127.0.0.1` |
| `TVREC_SERVER_PORT` | Amatsukaze サーバーのポート | `32768` |
| `TVREC_PRIORITY` | キューに入れるときの優先度 | `3` |
| `TVREC_PROFILES` | 選択肢にするプロファイル名（`\|` 区切り） | **必須** |
| `TVREC_DEFAULT_PROFILE` | 既定のプロファイル番号（1始まり） | `1` |
| `TVREC_FOLDER_PROFILES` | フォルダ名→プロファイルの対応表 | `./folder_profiles.tsv` |
| `TVREC_TS_ROOT` | `sort_ts.py` の対象フォルダ（引数省略時） | なし（引数もなければエラー） |
| `TVREC_SORT_RULES` | 振り分けルールのファイル | `./sort_rules.tsv` |
| `TVREC_SORT_FALLBACK` | どのルールにも当てはまらないときのフォルダ名 | `その他` |
| `TVREC_CLEAN_ROOT` | `remove_empty_dirs.sh` の対象フォルダ（引数省略時） | なし（引数もなければエラー） |
| `TVREC_CONFIG` | 設定ファイルの場所 | `./config.env` |

`./` はスクリプトと同じ場所を指します。`config.env` はシェルとして実行せずに読み込むので、`$HOME` などの変数は展開されません。パスは絶対パスで書いてください。

## 使い方

### 1. 番組ごとに振り分ける — `sort_ts.py`

```bash
./sort_ts.py /path/to/recorded          # どこに振り分けられるか表示するだけ
./sort_ts.py /path/to/recorded --move   # 実際にフォルダを作って移動する
```

番組名は次の形式のファイル名から取り出します。全角英数・記号は半角に正規化してから照合します。

- `20260321_番組名_局名.ts`
- `202610140745000102-番組名.ts`

振り分けルールは `sort_rules.tsv` に「判定キーワード<TAB>フォルダ名」の形で書きます。上の行ほど優先されます。

```tsv
さよならノワール	さよならノワール
アサデス	アサデス。KBC
MUSIC FAIR
```

フォルダ名を省略すると、キーワードがそのままフォルダ名になります。

どのルールにも当てはまらない番組は `--unmatched` で一覧にできます。ルールを書き足すときの参考にしてください。

```bash
./sort_ts.py /path/to/recorded --unmatched
#    5  ワールドビジネスサテライト
#    2  映画「〇〇」
```

左の数字は件数で、多い順に並びます。番組名は全角→半角に正規化した後のものです。

ルールはコマンドからも追加できます（ディレクトリの指定は不要です）。

```bash
./sort_ts.py --add-rule さよならノワール            # 末尾に追加（フォルダ名＝キーワード）
./sort_ts.py --add-rule アサデス アサデス。KBC      # フォルダ名を指定して追加
./sort_ts.py --add-rule "MUSIC FAIR 特番" 特番 --top  # 先頭（最優先）に追加
```

同じキーワードがすでにあるときは追加しません。末尾に追加したルールが、先に書かれたルールに一致して使われない場合は警告を出します。移動先に同じ名前のファイルがあるときは、そのファイルの移動をスキップします。

### 2. エンコードを登録する — `add_encode_task.sh`

```bash
./add_encode_task.sh /path/to/recorded/番組名/xxx.ts
```

TSファイルが入っているフォルダ名でプロファイルを決め、`<TVREC_ENCODED_ROOT>/<フォルダ名>/` に出力するタスクを追加します。

- **登録済みのフォルダ**：`folder_profiles.tsv` に記録されたプロファイルを使います。
- **未登録のフォルダ（端末から実行したとき）**：プロファイルを番号で選ぶよう求め、結果を記録します。`0` を選ぶと、そのフォルダは今後スキップされます。
- **未登録のフォルダ（録画ソフトのフックなど、端末がないとき）**：`TVREC_DEFAULT_PROFILE` のプロファイルで登録し、対応表には記録しません。

複数のファイルをまとめて登録する例：

```bash
find /path/to/recorded -name '*.ts' -exec ./add_encode_task.sh {} \;
```

### 3. 空フォルダを掃除する — `remove_empty_dirs.sh`

```bash
./remove_empty_dirs.sh -n /path/to/recorded   # 削除対象を表示するだけ
./remove_empty_dirs.sh /path/to/recorded      # 削除する
```

空のサブフォルダしか入っていないフォルダも、まとめて削除されます。指定したフォルダ自体と、隠しファイルが入っているフォルダは削除しません。

## ファイル構成

```
tv-record-tools/
├── add_encode_task.sh
├── sort_ts.py
├── remove_empty_dirs.sh
├── _load_config.sh               # config.env を読み込む共通関数（直接は実行しない）
├── config.env.example            # 設定の見本
├── sort_rules.example.tsv        # 振り分けルールの見本
└── folder_profiles.example.tsv   # 対応表の見本（通常は自動で作られる）
```
