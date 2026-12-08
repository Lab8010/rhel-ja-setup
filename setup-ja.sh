#!/usr/bin/env bash
#
# setup-ja.sh - RHEL / CentOS Stream / Fedora 日本語環境 初期セットアップ
#
#   - 言語 / ロケーション(地域) を日本 (ja_JP.UTF-8) に設定
#   - タイムゾーンを Asia/Tokyo に設定 (NTP 同期も有効化)
#   - 日本語入力 (ibus-anthy) をセットアップ
#   - Google Chrome をインストール
#   - Chrome を既定のブラウザーに設定
#   - Chrome のブックマークバーに https://rol.redhat.com を登録
#   - 利用可能な更新をすべて適用し、必要なら再起動
#
# 使い方:
#   sudo ./setup-ja.sh [オプション]
#
# リポジトリ: https://github.com/Lab8010/rhel-ja-setup
# ライセンス: MIT
#

set -euo pipefail

readonly SCRIPT_VERSION="1.0.0"
readonly SCRIPT_NAME="${0##*/}"

readonly ROL_URL="https://rol.redhat.com/"
readonly ROL_NAME="Red Hat Online Learning (ROL)"

# ---------------------------------------------------------------------------
# オプション
# ---------------------------------------------------------------------------
OPT_USER=""
OPT_REBOOT="ask"      # ask | yes | no
OPT_SKIP_UPDATE="no"
OPT_SKIP_CHROME="no"
OPT_SKIP_IME="no"
OPT_KEYMAP=""         # 例: jp  (指定が無ければキーボード配列は変更しない)

usage() {
    cat <<EOF
${SCRIPT_NAME} v${SCRIPT_VERSION}

RHEL / CentOS Stream / Fedora を日本語デスクトップ環境として初期セットアップします。
"Server with GUI" でインストール直後の環境での実行を想定しています。

使い方:
  sudo ./${SCRIPT_NAME} [オプション]

オプション:
  -u, --user <NAME>   デスクトップ設定 (言語/入力/既定ブラウザー) の適用先ユーザー。
                      省略時は sudo 実行元ユーザー、それも無ければ UID>=1000 の全ユーザー。
      --reboot        完了後に確認なしで再起動する
      --no-reboot     完了後に再起動しない (既定は対話で確認)
      --skip-update   dnf upgrade を実行しない
      --skip-chrome   Google Chrome 関連の処理をすべて省略する
      --skip-ime      日本語入力 (ibus-anthy) の設定を省略する
      --keymap <MAP>  コンソール/X11 のキーボード配列も変更する (例: --keymap jp)
                      ※既定では変更しません。US 配列の物理キーボードで jp を指定すると
                        記号の位置がずれるため、日本語配列キーボードの場合のみ指定してください。
  -h, --help          このヘルプを表示
  -V, --version       バージョンを表示

例:
  sudo ./${SCRIPT_NAME}
  sudo ./${SCRIPT_NAME} --user student --keymap jp --no-reboot
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -u|--user)      OPT_USER="${2:-}"; shift 2 ;;
        --user=*)       OPT_USER="${1#*=}"; shift ;;
        --reboot)       OPT_REBOOT="yes"; shift ;;
        --no-reboot)    OPT_REBOOT="no"; shift ;;
        --skip-update)  OPT_SKIP_UPDATE="yes"; shift ;;
        --skip-chrome)  OPT_SKIP_CHROME="yes"; shift ;;
        --skip-ime)     OPT_SKIP_IME="yes"; shift ;;
        --keymap)       OPT_KEYMAP="${2:-}"; shift 2 ;;
        --keymap=*)     OPT_KEYMAP="${1#*=}"; shift ;;
        -h|--help)      usage; exit 0 ;;
        -V|--version)   echo "${SCRIPT_NAME} v${SCRIPT_VERSION}"; exit 0 ;;
        *)              echo "不明なオプション: $1" >&2; usage >&2; exit 2 ;;
    esac
done

# ---------------------------------------------------------------------------
# ログ出力
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
    C_RESET=$'\033[0m'; C_BLUE=$'\033[1;34m'; C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_DIM=$'\033[2m'
else
    C_RESET=""; C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_DIM=""
fi

STEP_NO=0
WARNINGS=()

step() { STEP_NO=$((STEP_NO + 1)); printf '\n%s==> [%d] %s%s\n' "$C_BLUE" "$STEP_NO" "$*" "$C_RESET"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '    %s✔%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '    %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$*"; WARNINGS+=("$*"); }
die()  { printf '\n%sエラー:%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }
run()  { printf '    %s$ %s%s\n' "$C_DIM" "$*" "$C_RESET"; "$@"; }

# ---------------------------------------------------------------------------
# 事前チェック
# ---------------------------------------------------------------------------
preflight() {
    step "事前チェック"

    [[ "$(id -u)" -eq 0 ]] || die "root 権限が必要です。'sudo ./${SCRIPT_NAME}' で実行してください。"

    [[ -r /etc/os-release ]] || die "/etc/os-release が読めません。対応していないディストリビューションです。"
    # shellcheck disable=SC1091
    . /etc/os-release
    DISTRO_ID="${ID:-unknown}"
    DISTRO_LIKE="${ID_LIKE:-}"
    DISTRO_VER="${VERSION_ID:-unknown}"
    DISTRO_NAME="${PRETTY_NAME:-$DISTRO_ID $DISTRO_VER}"

    case "$DISTRO_ID" in
        rhel|centos|fedora|rocky|almalinux) ;;
        *)
            if [[ "$DISTRO_LIKE" != *"fedora"* && "$DISTRO_LIKE" != *"rhel"* ]]; then
                die "未対応のディストリビューションです: ${DISTRO_NAME}"
            fi
            warn "正式サポート対象外ですが RHEL 系とみなして続行します: ${DISTRO_NAME}"
            ;;
    esac
    ok "ディストリビューション: ${DISTRO_NAME}"

    command -v dnf >/dev/null 2>&1 || die "dnf が見つかりません。"

    ARCH="$(uname -m)"
    ok "アーキテクチャー: ${ARCH}"

    if ! getent hosts dl.google.com >/dev/null 2>&1; then
        warn "dl.google.com の名前解決に失敗しました。ネットワーク/DNS を確認してください。"
    fi

    # RHEL はサブスクリプション未登録だと dnf が使えないため先に警告する
    if [[ "$DISTRO_ID" == "rhel" ]] && command -v subscription-manager >/dev/null 2>&1; then
        if ! subscription-manager status >/dev/null 2>&1; then
            warn "RHEL がサブスクリプション未登録の可能性があります。dnf が失敗する場合は 'subscription-manager register' を先に実行してください。"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 対象ユーザーの決定
# ---------------------------------------------------------------------------
TARGET_USERS=()

detect_target_users() {
    step "デスクトップ設定の適用先ユーザーを決定"

    if [[ -n "$OPT_USER" ]]; then
        id "$OPT_USER" >/dev/null 2>&1 || die "ユーザー '${OPT_USER}' が存在しません。"
        TARGET_USERS=("$OPT_USER")
    elif [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        TARGET_USERS=("$SUDO_USER")
    else
        mapfile -t TARGET_USERS < <(
            awk -F: '$3 >= 1000 && $3 < 65534 && $7 !~ /(nologin|false|sync)$/ {print $1}' /etc/passwd
        )
    fi

    if [[ ${#TARGET_USERS[@]} -eq 0 ]]; then
        warn "対象となる一般ユーザーが見つかりませんでした。システム全体の設定と /etc/skel のみ適用します。"
    else
        ok "対象ユーザー: ${TARGET_USERS[*]}"
    fi
    info "新規作成されるユーザーには /etc/skel 経由で同じ設定が引き継がれます。"
}

# ユーザーのホームディレクトリーを取得
user_home() { getent passwd "$1" | cut -d: -f6; }

# $1=user $2=path  -> 所有者を user:group に修正
chown_user() {
    local u="$1" p="$2" g
    g="$(id -gn "$u")"
    chown -R "${u}:${g}" "$p"
}

# ---------------------------------------------------------------------------
# 1. ロケール (言語 / 地域)
# ---------------------------------------------------------------------------
setup_locale() {
    step "言語とロケーションを日本 (ja_JP.UTF-8) に設定"

    info "日本語言語パックとフォントをインストールします..."
    if ! dnf -y install glibc-langpack-ja langpacks-ja >/dev/null; then
        # 最小構成などで langpacks-ja が無い場合でもロケール本体だけは入れる
        dnf -y install glibc-langpack-ja >/dev/null \
            || die "glibc-langpack-ja のインストールに失敗しました。"
        warn "langpacks-ja をインストールできませんでした (日本語フォントが不足する可能性があります)。"
    fi
    ok "日本語言語パックをインストールしました"

    # 通常は localectl を使う。systemd の D-Bus が使えない環境 (コンテナー、
    # kickstart の %post、chroot など) では設定ファイルを直接書く。
    if run localectl set-locale LANG=ja_JP.UTF-8 2>/dev/null; then
        ok "システムロケール: LANG=ja_JP.UTF-8 (/etc/locale.conf)"
    else
        printf 'LANG=ja_JP.UTF-8\n' > /etc/locale.conf
        warn "localectl が使用できないため /etc/locale.conf を直接書き込みました。"
    fi

    if [[ -n "$OPT_KEYMAP" ]]; then
        if run localectl set-keymap "$OPT_KEYMAP" 2>/dev/null \
           && run localectl set-x11-keymap "$OPT_KEYMAP" 2>/dev/null; then
            ok "キーボード配列: ${OPT_KEYMAP}"
        else
            printf 'KEYMAP=%s\nFONT=eurlatgr\n' "$OPT_KEYMAP" > /etc/vconsole.conf
            warn "localectl が使用できないため /etc/vconsole.conf を直接書き込みました (X11 配列は未設定)。"
        fi
    else
        info "キーボード配列は変更していません (日本語配列にする場合は --keymap jp)。"
    fi

    # GNOME / GDM にユーザー単位の表示言語を伝える (AccountsService)
    local u svc_dir="/var/lib/AccountsService/users"
    mkdir -p "$svc_dir"
    for u in "${TARGET_USERS[@]:-}"; do
        [[ -n "$u" ]] || continue
        local f="${svc_dir}/${u}"
        if [[ -f "$f" ]]; then
            # 既存ファイルの Language 行を置換、無ければ [User] 直後に追加
            if grep -q '^Language=' "$f"; then
                sed -i 's|^Language=.*|Language=ja_JP.UTF-8|' "$f"
            else
                sed -i '0,/^\[User\]/s//[User]\nLanguage=ja_JP.UTF-8/' "$f"
            fi
        else
            printf '[User]\nLanguage=ja_JP.UTF-8\nFormatsLocale=ja_JP.UTF-8\n' > "$f"
        fi
        chmod 0600 "$f"
        ok "GNOME 表示言語を日本語に設定: ${u}"
    done
}

# ---------------------------------------------------------------------------
# 2. タイムゾーン
# ---------------------------------------------------------------------------
setup_timezone() {
    step "タイムゾーンを Asia/Tokyo に設定"

    if run timedatectl set-timezone Asia/Tokyo 2>/dev/null; then
        ok "タイムゾーン: Asia/Tokyo"
    else
        ln -sf /usr/share/zoneinfo/Asia/Tokyo /etc/localtime
        warn "timedatectl が使用できないため /etc/localtime を直接張り替えました。"
    fi

    if timedatectl set-ntp true 2>/dev/null; then
        ok "NTP による時刻同期を有効化しました"
    else
        warn "NTP 同期を有効化できませんでした (chronyd 未インストール、または timedatectl 未使用環境)。"
    fi
    ok "現在時刻: $(date '+%Y-%m-%d %H:%M:%S %Z')"
}

# ---------------------------------------------------------------------------
# 3. 日本語入力 (ibus-anthy)
# ---------------------------------------------------------------------------
setup_ime() {
    step "日本語入力 (ibus-anthy) をセットアップ"

    if [[ "$OPT_SKIP_IME" == "yes" ]]; then
        info "--skip-ime が指定されたためスキップします。"
        return
    fi

    if ! dnf -y install ibus ibus-anthy >/dev/null; then
        warn "ibus-anthy のインストールに失敗しました。日本語入力は手動で設定してください。"
        return
    fi
    ok "ibus / ibus-anthy をインストールしました"

    # dconf のシステム既定値として入力ソースを設定する。
    # セッションが無くても設定でき、新規ユーザーにもそのまま適用される。
    mkdir -p /etc/dconf/profile /etc/dconf/db/local.d

    if [[ ! -f /etc/dconf/profile/user ]]; then
        printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
    elif ! grep -q '^system-db:local$' /etc/dconf/profile/user; then
        printf 'system-db:local\n' >> /etc/dconf/profile/user
    fi

    cat > /etc/dconf/db/local.d/00-japanese-input <<'EOF'
# setup-ja.sh が生成 - 日本語入力のシステム既定値
[org/gnome/desktop/input-sources]
sources=[('xkb', 'us'), ('ibus', 'anthy')]
per-window=false
EOF

    if dnf -y install dconf >/dev/null 2>&1 && command -v dconf >/dev/null 2>&1; then
        run dconf update
        ok "入力ソースに「日本語 (Anthy)」を追加しました (Super+Space で切り替え)"
    else
        warn "dconf コマンドが無いため入力ソースの既定値を反映できませんでした。"
    fi

    info "既にログイン済みのユーザーは、次回ログイン時から有効になります。"
}

# ---------------------------------------------------------------------------
# 4. Google Chrome のインストール
# ---------------------------------------------------------------------------
BROWSER_DESKTOP=""      # google-chrome.desktop など
BROWSER_POLICY_DIR=""   # /etc/opt/chrome/policies/managed など
BROWSER_CONFIG_DIR=""   # ~/.config/google-chrome など
BROWSER_LABEL=""

install_chrome() {
    step "Google Chrome をインストール"

    if [[ "$OPT_SKIP_CHROME" == "yes" ]]; then
        info "--skip-chrome が指定されたためスキップします。"
        return
    fi

    if [[ "$ARCH" != "x86_64" ]]; then
        warn "Google Chrome for Linux は x86_64 のみ提供されています (現在: ${ARCH})。代わりに Chromium をインストールします。"
        install_chromium
        return
    fi

    info "Google の署名鍵をインポートします..."
    if ! rpm --import https://dl.google.com/linux/linux_signing_key.pub 2>/dev/null; then
        warn "Google の署名鍵をインポートできませんでした。インストールに失敗する可能性があります。"
    fi

    cat > /etc/yum.repos.d/google-chrome.repo <<'EOF'
[google-chrome]
name=google-chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub
EOF
    ok "リポジトリーを登録しました: /etc/yum.repos.d/google-chrome.repo"

    if dnf -y install google-chrome-stable; then
        BROWSER_DESKTOP="google-chrome.desktop"
        BROWSER_POLICY_DIR="/etc/opt/chrome/policies/managed"
        BROWSER_CONFIG_DIR=".config/google-chrome"
        BROWSER_LABEL="Google Chrome"
        ok "Google Chrome をインストールしました ($(google-chrome-stable --version 2>/dev/null || echo 'バージョン不明'))"
    else
        warn "Google Chrome のインストールに失敗しました。Chromium で代替します。"
        rm -f /etc/yum.repos.d/google-chrome.repo
        install_chromium
    fi
}

install_chromium() {
    if ! dnf -y install chromium >/dev/null 2>&1; then
        info "標準リポジトリーに chromium がありません。EPEL の有効化を試みます..."
        if dnf -y install epel-release >/dev/null 2>&1 \
           || dnf -y install "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${DISTRO_VER%%.*}.noarch.rpm" >/dev/null 2>&1; then
            dnf -y install chromium >/dev/null 2>&1 || true
        fi
    fi

    if command -v chromium-browser >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1; then
        BROWSER_DESKTOP="chromium-browser.desktop"
        [[ -f /usr/share/applications/chromium-browser.desktop ]] || BROWSER_DESKTOP="chromium.desktop"
        BROWSER_POLICY_DIR="/etc/chromium/policies/managed"
        BROWSER_CONFIG_DIR=".config/chromium"
        BROWSER_LABEL="Chromium"
        ok "Chromium をインストールしました"
    else
        warn "Chromium もインストールできませんでした。ブラウザー関連の設定はスキップされます。"
    fi
}

# ---------------------------------------------------------------------------
# 5. 既定のブラウザー設定
# ---------------------------------------------------------------------------
setup_default_browser() {
    step "${BROWSER_LABEL:-ブラウザー} を既定のブラウザーに設定"

    if [[ -z "$BROWSER_DESKTOP" ]]; then
        info "ブラウザーが未インストールのためスキップします。"
        return
    fi

    local mimeapps
    mimeapps=$(cat <<EOF
[Default Applications]
text/html=${BROWSER_DESKTOP}
application/xhtml+xml=${BROWSER_DESKTOP}
x-scheme-handler/http=${BROWSER_DESKTOP}
x-scheme-handler/https=${BROWSER_DESKTOP}
x-scheme-handler/about=${BROWSER_DESKTOP}
x-scheme-handler/unknown=${BROWSER_DESKTOP}
EOF
)

    # システム全体の既定 (全ユーザーに効く)
    mkdir -p /etc/xdg
    printf '%s\n' "$mimeapps" > /etc/xdg/mimeapps.list
    ok "システム既定を設定: /etc/xdg/mimeapps.list"

    # 新規ユーザー用
    mkdir -p /etc/skel/.config
    printf '%s\n' "$mimeapps" > /etc/skel/.config/mimeapps.list
    ok "新規ユーザー用の既定を設定: /etc/skel/.config/mimeapps.list"

    # 既存ユーザー用 (ユーザー設定はシステム既定より優先されるため個別にも書く)
    local u home
    for u in "${TARGET_USERS[@]:-}"; do
        [[ -n "$u" ]] || continue
        home="$(user_home "$u")"
        [[ -d "$home" ]] || { warn "ホームディレクトリーが見つかりません: ${u}"; continue; }
        mkdir -p "${home}/.config"
        printf '%s\n' "$mimeapps" > "${home}/.config/mimeapps.list"
        chown_user "$u" "${home}/.config/mimeapps.list"
        ok "既定のブラウザーを設定: ${u}"
    done

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
    fi
}

# ---------------------------------------------------------------------------
# 6. ブックマークバーに ROL を登録
# ---------------------------------------------------------------------------
setup_bookmark() {
    step "ブックマークバーに ${ROL_URL} を登録"

    if [[ -z "$BROWSER_DESKTOP" ]]; then
        info "ブラウザーが未インストールのためスキップします。"
        return
    fi

    # (a) 管理ポリシー: ブックマークバーを常時表示し、ROL へのリンクを全ユーザーへ配布する。
    #     ユーザーが消しても復活するので、確実に残したいリンク向け。
    mkdir -p "$BROWSER_POLICY_DIR"
    cat > "${BROWSER_POLICY_DIR}/10-rol-bookmark.json" <<EOF
{
  "BookmarkBarEnabled": true,
  "ShowAppsShortcutInBookmarkBar": false,
  "DefaultBrowserSettingEnabled": false,
  "PromotionalTabsEnabled": false,
  "ManagedBookmarks": [
    { "toplevel_name": "Red Hat Training" },
    { "name": "${ROL_NAME}", "url": "${ROL_URL}" }
  ]
}
EOF
    chmod 0644 "${BROWSER_POLICY_DIR}/10-rol-bookmark.json"
    ok "管理ポリシーを配置: ${BROWSER_POLICY_DIR}/10-rol-bookmark.json"
    info "ブックマークバーに「Red Hat Training」フォルダーとして常時表示されます (削除不可)。"

    # (b) Bookmarks ファイルのシード: ブラウザー未起動のユーザーには、
    #     編集可能な通常のブックマークとしてバー直下にも配置する。
    local chrome_epoch
    chrome_epoch=$(( ( $(date +%s) + 11644473600 ) * 1000000 ))

    local bookmarks_json
    bookmarks_json=$(cat <<EOF
{
   "roots": {
      "bookmark_bar": {
         "children": [ {
            "date_added": "${chrome_epoch}",
            "date_last_used": "0",
            "guid": "4f8e2a16-7c3b-4d59-9f21-6ab0c5d7e834",
            "id": "4",
            "name": "${ROL_NAME}",
            "type": "url",
            "url": "${ROL_URL}"
         } ],
         "date_added": "${chrome_epoch}",
         "date_last_used": "0",
         "date_modified": "${chrome_epoch}",
         "guid": "00000000-0000-4000-a000-000000000002",
         "id": "1",
         "name": "Bookmarks bar",
         "type": "folder"
      },
      "other": {
         "children": [  ],
         "date_added": "${chrome_epoch}",
         "date_last_used": "0",
         "date_modified": "0",
         "guid": "00000000-0000-4000-a000-000000000003",
         "id": "2",
         "name": "Other bookmarks",
         "type": "folder"
      },
      "synced": {
         "children": [  ],
         "date_added": "${chrome_epoch}",
         "date_last_used": "0",
         "date_modified": "0",
         "guid": "00000000-0000-4000-a000-000000000004",
         "id": "3",
         "name": "Mobile bookmarks",
         "type": "folder"
      }
   },
   "version": 1
}
EOF
)

    seed_profile() {
        # $1 = プロファイルの親ディレクトリー (例: /home/student/.config/google-chrome)
        local base="$1"
        mkdir -p "${base}/Default"
        if [[ -e "${base}/Default/Bookmarks" ]]; then
            return 1   # 既存プロファイルは壊さない
        fi
        printf '%s\n' "$bookmarks_json" > "${base}/Default/Bookmarks"
        # 初回起動時のウェルカム画面を抑止
        : > "${base}/First Run"
        return 0
    }

    # 新規ユーザー用
    if seed_profile "/etc/skel/${BROWSER_CONFIG_DIR}"; then
        ok "新規ユーザー用のブックマークを配置: /etc/skel/${BROWSER_CONFIG_DIR}"
    fi

    # 既存ユーザー用
    local u home
    for u in "${TARGET_USERS[@]:-}"; do
        [[ -n "$u" ]] || continue
        home="$(user_home "$u")"
        [[ -d "$home" ]] || continue
        if seed_profile "${home}/${BROWSER_CONFIG_DIR}"; then
            chown_user "$u" "${home}/${BROWSER_CONFIG_DIR}"
            ok "ブックマークバーに ROL を追加: ${u}"
        else
            info "${u}: 既存のブラウザープロファイルがあるため Bookmarks は変更しませんでした (ポリシー側のリンクは表示されます)。"
        fi
    done
}

# ---------------------------------------------------------------------------
# 7. システム更新
# ---------------------------------------------------------------------------
REBOOT_NEEDED="no"

run_updates() {
    step "利用可能な更新を検索して適用"

    if [[ "$OPT_SKIP_UPDATE" == "yes" ]]; then
        info "--skip-update が指定されたためスキップします。"
        return
    fi

    info "更新を確認しています (時間がかかる場合があります)..."
    local count
    count="$(dnf -q check-update 2>/dev/null | grep -cE '^[a-zA-Z0-9]' || true)"
    info "更新対象: 約 ${count:-0} パッケージ"

    if dnf -y upgrade; then
        ok "システム更新が完了しました"
    else
        warn "一部のパッケージ更新に失敗しました。ログを確認してください。"
    fi

    if command -v needs-restarting >/dev/null 2>&1; then
        if ! needs-restarting -r >/dev/null 2>&1; then
            REBOOT_NEEDED="yes"
        fi
    else
        dnf -y install dnf-utils dnf-plugins-core >/dev/null 2>&1 || true
        if command -v needs-restarting >/dev/null 2>&1 && ! needs-restarting -r >/dev/null 2>&1; then
            REBOOT_NEEDED="yes"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 結果表示と再起動
# ---------------------------------------------------------------------------
summary() {
    step "セットアップ結果"

    local cur_locale cur_tz
    cur_locale="$(localectl status 2>/dev/null | awk -F': *' '/System Locale/{print $2}')" || true
    [[ -n "$cur_locale" ]] || cur_locale="$(awk -F= '/^LANG=/{print "LANG=" $2}' /etc/locale.conf 2>/dev/null)" || true
    cur_tz="$(timedatectl show -p Timezone --value 2>/dev/null)" || true
    [[ -n "$cur_tz" ]] || cur_tz="$(readlink -f /etc/localtime 2>/dev/null | sed 's|^.*/zoneinfo/||')" || true

    printf '\n'
    printf '      ロケール         : %s\n' "${cur_locale:-不明}"
    printf '      タイムゾーン     : %s\n' "${cur_tz:-不明}"
    printf '      現在時刻         : %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
    printf '      ブラウザー       : %s\n' "${BROWSER_LABEL:-未インストール}"
    printf '      既定のブラウザー : %s\n' "${BROWSER_DESKTOP:-未設定}"
    printf '      ブックマーク     : %s\n' "${ROL_URL}"
    printf '      対象ユーザー     : %s\n' "${TARGET_USERS[*]:-(なし)}"
    printf '\n'

    if [[ ${#WARNINGS[@]} -gt 0 ]]; then
        printf '    %s警告 (%d 件):%s\n' "$C_YELLOW" "${#WARNINGS[@]}" "$C_RESET"
        local w
        for w in "${WARNINGS[@]}"; do printf '      - %s\n' "$w"; done
        printf '\n'
    fi

    printf '    %s設定を完全に反映するには再ログイン、またはシステムの再起動が必要です。%s\n' "$C_YELLOW" "$C_RESET"
}

maybe_reboot() {
    local prompt_reason="設定の反映"
    [[ "$REBOOT_NEEDED" == "yes" ]] && prompt_reason="カーネル/コアライブラリーの更新"

    case "$OPT_REBOOT" in
        no)
            printf '\n    再起動は行いません。後で手動で "sudo reboot" を実行してください。\n\n'
            ;;
        yes)
            printf '\n    30 秒後に再起動します (Ctrl+C で中止)...\n\n'
            sleep 30
            systemctl reboot
            ;;
        ask)
            if [[ ! -t 0 ]]; then
                printf '\n    非対話実行のため再起動しません。"sudo reboot" を実行してください。\n\n'
                return
            fi
            printf '\n'
            read -r -p "    ${prompt_reason}のため再起動しますか? [y/N]: " ans
            case "${ans,,}" in
                y|yes) printf '    再起動します...\n'; systemctl reboot ;;
                *)     printf '    再起動しません。後で "sudo reboot" を実行してください。\n\n' ;;
            esac
            ;;
    esac
}

# ---------------------------------------------------------------------------
# メイン
# ---------------------------------------------------------------------------
main() {
    printf '%s\n' "========================================================"
    printf '%s\n' " RHEL / CentOS Stream / Fedora 日本語環境セットアップ"
    printf '%s\n' " ${SCRIPT_NAME} v${SCRIPT_VERSION}"
    printf '%s\n' "========================================================"

    preflight
    detect_target_users
    setup_locale
    setup_timezone
    setup_ime
    install_chrome
    setup_default_browser
    setup_bookmark
    run_updates
    summary
    maybe_reboot
}

main "$@"
