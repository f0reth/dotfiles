# shellcheck shell=bash
#
# bash / zsh / fish の install.sh で共通の処理 (直接実行せず、各 install.sh から source で読み込む)
#
# 以下の変数は OS ごとに場所が違うため、読み込む側で設定する
#   MISE     : mise のパス
#   RUST_BIN : rustup / rustc があるディレクトリ

# 色の定義
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# ログ関数
log_info() { echo -e "${CYAN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }

# dotfiles ディレクトリのパス (このファイルの1つ上の階層)
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# ------------------------------
# 初期化
# ------------------------------
# オプションを解析し、実行できる状態か確認する (各 install.sh の最初に init_installer "$@" で呼び出す)
init_installer() {
    local arg
    SKIP_PACKAGES=false
    for arg in "$@"; do
        case "$arg" in
            --skip-packages | --skip-apt) SKIP_PACKAGES=true ;;
            -h | --help)
                # 呼び出し元の install.sh の先頭のコメントを表示する
                sed -n '3,/^$/p' "$0" | sed 's/^# \{0,1\}//'
                exit 0
                ;;
            *)
                echo "不明なオプション: $arg" >&2
                exit 1
                ;;
        esac
    done

    # root で実行すると chsh や docker グループの対象が root になるため拒否する
    if [ "$(id -u)" -eq 0 ]; then
        log_error "root ではなく通常のユーザーで実行してください (必要なところは sudo を使います)"
        exit 1
    fi

    # dotfiles 内で実行すると mise が mise/config.toml をローカル設定として読み込み、trust を求めるため移動する
    cd "$HOME"
}

# ------------------------------
# 設定のリンク
# ------------------------------
# 既存のファイル/ディレクトリを <パス>.bak_日時 に退避する
backup_item() {
    local path="$1"
    local backup
    backup="$path.bak_$(date +%Y%m%d_%H%M%S)"
    mv "$path" "$backup"
    log_warn "既存のファイルをバックアップ: $backup"
}

# シンボリックリンクを作成する (リンク済みなら何もしない)
create_symlink() {
    local source="$1"
    local target="$2"

    if [ ! -e "$source" ]; then
        log_warn "ソースファイルが存在しません: $source"
        return
    fi

    mkdir -p "$(dirname "$target")"

    if [ -L "$target" ] && [ "$(readlink "$target")" = "$source" ]; then
        log_success "リンク済み: $target"
        return
    fi
    if [ -e "$target" ] || [ -L "$target" ]; then
        backup_item "$target"
    fi

    ln -s "$source" "$target"
    log_success "リンク作成: $target -> $source"
}

# どのシェルでも使う設定をリンクする (シェルごとの設定は各 install.sh でリンクする)
link_common_dotfiles() {
    log_info "共通の設定のシンボリックリンクを作成中... ($DOTFILES_DIR)"

    # mise
    create_symlink "$DOTFILES_DIR/mise/config.toml" "$HOME/.config/mise/config.toml"

    # Yazi
    create_symlink "$DOTFILES_DIR/yazi" "$HOME/.config/yazi"

    # Neovim (LazyVim)
    create_symlink "$DOTFILES_DIR/nvim" "$HOME/.config/nvim"
}

# ------------------------------
# mise
# ------------------------------
install_mise_tools() {
    log_info "mise install を実行します..."
    "$MISE" install
    log_success "mise のツールをインストールしました"
}

# ------------------------------
# Rust
# ------------------------------
# Neovim (LazyVim の rust extra) が使う rust-analyzer は、ツールチェーンとバージョンを揃えるため rustup で入れる
install_rust_analyzer() {
    if ! "$RUST_BIN/rustup" component add rust-analyzer; then
        log_warn "rust-analyzer のインストールに失敗しました (rustup default stable を実行してから再実行してください)"
    fi
}

# ------------------------------
# Docker
# ------------------------------
# グループとサービスを設定する (Docker 本体は OS ごとの方法で先にインストールしておく)
setup_docker() {
    # Docker グループに現在のユーザーを追加
    getent group docker >/dev/null || sudo groupadd docker
    if id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
        log_success "$USER は docker グループに所属しています"
    else
        log_info "docker グループに $USER を追加中..."
        sudo usermod -aG docker "$USER"
        log_success "docker グループに $USER を追加しました (再ログイン後に反映)"
    fi

    # Docker サービスを有効化して起動 (systemd が無い WSL では省略)
    if [ -d /run/systemd/system ]; then
        # カーネルの更新直後は、再起動するまで必要なモジュールを読み込めず起動に失敗することがある
        if ! sudo systemctl enable --now docker; then
            log_warn "Docker サービスを起動できませんでした (カーネルを更新した場合は再起動してください)"
        fi
    else
        log_warn "systemd が動いていないため Docker サービスの自動起動を省略します (WSL は /etc/wsl.conf で systemd=true を設定してください)"
    fi
}

# ------------------------------
# 結果の表示
# ------------------------------
# 引数: シェルのコマンド名 (bash / zsh / fish)
print_summary() {
    local shell="$1"

    log_success "セットアップが完了しました！"
    log_warn "シェルの設定や docker グループの変更は、ログアウトして再度ログインすると反映されます。"

    echo ""
    echo -e "${GREEN}インストールされたツールのバージョン:${NC}"
    echo "$shell: $("$shell" --version 2>/dev/null | sed -n 1p || echo '未インストール')"
    echo "mise: $("$MISE" --version)"
    "$MISE" ls --current
    if [ -x "$RUST_BIN/rustc" ]; then
        echo "rust: $("$RUST_BIN/rustc" --version)"
    fi
    if [ -x "$HOME/.moon/bin/moon" ]; then
        echo "moonbit: $("$HOME/.moon/bin/moon" version)"
    fi
    echo "g++: $(g++ --version 2>/dev/null | head -n 1 || echo '未インストール')"
    echo "clang++: $(clang++ --version 2>/dev/null | head -n 1 || echo '未インストール')"
    if command -v docker >/dev/null 2>&1; then
        echo "docker: $(docker --version)"
    fi
}
