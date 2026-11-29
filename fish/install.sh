#!/bin/bash
#
# fish の開発環境セットアップスクリプト (CachyOS 用。pacman + mise)
#
# 1. pacman でパッケージ (CLI ツール・bun・uv・mise・rustup・vcpkg・Docker など) をインストール
# 2. fish・mise・Yazi・Neovim の設定をシンボリックリンクで適用 (既存のものは <パス>.bak_日時 に退避)
# 3. mise install で node などを、ya pkg install で Yazi のプラグインをインストール
# 4. rustup で Rust (stable) と rust-analyzer をインストール
# 5. vcpkg (C++ のパッケージマネージャー) のライブラリの定義を clone
# 6. Docker のグループとサービスを設定
#
# CachyOS に標準で入っているツール・設定 (デフォルトシェルの fish を含む) はそのまま使い、それ以外だけを追加する
#   追加するものは基本的に pacman でインストールし、mise は node と npm のツールの管理だけに使う
#   pacman で入れるものは install_pacman_packages、mise で入れないものは mise/pacman.toml で指定する
#
# 何度実行しても同じ結果になるようにしている (リンク済み・インストール済みのものは省略)
#
# 使い方 (bash のスクリプトだが、fish からそのまま実行できる):
#   ./fish/install.sh                   # すべて実行
#   ./fish/install.sh --skip-packages   # pacman と Docker を省略 (設定のリンクと mise だけ反映したいとき)

set -euo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
source "$LIB_DIR/common.sh"

# mise と rustup は pacman で入れる
MISE="/usr/bin/mise"
RUST_BIN="/usr/bin"

require_cachyos() {
    if ! grep -Eqx 'ID="?cachyos"?' /etc/os-release 2>/dev/null; then
        log_error "このスクリプトは CachyOS 用です。Ubuntu / WSL では zsh/install.sh または bash/install.sh を使ってください"
        exit 1
    fi
}

# ------------------------------
# pacman
# ------------------------------
# CachyOS に標準で入っていないものをインストールする (--needed: インストール済みのものは省略)
# mise/config.toml にもあるツールを追加・削除したときは、mise/pacman.toml の disable_tools も合わせて変更する
# Arch 系は部分的な更新 (-Sy) ができないため、-Syu でシステム全体を更新する
# 置き換えや競合の確認に自分で答えられるよう --noconfirm は付けない
install_pacman_packages() {
    if [ "$SKIP_PACKAGES" = true ]; then
        log_warn "pacman と Docker の設定を省略します"
        return
    fi

    # base-devel: Neovim の Treesitter パーサーのビルドと、Rust のリンカー (cc) に必要 (gcc / g++ / pkgconf を含む)
    # clang: clangd / clang-format / clang-tidy を含む
    # rustup: rust パッケージとは競合するため、入っている場合は置き換えるか確認される
    # vcpkg: コマンドのみ (ライブラリの定義は install_vcpkg で clone する)
    # 3行目以降の CLI ツール: Neovim と Yazi が使うものを含む (bat / eza / fzf / ripgrep は標準で入っている)
    # wl-clipboard: Neovim と Yazi のクリップボード連携 (Wayland)
    log_info "システムの更新とパッケージのインストール中..."
    sudo pacman -Syu --needed \
        base-devel clang gdb lldb cmake ninja vcpkg rustup mise \
        bun uv \
        neovim tree-sitter-cli lazygit \
        yazi 7zip fd ffmpeg imagemagick jq poppler resvg zoxide \
        wl-clipboard \
        docker docker-buildx docker-compose
}

# --skip-packages を付けた場合などに、この後の処理で使うコマンドが無ければ中止する
require_pacman_commands() {
    local path
    for path in "$MISE" "$RUST_BIN/rustup"; do
        if [ ! -x "$path" ]; then
            log_error "$path が見つかりません (--skip-packages を付けずに実行して pacman でインストールしてください)"
            exit 1
        fi
    done
}

# ------------------------------
# 設定のリンク
# ------------------------------
link_fish_dotfiles() {
    # config.fish は CachyOS のものをそのまま使うため、ディレクトリごとではなくファイル単位でリンクする
    log_info "fish の設定のシンボリックリンクを作成中..."
    create_symlink "$DOTFILES_DIR/fish/conf.d/dotfiles.fish" "$HOME/.config/fish/conf.d/dotfiles.fish"
    create_symlink "$DOTFILES_DIR/fish/functions/y.fish" "$HOME/.config/fish/functions/y.fish"
    # エイリアスは zsh / bash と共通 (dotfiles.fish が config.fish の後に読み込む)
    create_symlink "$DOTFILES_DIR/zsh/.zsh_aliases" "$HOME/.config/fish/aliases.fish"

    # mise (pacman で管理するツールなどを除外する)
    create_symlink "$DOTFILES_DIR/mise/pacman.toml" "$HOME/.config/mise/conf.d/pacman.toml"
}

# ------------------------------
# mise
# ------------------------------
# 以前 mise で入れたツールの shim が pacman のものより優先されないよう、shim を作り直す
# (disable_tools のツールの shim は削除され、残りは pacman の mise を指すようになる)
rebuild_mise_shims() {
    "$MISE" reshim --force
}

# ------------------------------
# Yazi のプラグイン
# ------------------------------
install_yazi_plugins() {
    if [ ! -x /usr/bin/ya ]; then
        log_warn "ya が見つからないため Yazi のプラグインのインストールを省略します"
        return
    fi
    log_info "ya pkg install を実行します..."
    /usr/bin/ya pkg install
}

# ------------------------------
# Rust (rustup)
# ------------------------------
# Rust は mise ではなく rustup で管理する (プロジェクトごとのバージョンは rust-toolchain.toml で指定する)
# pacman の rustup はツールチェーンを含まないため、デフォルトが未設定なら stable をインストールする
# インストール後の更新は、ツールチェーンは rustup update、rustup 本体は pacman で行う
install_rust() {
    if "$RUST_BIN/rustup" default >/dev/null 2>&1; then
        log_success "Rust のツールチェーンは設定済みです (更新は rustup update)"
    else
        log_info "Rust (stable) をインストール中..."
        "$RUST_BIN/rustup" default stable
    fi
    install_rust_analyzer
}

# ------------------------------
# vcpkg (C++ のパッケージマネージャー)
# ------------------------------
# コマンドは pacman で入れるため、ライブラリの定義だけを ~/.local/share/vcpkg に clone する
# (VCPKG_ROOT は fish/conf.d/dotfiles.fish で設定)
# インストール後の更新は、コマンドは pacman、ライブラリの定義は git -C ~/.local/share/vcpkg pull で行う
install_vcpkg() {
    local dest="$HOME/.local/share/vcpkg"
    if [ -d "$dest/.git" ]; then
        log_success "vcpkg のライブラリの定義は clone 済みです"
        return
    fi
    log_info "vcpkg のライブラリの定義を clone 中..."
    git clone https://github.com/microsoft/vcpkg.git "$dest"
}

# ------------------------------
# pacman 以外で入れた mise / rustup / bun / uv の確認
# ------------------------------
# ~/.local/bin・~/.cargo/bin・~/.bun/bin は /usr/bin より優先されるため、残っていると pacman のものが使われない
warn_shadowed_commands() {
    local path
    for path in "$HOME/.local/bin/mise" "$HOME/.cargo/bin/rustup" "$HOME/.bun/bin/bun" "$HOME/.local/bin/uv"; do
        if [ -e "$path" ]; then
            log_warn "$path が残っているため、pacman でインストールしたものより優先されます"
        fi
    done
}

# ------------------------------
# メイン処理
# ------------------------------
init_installer "$@"
require_cachyos

install_pacman_packages
require_pacman_commands
link_fish_dotfiles
link_common_dotfiles
install_mise_tools
rebuild_mise_shims
install_yazi_plugins
install_rust
install_vcpkg
if [ "$SKIP_PACKAGES" = false ]; then
    setup_docker
fi
warn_shadowed_commands

print_summary fish
