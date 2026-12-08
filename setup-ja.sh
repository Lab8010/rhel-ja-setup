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
# 設定済みの項目は検出して読み飛ばすため、何度実行しても安全です。
#
# 使い方:
#   sudo ./setup-ja.sh [オプション]
#
# リポジトリ: https://github.com/Lab8010/rhel-ja-setup
# ライセンス: MIT
#

set -euo pipefail

readonly SCRIPT_VERSION="2.0.0"
readonly SCRIPT_NAME="${0##*/}"

readonly ROL_URL="https://rol.redhat.com/"
readonly ROL_NAME="Red Hat Online Learning (ROL)"
readonly TARGET_LANG="ja_JP.UTF-8"
readonly TARGET_TZ="Asia/Tokyo"

# 表示幅の計算に UTF-8 ロケールを使う (出力言語は固定して、ログを読みやすくする)
if grep -qiE '^c\.utf-?8$' < <(locale -a 2>/dev/null); then
    export LC_ALL=C.UTF-8
fi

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
既に設定済みの項目は自動的に検出して読み飛ばすため、何度実行しても安全です。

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

declare -a ORIG_ARGS=("$@")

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
# 端末まわり
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
    IS_TTY="yes"
    C_RESET=$'\033[0m';   C_BOLD=$'\033[1m';    C_DIM=$'\033[2m'
    C_BLUE=$'\033[1;34m'; C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'; C_RED=$'\033[1;31m'; C_CYAN=$'\033[36m'
else
    IS_TTY="no"
    C_RESET=""; C_BOLD=""; C_DIM=""
    C_BLUE=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_CYAN=""
fi

TERM_COLS=80
if [[ "$IS_TTY" == "yes" ]]; then
    TERM_COLS="$(tput cols 2>/dev/null || echo 80)"
    [[ "$TERM_COLS" -ge 60 ]] || TERM_COLS=60
    [[ "$TERM_COLS" -le 120 ]] || TERM_COLS=120
fi

# Linux の素のコンソールでは罫線や点字が化けるので ASCII に落とす
if [[ "${TERM:-}" == "linux" || "${LC_ALL:-${LANG:-}}" != *[Uu][Tt][Ff]* ]]; then
    G_OK="+"; G_SAME="-"; G_WARN="!"; G_FAIL="x"; G_INFO=">"
    G_BAR_ON="#"; G_BAR_OFF="."; G_RULE="="
    SPIN_FRAMES=('|' '/' '-' $'\\')
else
    G_OK="✔"; G_SAME="•"; G_WARN="!"; G_FAIL="✘"; G_INFO="»"
    G_BAR_ON="█"; G_BAR_OFF="░"; G_RULE="━"
    SPIN_FRAMES=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
fi

cursor_hide() { [[ "$IS_TTY" == "yes" ]] && printf '\033[?25l' || true; }
cursor_show() { [[ "$IS_TTY" == "yes" ]] && printf '\033[?25h' || true; }
trap 'cursor_show' EXIT
trap 'cursor_show; printf "\n中断されました。\n"; exit 130' INT TERM

# 文字列の表示幅 (全角を 2 桁として数える)
dwidth() {
    local s="$1" w=0 i c
    for (( i = 0; i < ${#s}; i++ )); do
        c="${s:i:1}"
        if [[ "$c" == [[:ascii:]] ]]; then w=$((w + 1)); else w=$((w + 2)); fi
    done
    printf '%d' "$w"
}

# 表示幅をそろえて右側を空白で埋める
pad() {
    local s="$1" target="$2" w n
    w="$(dwidth "$s")"
    n=$((target - w))
    (( n < 0 )) && n=0
    printf '%s%*s' "$s" "$n" ""
}

repeat_char() {
    local n="$1" ch="$2" out="" i
    for (( i = 0; i < n; i++ )); do out+="$ch"; done
    printf '%s' "$out"
}

# ---------------------------------------------------------------------------
# ログと進捗表示
# ---------------------------------------------------------------------------
LOGFILE="/var/log/setup-ja-$(date +%Y%m%d-%H%M%S).log"

init_log() {
    if ! : > "$LOGFILE" 2>/dev/null; then
        LOGFILE="/tmp/setup-ja-$(date +%Y%m%d-%H%M%S).log"
        : > "$LOGFILE"
    fi
    {
        printf '=== %s v%s ===\n' "$SCRIPT_NAME" "$SCRIPT_VERSION"
        printf 'date : %s\n' "$(date -Is)"
        printf 'args : %s\n' "$*"
    } >> "$LOGFILE"
}

logline() { printf '%s\n' "$*" >> "$LOGFILE"; }

STEP_IDX=0
STEP_TOTAL=0
STEP_START=0
RUN_START=$SECONDS
STEP_CHANGED=0
STEP_SAME=0
STEP_FAILED=0
STEP_SKIPPED=0
CURRENT_STEP_LABEL=""
declare -a STEP_RESULTS=()
declare -a WARNINGS=()

# 各ステップの見出しと全体の進捗バー
step_begin() {
    local label="$1"
    STEP_IDX=$((STEP_IDX + 1))
    STEP_START=$SECONDS
    STEP_CHANGED=0; STEP_SAME=0; STEP_FAILED=0; STEP_SKIPPED=0
    CURRENT_STEP_LABEL="$label"

    local pct=$(( STEP_IDX * 100 / STEP_TOTAL ))
    local width=18
    local filled=$(( pct * width / 100 ))
    local bar
    bar="$(repeat_char "$filled" "$G_BAR_ON")$(repeat_char $((width - filled)) "$G_BAR_OFF")"

    local head="[${STEP_IDX}/${STEP_TOTAL}] ${label}"
    local tail="${bar} ${pct}%"
    local used=$(( $(dwidth "$head") + $(dwidth "$tail") + 6 ))
    local fill=$(( TERM_COLS - used ))
    (( fill < 1 )) && fill=1

    printf '\n%s%s%s %s%s %s%s%s %s%s\n' \
        "$C_BLUE" "$(repeat_char 2 "$G_RULE")" "$C_RESET" \
        "$C_BOLD" "$head" "$C_RESET" \
        "$C_DIM" "$(repeat_char "$fill" "$G_RULE")" "$tail" "$C_RESET"

    logline ""
    logline "########## [${STEP_IDX}/${STEP_TOTAL}] ${label} ##########"
}

step_end() {
    local elapsed=$((SECONDS - STEP_START))
    local status detail

    if (( STEP_FAILED > 0 )); then
        status="一部失敗"
    elif (( STEP_SKIPPED > 0 && STEP_CHANGED == 0 && STEP_SAME == 0 )); then
        status="スキップ"
    elif (( STEP_CHANGED > 0 )); then
        status="変更あり"
    else
        status="変更なし"
    fi

    detail="変更 ${STEP_CHANGED} / 設定済み ${STEP_SAME}"
    (( STEP_FAILED > 0 )) && detail+=" / 失敗 ${STEP_FAILED}"

    STEP_RESULTS+=("${CURRENT_STEP_LABEL}|${status}")
    printf '   %s%s %s (%d秒)%s\n' "$C_DIM" "$G_INFO" "$status" "$elapsed" "$C_RESET"
    logline "---------- ${status} (${elapsed}s) ----------"
}

# 変更を行った
did()  {
    STEP_CHANGED=$((STEP_CHANGED + 1))
    printf '   %s%s%s %s %s\n' "$C_GREEN" "$G_OK" "$C_RESET" "$(pad "$1" 26)" "${2:-}"
    logline "[CHANGED] $1 : ${2:-}"
}
# 既に設定済みだった
same() {
    STEP_SAME=$((STEP_SAME + 1))
    printf '   %s%s%s %s %s%s%s\n' "$C_CYAN" "$G_SAME" "$C_RESET" "$(pad "$1" 26)" "$C_DIM" "${2:-設定済み}" "$C_RESET"
    logline "[OK-ALREADY] $1 : ${2:-設定済み}"
}
# 参考情報
info() {
    printf '   %s%s %s%s\n' "$C_DIM" "$G_INFO" "$*" "$C_RESET"
    logline "[INFO] $*"
}
# 意図的に行わなかった
skipped() {
    STEP_SKIPPED=$((STEP_SKIPPED + 1))
    printf '   %s%s %s%s\n' "$C_DIM" "$G_INFO" "$*" "$C_RESET"
    logline "[SKIP] $*"
}
# 続行はできるが問題があった
warn() {
    STEP_FAILED=$((STEP_FAILED + 1))
    WARNINGS+=("$*")
    printf '   %s%s%s %s\n' "$C_YELLOW" "$G_WARN" "$C_RESET" "$*"
    logline "[WARN] $*"
}
# 続行不能
die() {
    cursor_show
    printf '\n%s%s エラー:%s %s\n' "$C_RED" "$G_FAIL" "$C_RESET" "$*" >&2
    printf '   ログ: %s\n\n' "$LOGFILE" >&2
    logline "[FATAL] $*"
    exit 1
}

# 時間のかかる処理を、スピナーと経過秒数つきで実行する。
#   run_task "説明" コマンド...
run_task() {
    local desc="$1"; shift
    local taskfile start rc=0
    taskfile="$(mktemp /tmp/setup-ja-task.XXXXXX)"
    start=$SECONDS

    logline "[RUN] $*"

    if [[ "$IS_TTY" != "yes" ]]; then
        printf '   %s %s ...\n' "$G_INFO" "$desc"
        "$@" >>"$taskfile" 2>&1 </dev/null || rc=$?
        cat "$taskfile" >> "$LOGFILE"
        rm -f "$taskfile"
        if (( rc == 0 )); then
            printf '   %s %s (%d秒)\n' "$G_OK" "$desc" $((SECONDS - start))
        fi
        return "$rc"
    fi

    cursor_hide
    "$@" >>"$taskfile" 2>&1 </dev/null &
    local pid=$!
    local i=0 frame last budget
    budget=$(( TERM_COLS - $(dwidth "$desc") - 22 ))
    (( budget < 0 )) && budget=0

    while kill -0 "$pid" 2>/dev/null; do
        frame="${SPIN_FRAMES[i % ${#SPIN_FRAMES[@]}]}"
        last=""
        if (( budget > 8 )); then
            last="$(tail -n 1 "$taskfile" 2>/dev/null \
                    | tr -d '\r' | tr -cd '[:print:][:space:]' \
                    | tr -s ' ' | cut -c "1-${budget}")"
        fi
        printf '\r\033[2K   %s%s%s %s %s(%ds)%s %s%s%s' \
            "$C_BLUE" "$frame" "$C_RESET" "$desc" \
            "$C_DIM" $((SECONDS - start)) "$C_RESET" \
            "$C_DIM" "$last" "$C_RESET"
        sleep 0.12
        i=$((i + 1))
    done
    wait "$pid" || rc=$?
    cursor_show
    printf '\r\033[2K'

    cat "$taskfile" >> "$LOGFILE"
    rm -f "$taskfile"

    if (( rc == 0 )); then
        printf '   %s%s%s %s %s(%d秒)%s\n' \
            "$C_GREEN" "$G_OK" "$C_RESET" "$desc" "$C_DIM" $((SECONDS - start)) "$C_RESET"
    fi
    return "$rc"
}

# 失敗したタスクのログ末尾を見せる
show_task_log() {
    printf '   %s--- ログ末尾 (%s) ---%s\n' "$C_DIM" "$LOGFILE" "$C_RESET"
    tail -n 8 "$LOGFILE" | sed 's/^/     /'
}

# ---------------------------------------------------------------------------
# 冪等な書き込みヘルパー
# ---------------------------------------------------------------------------
# write_file <path> <mode>  (内容は標準入力)
#   内容が同じなら 1、書き換えたら 0 を返す
write_file() {
    local path="$1" mode="${2:-0644}" content current
    content="$(cat)"
    if [[ -f "$path" ]]; then
        current="$(cat "$path")"
        if [[ "$current" == "$content" ]]; then
            chmod "$mode" "$path" 2>/dev/null || true
            return 1
        fi
    fi
    mkdir -p "$(dirname "$path")"
    printf '%s\n' "$content" > "$path"
    chmod "$mode" "$path"
    logline "[WRITE] $path"
    return 0
}

pkg_installed() { rpm -q "$1" >/dev/null 2>&1; }

# 未導入のものだけをインストールする
ensure_packages() {
    local label="$1"; shift
    local missing=() p
    for p in "$@"; do
        pkg_installed "$p" || missing+=("$p")
    done
    if [[ ${#missing[@]} -eq 0 ]]; then
        same "$label" "導入済み ($*)"
        return 0
    fi
    if run_task "${label}をインストール中 (${missing[*]})" dnf -y install "${missing[@]}"; then
        did "$label" "インストール: ${missing[*]}"
        return 0
    fi
    return 1
}

user_home() { getent passwd "$1" | cut -d: -f6; }

chown_user() {
    local u="$1" p="$2" g
    g="$(id -gn "$u")"
    chown -R "${u}:${g}" "$p"
}

current_lang() {
    local l=""
    l="$(localectl status 2>/dev/null | sed -n 's/.*LANG=\([^ ]*\).*/\1/p' | head -1)" || true
    [[ -n "$l" ]] || l="$(sed -n 's/^LANG=//p' /etc/locale.conf 2>/dev/null | head -1)" || true
    printf '%s' "$l"
}

current_tz() {
    local t=""
    t="$(timedatectl show -p Timezone --value 2>/dev/null)" || true
    [[ -n "$t" ]] || t="$(readlink -f /etc/localtime 2>/dev/null | sed 's|^.*/zoneinfo/||')" || true
    printf '%s' "$t"
}

# ===========================================================================
# ステップ本体
# ===========================================================================

# ---------------------------------------------------------------------------
# 事前チェック
# ---------------------------------------------------------------------------
preflight() {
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
    same "ディストリビューション" "$DISTRO_NAME"

    command -v dnf >/dev/null 2>&1 || die "dnf が見つかりません。"

    ARCH="$(uname -m)"
    same "アーキテクチャー" "$ARCH"

    if [[ -d /run/systemd/system ]]; then
        same "systemd" "稼働中 (localectl / timedatectl を使用)"
    else
        info "systemd が稼働していません。設定ファイルを直接書き込みます。"
    fi

    if getent hosts dl.google.com >/dev/null 2>&1; then
        same "ネットワーク" "名前解決 OK"
    else
        warn "dl.google.com の名前解決に失敗しました。ネットワーク/DNS を確認してください。"
    fi

    if [[ "$DISTRO_ID" == "rhel" ]] && command -v subscription-manager >/dev/null 2>&1; then
        if subscription-manager status >/dev/null 2>&1; then
            same "サブスクリプション" "登録済み"
        else
            warn "RHEL がサブスクリプション未登録の可能性があります。dnf が失敗する場合は 'subscription-manager register' を先に実行してください。"
        fi
    fi

    info "ログ: ${LOGFILE}"
}

# ---------------------------------------------------------------------------
# 対象ユーザーの決定
# ---------------------------------------------------------------------------
TARGET_USERS=()

detect_target_users() {
    if [[ -n "$OPT_USER" ]]; then
        id "$OPT_USER" >/dev/null 2>&1 || die "ユーザー '${OPT_USER}' が存在しません。"
        TARGET_USERS=("$OPT_USER")
        same "対象ユーザー" "--user の指定: ${OPT_USER}"
    elif [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        TARGET_USERS=("$SUDO_USER")
        same "対象ユーザー" "sudo 実行元: ${SUDO_USER}"
    else
        mapfile -t TARGET_USERS < <(
            awk -F: '$3 >= 1000 && $3 < 65534 && $7 !~ /(nologin|false|sync)$/ {print $1}' /etc/passwd
        )
        same "対象ユーザー" "UID>=1000 の全ユーザー: ${TARGET_USERS[*]:-(なし)}"
    fi

    if [[ ${#TARGET_USERS[@]} -eq 0 ]]; then
        warn "対象となる一般ユーザーが見つかりませんでした。システム全体の設定と /etc/skel のみ適用します。"
    fi
    info "新規作成されるユーザーには /etc/skel 経由で同じ設定が引き継がれます。"
}

# ---------------------------------------------------------------------------
# ロケール (言語 / 地域)
# ---------------------------------------------------------------------------
setup_locale() {
    if ! ensure_packages "日本語言語パック" glibc-langpack-ja langpacks-ja; then
        if ! pkg_installed glibc-langpack-ja; then
            run_task "ロケール本体をインストール中" dnf -y install glibc-langpack-ja \
                || die "glibc-langpack-ja のインストールに失敗しました。ログ: ${LOGFILE}"
            did "日本語言語パック" "インストール: glibc-langpack-ja"
        fi
        warn "langpacks-ja を導入できませんでした (日本語フォントが不足する可能性があります)。"
    fi

    local now
    now="$(current_lang)"
    if [[ "$now" == "$TARGET_LANG" ]]; then
        same "システムロケール" "LANG=${TARGET_LANG}"
    elif localectl set-locale "LANG=${TARGET_LANG}" >>"$LOGFILE" 2>&1; then
        did "システムロケール" "${now:-未設定} → LANG=${TARGET_LANG}"
    else
        printf 'LANG=%s\n' "$TARGET_LANG" > /etc/locale.conf
        did "システムロケール" "LANG=${TARGET_LANG} (/etc/locale.conf に直接書き込み)"
        info "localectl が使用できないため設定ファイルを直接編集しました。"
    fi

    # キーボード配列
    if [[ -n "$OPT_KEYMAP" ]]; then
        local cur_km=""
        cur_km="$(localectl status 2>/dev/null | sed -n 's/.*VC Keymap: *//p' | head -1)" || true
        [[ -n "$cur_km" ]] || cur_km="$(sed -n 's/^KEYMAP=//p' /etc/vconsole.conf 2>/dev/null | head -1)" || true
        if [[ "$cur_km" == "$OPT_KEYMAP" ]]; then
            same "キーボード配列" "$OPT_KEYMAP"
        elif localectl set-keymap "$OPT_KEYMAP" >>"$LOGFILE" 2>&1 \
             && localectl set-x11-keymap "$OPT_KEYMAP" >>"$LOGFILE" 2>&1; then
            did "キーボード配列" "${cur_km:-未設定} → ${OPT_KEYMAP}"
        else
            printf 'KEYMAP=%s\nFONT=eurlatgr\n' "$OPT_KEYMAP" > /etc/vconsole.conf
            did "キーボード配列" "${OPT_KEYMAP} (/etc/vconsole.conf に直接書き込み)"
            warn "localectl が使用できないため X11 側の配列は未設定です。"
        fi
    else
        skipped "キーボード配列は変更しません (日本語配列なら --keymap jp)"
    fi

    # GNOME / GDM に伝えるユーザー単位の表示言語
    local u svc_dir="/var/lib/AccountsService/users"
    mkdir -p "$svc_dir"
    for u in "${TARGET_USERS[@]:-}"; do
        [[ -n "$u" ]] || continue
        local f="${svc_dir}/${u}" cur=""
        if [[ -f "$f" ]]; then
            cur="$(sed -n 's/^Language=//p' "$f" | head -1)" || true
            if [[ "$cur" == "$TARGET_LANG" ]]; then
                same "GNOME 表示言語 (${u})" "$TARGET_LANG"
                continue
            fi
            if grep -q '^Language=' "$f"; then
                sed -i "s|^Language=.*|Language=${TARGET_LANG}|" "$f"
            else
                sed -i "0,/^\[User\]/s//[User]\nLanguage=${TARGET_LANG}/" "$f"
            fi
        else
            printf '[User]\nLanguage=%s\nFormatsLocale=%s\n' "$TARGET_LANG" "$TARGET_LANG" > "$f"
        fi
        chmod 0600 "$f"
        did "GNOME 表示言語 (${u})" "${cur:-未設定} → ${TARGET_LANG}"
    done
}

# ---------------------------------------------------------------------------
# タイムゾーン
# ---------------------------------------------------------------------------
setup_timezone() {
    local now
    now="$(current_tz)"
    if [[ "$now" == "$TARGET_TZ" ]]; then
        same "タイムゾーン" "$TARGET_TZ"
    elif timedatectl set-timezone "$TARGET_TZ" >>"$LOGFILE" 2>&1; then
        did "タイムゾーン" "${now:-未設定} → ${TARGET_TZ}"
    else
        ln -sf "/usr/share/zoneinfo/${TARGET_TZ}" /etc/localtime
        did "タイムゾーン" "${TARGET_TZ} (/etc/localtime を直接張り替え)"
        info "timedatectl が使用できないためシンボリックリンクを更新しました。"
    fi

    if [[ ! -d /run/systemd/system ]] || ! command -v timedatectl >/dev/null 2>&1; then
        skipped "NTP 時刻同期は systemd 稼働時のみ設定します"
    else
        local ntp=""
        ntp="$(timedatectl show -p NTP --value 2>/dev/null)" || true
        if [[ "$ntp" == "yes" ]]; then
            same "NTP 時刻同期" "有効"
        elif timedatectl set-ntp true >>"$LOGFILE" 2>&1; then
            did "NTP 時刻同期" "無効 → 有効"
        else
            warn "NTP 同期を有効化できませんでした (chronyd が未インストールの可能性)。"
        fi
    fi

    same "現在時刻" "$(date '+%Y-%m-%d %H:%M:%S %Z')"
}

# ---------------------------------------------------------------------------
# 日本語入力 (ibus-anthy)
# ---------------------------------------------------------------------------
readonly DCONF_IME_FILE="/etc/dconf/db/local.d/00-japanese-input"

setup_ime() {
    if ! ensure_packages "日本語入力" ibus ibus-anthy; then
        warn "ibus-anthy のインストールに失敗しました。日本語入力は手動で設定してください。"
        show_task_log
        return 0
    fi

    local dconf_changed="no"

    # dconf プロファイルに system-db:local があることを確認
    if [[ ! -f /etc/dconf/profile/user ]]; then
        mkdir -p /etc/dconf/profile
        printf 'user-db:user\nsystem-db:local\n' > /etc/dconf/profile/user
        did "dconf プロファイル" "作成: /etc/dconf/profile/user"
        dconf_changed="yes"
    elif grep -q '^system-db:local$' /etc/dconf/profile/user; then
        same "dconf プロファイル" "system-db:local 登録済み"
    else
        printf 'system-db:local\n' >> /etc/dconf/profile/user
        did "dconf プロファイル" "system-db:local を追記"
        dconf_changed="yes"
    fi

    if write_file "$DCONF_IME_FILE" 0644 <<'EOF'
# setup-ja.sh が生成 - 日本語入力のシステム既定値
[org/gnome/desktop/input-sources]
sources=[('xkb', 'us'), ('ibus', 'anthy')]
per-window=false
EOF
    then
        did "入力ソースの既定値" "日本語 (Anthy) を追加"
        dconf_changed="yes"
    else
        same "入力ソースの既定値" "日本語 (Anthy) 登録済み"
    fi

    if [[ "$dconf_changed" == "no" && -f /etc/dconf/db/local ]]; then
        same "dconf データベース" "更新不要"
    elif command -v dconf >/dev/null 2>&1; then
        if run_task "dconf データベースを更新中" dconf update; then
            did "dconf データベース" "反映しました"
        else
            warn "dconf update に失敗しました。"
        fi
    else
        warn "dconf コマンドが無いため入力ソースの既定値を反映できませんでした。"
    fi

    info "切り替えは Super+Space。ログイン中のユーザーは次回ログイン時から有効です。"
}

# ---------------------------------------------------------------------------
# Google Chrome のインストール
# ---------------------------------------------------------------------------
BROWSER_DESKTOP=""
BROWSER_POLICY_DIR=""
BROWSER_CONFIG_DIR=""
BROWSER_LABEL=""

select_chrome() {
    BROWSER_DESKTOP="google-chrome.desktop"
    BROWSER_POLICY_DIR="/etc/opt/chrome/policies/managed"
    BROWSER_CONFIG_DIR=".config/google-chrome"
    BROWSER_LABEL="Google Chrome"
}

select_chromium() {
    BROWSER_DESKTOP="chromium-browser.desktop"
    [[ -f /usr/share/applications/chromium-browser.desktop ]] || BROWSER_DESKTOP="chromium.desktop"
    BROWSER_POLICY_DIR="/etc/chromium/policies/managed"
    BROWSER_CONFIG_DIR=".config/chromium"
    BROWSER_LABEL="Chromium"
}

install_chrome() {
    # 既に Chromium だけが入っている環境でも、x86_64 なら Chrome を入れる方針
    if [[ "$ARCH" != "x86_64" ]]; then
        info "Google Chrome for Linux は x86_64 のみ提供されています (現在: ${ARCH})。"
        install_chromium
        return 0
    fi

    if write_file /etc/yum.repos.d/google-chrome.repo 0644 <<'EOF'
[google-chrome]
name=google-chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub
EOF
    then
        did "Chrome リポジトリー" "登録: /etc/yum.repos.d/google-chrome.repo"
    else
        same "Chrome リポジトリー" "登録済み"
    fi

    if grep -qi 'google' < <(rpm -q gpg-pubkey --qf '%{SUMMARY}\n' 2>/dev/null); then
        same "Google 署名鍵" "インポート済み"
    elif rpm --import https://dl.google.com/linux/linux_signing_key.pub >>"$LOGFILE" 2>&1; then
        did "Google 署名鍵" "インポートしました"
    else
        warn "Google の署名鍵をインポートできませんでした。インストールに失敗する可能性があります。"
    fi

    if pkg_installed google-chrome-stable; then
        select_chrome
        same "Google Chrome" "$(rpm -q --qf '%{VERSION}' google-chrome-stable) インストール済み"
        if [[ "$OPT_SKIP_UPDATE" == "yes" ]]; then
            info "更新は --skip-update で省略されます。"
        else
            info "新しいバージョンがあれば、後続のシステム更新で適用されます。"
        fi
        return 0
    fi

    if run_task "Google Chrome をダウンロードしてインストール中" dnf -y install google-chrome-stable; then
        select_chrome
        did "Google Chrome" "$(rpm -q --qf '%{VERSION}' google-chrome-stable 2>/dev/null || echo インストール完了)"
        return 0
    fi

    warn "Google Chrome のインストールに失敗しました。Chromium で代替します。"
    show_task_log
    rm -f /etc/yum.repos.d/google-chrome.repo
    install_chromium
}

install_chromium() {
    if command -v chromium-browser >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1; then
        select_chromium
        same "Chromium" "インストール済み"
        return 0
    fi

    if ! run_task "Chromium をインストール中" dnf -y install chromium; then
        info "標準リポジトリーに chromium がありません。EPEL の有効化を試みます。"
        if run_task "EPEL を有効化中" dnf -y install epel-release \
           || run_task "EPEL を有効化中 (直接 URL)" dnf -y install \
                "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${DISTRO_VER%%.*}.noarch.rpm"; then
            run_task "Chromium をインストール中 (EPEL)" dnf -y install chromium || true
        fi
    fi

    if command -v chromium-browser >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1; then
        select_chromium
        did "Chromium" "インストールしました"
    else
        warn "Chromium もインストールできませんでした。ブラウザー関連の設定はスキップされます。"
        show_task_log
    fi
}

# ---------------------------------------------------------------------------
# 既定のブラウザー設定
# ---------------------------------------------------------------------------
setup_default_browser() {
    if [[ -z "$BROWSER_DESKTOP" ]]; then
        skipped "ブラウザーが未インストールのため設定しません"
        return 0
    fi

    if [[ ! -f "/usr/share/applications/${BROWSER_DESKTOP}" ]]; then
        warn "${BROWSER_DESKTOP} が見つかりません。既定ブラウザーの設定をスキップします。"
        return 0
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

    if printf '%s' "$mimeapps" | write_file /etc/xdg/mimeapps.list 0644; then
        did "システム既定" "/etc/xdg/mimeapps.list"
    else
        same "システム既定" "/etc/xdg/mimeapps.list"
    fi

    if printf '%s' "$mimeapps" | write_file /etc/skel/.config/mimeapps.list 0644; then
        did "新規ユーザー既定" "/etc/skel/.config/mimeapps.list"
    else
        same "新規ユーザー既定" "/etc/skel/.config/mimeapps.list"
    fi

    local u home
    for u in "${TARGET_USERS[@]:-}"; do
        [[ -n "$u" ]] || continue
        home="$(user_home "$u")"
        if [[ ! -d "$home" ]]; then
            warn "ホームディレクトリーが見つかりません: ${u}"
            continue
        fi
        if printf '%s' "$mimeapps" | write_file "${home}/.config/mimeapps.list" 0644; then
            chown_user "$u" "${home}/.config/mimeapps.list"
            did "既定ブラウザー (${u})" "$BROWSER_LABEL"
        else
            same "既定ブラウザー (${u})" "$BROWSER_LABEL"
        fi
    done

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database /usr/share/applications >>"$LOGFILE" 2>&1 || true
    fi
}

# ---------------------------------------------------------------------------
# ブックマークバーに ROL を登録
# ---------------------------------------------------------------------------

# 既存の Bookmarks に ROL を追記する Python スクリプト
#   終了コード 0=追加した / 1=既にある / 3=構造が想定外 / その他=エラー
write_merge_script() {
    cat > "$1" <<'PYEOF'
import datetime
import json
import os
import shutil
import sys
import uuid

path, name, url = sys.argv[1], sys.argv[2], sys.argv[3]

with open(path, encoding="utf-8") as fh:
    data = json.load(fh)

roots = data.get("roots")
if not isinstance(roots, dict) or not isinstance(roots.get("bookmark_bar"), dict):
    sys.exit(3)


def walk(node):
    yield node
    for child in node.get("children") or []:
        if isinstance(child, dict):
            yield from walk(child)


nodes = [n for r in roots.values() if isinstance(r, dict) for n in walk(r)]

want = url.rstrip("/")
for n in nodes:
    if n.get("type") == "url" and str(n.get("url", "")).rstrip("/") == want:
        sys.exit(1)

max_id = 0
for n in nodes:
    try:
        max_id = max(max_id, int(n.get("id", 0)))
    except (TypeError, ValueError):
        pass

stamp = str((int(datetime.datetime.now().timestamp()) + 11644473600) * 1000000)
roots["bookmark_bar"].setdefault("children", []).append({
    "date_added": stamp,
    "date_last_used": "0",
    "guid": str(uuid.uuid4()),
    "id": str(max_id + 1),
    "name": name,
    "type": "url",
    "url": url,
})

# 内容を変えたので、Chrome 側で再計算させるため checksum は落とす
data.pop("checksum", None)

shutil.copy2(path, path + ".bak-setup-ja")
tmp = path + ".tmp-setup-ja"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, ensure_ascii=False, indent=3)
os.replace(tmp, path)
sys.exit(0)
PYEOF
}

bookmarks_seed_json() {
    local stamp
    stamp=$(( ( $(date +%s) + 11644473600 ) * 1000000 ))
    cat <<EOF
{
   "roots": {
      "bookmark_bar": {
         "children": [ {
            "date_added": "${stamp}",
            "date_last_used": "0",
            "guid": "4f8e2a16-7c3b-4d59-9f21-6ab0c5d7e834",
            "id": "4",
            "name": "${ROL_NAME}",
            "type": "url",
            "url": "${ROL_URL}"
         } ],
         "date_added": "${stamp}",
         "date_last_used": "0",
         "date_modified": "${stamp}",
         "guid": "00000000-0000-4000-a000-000000000002",
         "id": "1",
         "name": "Bookmarks bar",
         "type": "folder"
      },
      "other": {
         "children": [  ],
         "date_added": "${stamp}",
         "date_last_used": "0",
         "date_modified": "0",
         "guid": "00000000-0000-4000-a000-000000000003",
         "id": "2",
         "name": "Other bookmarks",
         "type": "folder"
      },
      "synced": {
         "children": [  ],
         "date_added": "${stamp}",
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
}

setup_bookmark() {
    if [[ -z "$BROWSER_DESKTOP" ]]; then
        skipped "ブラウザーが未インストールのため設定しません"
        return 0
    fi

    # (a) 管理ポリシー: 全ユーザーに確実に配布する
    if write_file "${BROWSER_POLICY_DIR}/10-rol-bookmark.json" 0644 <<EOF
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
    then
        did "管理ポリシー" "${BROWSER_POLICY_DIR}/10-rol-bookmark.json"
    else
        same "管理ポリシー" "${BROWSER_POLICY_DIR}/10-rol-bookmark.json"
    fi

    local merge_script=""
    if command -v python3 >/dev/null 2>&1; then
        merge_script="$(mktemp /tmp/setup-ja-merge.XXXXXX.py)"
        write_merge_script "$merge_script"
    fi

    # (b) /etc/skel: 今後作られるユーザー向け
    apply_bookmark_to_dir "/etc/skel/${BROWSER_CONFIG_DIR}" "新規ユーザー" "" "$merge_script"

    # (c) 既存ユーザー
    local u home
    for u in "${TARGET_USERS[@]:-}"; do
        [[ -n "$u" ]] || continue
        home="$(user_home "$u")"
        [[ -d "$home" ]] || continue
        apply_bookmark_to_dir "${home}/${BROWSER_CONFIG_DIR}" "$u" "$u" "$merge_script"
    done

    [[ -z "$merge_script" ]] || rm -f "$merge_script"
    info "ユーザーが消してもポリシー側のリンクは残ります (chrome://policy で確認可)。"
}

# ブラウザーが起動中かどうか。起動中に Bookmarks を書き換えると、
# 終了時にメモリー上の内容で上書きされて変更が失われる。
browser_running() {
    local owner="$1" base="$2"
    [[ -n "$owner" ]] || return 1
    if command -v pgrep >/dev/null 2>&1; then
        pgrep -u "$owner" -f 'chrome|chromium' >/dev/null 2>&1
        return $?
    fi
    # pgrep が無い環境では、プロファイルのロックの有無で判断する
    [[ -L "${base}/SingletonLock" ]]
}

# apply_bookmark_to_dir <プロファイル親dir> <表示名> <所有ユーザー|空> <mergeスクリプト|空>
apply_bookmark_to_dir() {
    local base="$1" label="$2" owner="$3" merge="$4"
    local bm="${base}/Default/Bookmarks"

    if [[ ! -e "$bm" ]]; then
        mkdir -p "${base}/Default"
        bookmarks_seed_json > "$bm"
        : > "${base}/First Run"
        [[ -z "$owner" ]] || chown_user "$owner" "$base"
        did "ブックマーク (${label})" "新規作成してバーに追加"
        return 0
    fi

    if [[ -z "$merge" ]]; then
        warn "python3 が無いため ${label} の既存ブックマークは変更できません (ポリシー側のみ有効)。"
        return 0
    fi

    if browser_running "$owner" "$base"; then
        warn "${label} はブラウザー起動中のため既存ブックマークを変更しませんでした。終了後に再実行してください。"
        return 0
    fi

    local rc=0
    python3 -I "$merge" "$bm" "$ROL_NAME" "$ROL_URL" >>"$LOGFILE" 2>&1 || rc=$?
    case "$rc" in
        0)
            [[ -z "$owner" ]] || chown_user "$owner" "$base"
            did "ブックマーク (${label})" "既存のバーに追加 (.bak-setup-ja を保存)"
            ;;
        1) same "ブックマーク (${label})" "${ROL_URL} は登録済み" ;;
        3) warn "${label} の Bookmarks が想定の形式ではないため変更しませんでした。" ;;
        *) warn "${label} の Bookmarks 更新に失敗しました (終了コード ${rc})。" ;;
    esac
}

# ---------------------------------------------------------------------------
# システム更新
# ---------------------------------------------------------------------------
REBOOT_NEEDED="no"

run_updates() {
    local count=0
    if run_task "更新を確認中" bash -c \
        'dnf -q check-update > /tmp/setup-ja-checkupdate.txt 2>/dev/null; rc=$?; [ $rc -eq 0 ] || [ $rc -eq 100 ]'; then
        count="$(awk '/^Obsoleting Packages/{exit} NF>=3 && $1 ~ /\./ {c++} END{print c+0}' \
                 /tmp/setup-ja-checkupdate.txt 2>/dev/null || echo 0)"
        rm -f /tmp/setup-ja-checkupdate.txt
    else
        warn "更新の確認に失敗しました。リポジトリーの設定を確認してください。"
        show_task_log
        return 0
    fi

    if (( count == 0 )); then
        same "システム更新" "適用可能な更新はありません"
    else
        info "${count} 個のパッケージに更新があります。"
        if run_task "${count} 個のパッケージを更新中" dnf -y upgrade; then
            did "システム更新" "${count} 個のパッケージを更新"
        else
            warn "一部のパッケージ更新に失敗しました。"
            show_task_log
        fi
    fi

    if ! command -v needs-restarting >/dev/null 2>&1; then
        dnf -y install dnf-utils dnf-plugins-core >>"$LOGFILE" 2>&1 || true
    fi
    if command -v needs-restarting >/dev/null 2>&1; then
        if needs-restarting -r >>"$LOGFILE" 2>&1; then
            same "再起動の要否" "不要 (カーネル等の更新なし)"
        else
            REBOOT_NEEDED="yes"
            info "カーネルまたはコアライブラリーが更新されたため、再起動が必要です。"
        fi
    fi
}

# ---------------------------------------------------------------------------
# 結果表示と再起動
# ---------------------------------------------------------------------------
summary() {
    local total=$((SECONDS - RUN_START))

    printf '\n%s%s%s\n' "$C_BLUE" "$(repeat_char "$TERM_COLS" "$G_RULE")" "$C_RESET"
    printf '%s セットアップ完了  (所要 %d分%d秒)%s\n' "$C_BOLD" $((total / 60)) $((total % 60)) "$C_RESET"
    printf '%s%s%s\n\n' "$C_BLUE" "$(repeat_char "$TERM_COLS" "$G_RULE")" "$C_RESET"

    printf '  %s %s\n' "$(pad "ステップ" 34)" "結果"
    printf '  %s\n' "$(repeat_char $((TERM_COLS - 4)) '-')"
    local r label status color
    for r in "${STEP_RESULTS[@]}"; do
        label="${r%%|*}"
        status="${r##*|}"
        case "$status" in
            変更あり)   color="$C_GREEN" ;;
            変更なし)   color="$C_CYAN" ;;
            一部失敗)   color="$C_YELLOW" ;;
            *)          color="$C_DIM" ;;
        esac
        printf '  %s %s%s%s\n' "$(pad "$label" 34)" "$color" "$status" "$C_RESET"
    done
    printf '\n'

    local cur_locale cur_tz
    cur_locale="$(current_lang)"
    cur_tz="$(current_tz)"
    printf '  %s現在の状態%s\n' "$C_BOLD" "$C_RESET"
    printf '    ロケール         : %s\n' "${cur_locale:-不明}"
    printf '    タイムゾーン     : %s\n' "${cur_tz:-不明}"
    printf '    現在時刻         : %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
    printf '    ブラウザー       : %s\n' "${BROWSER_LABEL:-未インストール}"
    printf '    既定のブラウザー : %s\n' "${BROWSER_DESKTOP:-未設定}"
    if [[ -n "$BROWSER_DESKTOP" ]]; then
        printf '    ブックマーク     : %s\n' "$ROL_URL"
    else
        printf '    ブックマーク     : %s\n' "未設定 (ブラウザー未インストール)"
    fi
    printf '    対象ユーザー     : %s\n' "${TARGET_USERS[*]:-(なし)}"
    printf '    ログ             : %s\n' "$LOGFILE"
    printf '\n'

    if [[ ${#WARNINGS[@]} -gt 0 ]]; then
        printf '  %s警告 (%d 件)%s\n' "$C_YELLOW" "${#WARNINGS[@]}" "$C_RESET"
        local w
        for w in "${WARNINGS[@]}"; do printf '    %s %s\n' "$G_WARN" "$w"; done
        printf '\n'
    fi

    printf '  %s設定を完全に反映するには再ログイン、またはシステムの再起動が必要です。%s\n' \
        "$C_YELLOW" "$C_RESET"
}

maybe_reboot() {
    local reason="設定の反映"
    [[ "$REBOOT_NEEDED" == "yes" ]] && reason="カーネル/コアライブラリーの更新"

    case "$OPT_REBOOT" in
        no)
            printf '\n  再起動は行いません。後で "sudo reboot" を実行してください。\n\n'
            ;;
        yes)
            printf '\n  30 秒後に再起動します (Ctrl+C で中止)...\n\n'
            sleep 30
            systemctl reboot
            ;;
        ask)
            if [[ ! -t 0 ]]; then
                printf '\n  非対話実行のため再起動しません。"sudo reboot" を実行してください。\n\n'
                return 0
            fi
            printf '\n'
            local ans=""
            read -r -p "  ${reason}のため再起動しますか? [y/N]: " ans || true
            case "${ans,,}" in
                y|yes) printf '  再起動します...\n'; systemctl reboot ;;
                *)     printf '  再起動しません。後で "sudo reboot" を実行してください。\n\n' ;;
            esac
            ;;
    esac
}

# ---------------------------------------------------------------------------
# 実行計画
# ---------------------------------------------------------------------------
declare -a PLAN=()

build_plan() {
    PLAN=(
        "preflight|事前チェック"
        "detect_target_users|対象ユーザーの確認"
        "setup_locale|言語とロケーション (日本)"
        "setup_timezone|タイムゾーン (Asia/Tokyo)"
    )
    if [[ "$OPT_SKIP_IME" == "no" ]]; then
        PLAN+=("setup_ime|日本語入力 (ibus-anthy)")
    fi
    if [[ "$OPT_SKIP_CHROME" == "no" ]]; then
        PLAN+=("install_chrome|Google Chrome の導入")
        PLAN+=("setup_default_browser|既定のブラウザー設定")
        PLAN+=("setup_bookmark|ブックマークバーへの ROL 登録")
    fi
    if [[ "$OPT_SKIP_UPDATE" == "no" ]]; then
        PLAN+=("run_updates|システム更新")
    fi
    STEP_TOTAL=${#PLAN[@]}
}

print_banner() {
    printf '\n%s%s%s\n' "$C_BLUE" "$(repeat_char "$TERM_COLS" "$G_RULE")" "$C_RESET"
    printf '%s RHEL / CentOS Stream / Fedora  日本語環境セットアップ  v%s%s\n' \
        "$C_BOLD" "$SCRIPT_VERSION" "$C_RESET"
    printf '%s%s%s\n' "$C_BLUE" "$(repeat_char "$TERM_COLS" "$G_RULE")" "$C_RESET"
    printf ' 設定済みの項目は自動で読み飛ばします。全 %d ステップ。\n\n' "$STEP_TOTAL"

    local i entry
    for i in "${!PLAN[@]}"; do
        entry="${PLAN[$i]}"
        printf '   %s%2d.%s %s\n' "$C_DIM" $((i + 1)) "$C_RESET" "${entry##*|}"
    done

    printf '\n   凡例: %s%s%s 変更した  %s%s%s 既に設定済み  %s%s%s 警告\n' \
        "$C_GREEN" "$G_OK" "$C_RESET" "$C_CYAN" "$G_SAME" "$C_RESET" "$C_YELLOW" "$G_WARN" "$C_RESET"
}

# ---------------------------------------------------------------------------
# メイン
# ---------------------------------------------------------------------------
main() {
    [[ "$(id -u)" -eq 0 ]] || {
        printf 'エラー: root 権限が必要です。"sudo ./%s" で実行してください。\n' "$SCRIPT_NAME" >&2
        exit 1
    }

    init_log "${ORIG_ARGS[@]:-}"
    build_plan
    print_banner

    local entry fn label
    for entry in "${PLAN[@]}"; do
        fn="${entry%%|*}"
        label="${entry##*|}"
        step_begin "$label"
        "$fn"
        step_end
    done

    summary
    maybe_reboot
}

main "$@"
