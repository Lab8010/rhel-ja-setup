# rhel-ja-setup

RHEL / CentOS Stream / Fedora を、**日本語デスクトップ環境として一括セットアップする**シェルスクリプトです。

「Server with GUI」でインストールを終えた直後のマシンにダウンロードして実行すると、言語・タイムゾーン・日本語入力・Google Chrome・システム更新までを 1 回で設定します。

---

## クイックスタート

```bash
curl -fsSLO https://raw.githubusercontent.com/Lab8010/rhel-ja-setup/main/setup-ja.sh
chmod +x setup-ja.sh
sudo ./setup-ja.sh
```

実行が終わると、最後に再起動するかどうかを聞かれます。

> **GUI のログイン中に実行する場合**は、設定を反映させるために一度ログアウト（または再起動）してください。

---

## 何をするのか

| 項目 | 実現 | 方法 |
|---|---|---|
| 言語・ロケーション（地域）を日本に | ✅ | `langpacks-ja` を導入し、`localectl set-locale LANG=ja_JP.UTF-8`。ユーザーの GNOME 表示言語は AccountsService に設定 |
| タイムゾーンを東京に | ✅ | `timedatectl set-timezone Asia/Tokyo`、あわせて NTP 同期を有効化 |
| 日本語入力 | ✅ | `ibus-anthy` を導入し、dconf のシステム既定として入力ソースに追加 |
| Chrome のインストール | ✅ | Google 公式 yum リポジトリーから `google-chrome-stable` |
| 必要な更新を検索して自動適用 | ✅ | `dnf upgrade`。カーネル更新を検知したら再起動を促す |
| Chrome を既定のブラウザーに | ✅ | `mimeapps.list` をシステム / 新規ユーザー / 既存ユーザーの 3 か所に設定 |
| ブックマークバーに `rol.redhat.com` | ✅ | Chrome の管理ポリシー + ブックマークファイルの初期配置（後述） |

### 制約・注意点

- **Google Chrome は x86_64 版のみ**が提供されています。ARM（aarch64）環境では自動的に **Chromium** にフォールバックします（必要に応じて EPEL を有効化）。
- **キーボード配列は既定では変更しません。** US 配列の物理キーボードで日本語配列を設定すると記号の位置がずれるためです。日本語配列キーボードを使う場合のみ `--keymap jp` を付けてください。
- **RHEL ではサブスクリプション登録が必要**です。未登録だと `dnf` が失敗します。事前に `sudo subscription-manager register` を実行してください（スクリプトは実行前に警告します）。
- ホームディレクトリー名（`Desktop`、`Documents` など）は**英語のまま**にしています。日本語化するとターミナル操作が煩雑になるためです。日本語にしたい場合は、ログイン後に `LANG=ja_JP.UTF-8 xdg-user-dirs-update --force` を実行してください。

---

## 使い方

```
sudo ./setup-ja.sh [オプション]
```

| オプション | 説明 |
|---|---|
| `-u`, `--user <NAME>` | デスクトップ設定の適用先ユーザー。省略時は `sudo` の実行元ユーザー、それも無ければ UID 1000 以上の全ユーザー |
| `--reboot` | 完了後、確認なしで再起動する |
| `--no-reboot` | 完了後、再起動しない（既定は対話で確認） |
| `--skip-update` | `dnf upgrade` を実行しない |
| `--skip-chrome` | ブラウザー関連の処理をすべて省略する |
| `--skip-ime` | 日本語入力の設定を省略する |
| `--keymap <MAP>` | キーボード配列も変更する（例: `--keymap jp`） |
| `-h`, `--help` | ヘルプを表示 |
| `-V`, `--version` | バージョンを表示 |

### よくある使い方

```bash
# 標準（対話で再起動を確認）
sudo ./setup-ja.sh

# 受講者用ユーザー student 向け、日本語キーボード、再起動まで自動
sudo ./setup-ja.sh --user student --keymap jp --reboot

# 更新は当てず、設定だけ素早く確認したい
sudo ./setup-ja.sh --skip-update --no-reboot
```

### Kickstart の `%post` から使う

`localectl` / `timedatectl` が使えない環境では、設定ファイルを直接書き込むフォールバックが働きます。

```
%post --log=/root/ks-post.log
curl -fsSLo /root/setup-ja.sh https://raw.githubusercontent.com/Lab8010/rhel-ja-setup/main/setup-ja.sh
bash /root/setup-ja.sh --skip-update --no-reboot
%end
```

---

## ブックマークバーの設定について

`rol.redhat.com` は **2 つの方法で同時に** 登録します。目的が違うためです。

1. **管理ポリシー** — `/etc/opt/chrome/policies/managed/10-rol-bookmark.json`
   ブックマークバーを常時表示に固定し、「Red Hat Training」フォルダーの中に ROL へのリンクを置きます。全ユーザーに適用され、ユーザーが削除しても復活します。初回起動時の「既定のブラウザーにしますか」という案内も抑止します。

2. **ブックマークファイルの初期配置** — `~/.config/google-chrome/Default/Bookmarks`
   ブックマークバーの直下に、**ユーザーが自由に編集・削除できる**通常のブックマークとして配置します。こちらは Chrome をまだ一度も起動していないユーザーにのみ適用されます（既存のプロファイルは上書きしません）。`/etc/skel` にも置くので、以降に作成されるユーザーにも引き継がれます。

---

## 設定結果の確認

```bash
localectl status                  # ロケール
timedatectl                       # タイムゾーンと NTP
ibus list-engine | grep -i anthy  # 日本語入力
google-chrome-stable --version    # Chrome
xdg-settings get default-web-browser
```

Chrome のポリシーが効いているかは、Chrome のアドレスバーに `chrome://policy` と入力すると確認できます。

---

## 元に戻すには

```bash
# ロケールとタイムゾーン
sudo localectl set-locale LANG=en_US.UTF-8
sudo timedatectl set-timezone UTC

# ブックマークポリシー
sudo rm -f /etc/opt/chrome/policies/managed/10-rol-bookmark.json

# 既定のブラウザー
sudo rm -f /etc/xdg/mimeapps.list /etc/skel/.config/mimeapps.list
rm -f ~/.config/mimeapps.list

# 日本語入力のシステム既定値
sudo rm -f /etc/dconf/db/local.d/00-japanese-input && sudo dconf update

# Chrome 本体
sudo dnf remove google-chrome-stable
sudo rm -f /etc/yum.repos.d/google-chrome.repo
```

---

## 動作確認済みの環境

| 環境 | アーキテクチャー | 結果 |
|---|---|---|
| CentOS Stream 9 | x86_64 | Google Chrome 158 のインストールまで確認 |
| CentOS Stream 9 | aarch64 | Chromium へのフォールバックを確認 |

スクリプトは**繰り返し実行しても安全**です（冪等）。既存の Chrome プロファイルを壊すことはありません。

---

## ライセンス

MIT License — [LICENSE](LICENSE) を参照してください。
