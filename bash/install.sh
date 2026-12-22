#!/bin/bash
#
# bash の開発環境セットアップスクリプト (Ubuntu / WSL 用。apt + mise)
#
# 1. apt でパッケージ (bash-completion・ビルドツールなど) をインストール
# 2. bash・Starship の設定をシンボリックリンクで適用 (既存のものは <パス>.bak_日時 に退避)
# 3. zsh と共通の部分をセットアップ (lib/ubuntu.sh の setup_ubuntu_tools)
#    mise とツール、mise / Yazi / Neovim の設定、Yazi のプラグイン、Rust、MoonBit、vcpkg、win32yank (WSL のみ)、Docker
# 4. ble.sh をインストール
#
# デフォルトシェルは変更しない
# 何度実行しても同じ結果になるようにしている (リンク済み・インストール済みのものは省略)
# zsh も使う場合は zsh/install.sh も実行する
#
# 使い方:
#   ./bash/install.sh                   # すべて実行
#   ./bash/install.sh --skip-packages   # apt と Docker を省略 (設定のリンクと mise だけ反映したいとき。--skip-apt も可)

set -euo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
source "$LIB_DIR/common.sh"
source "$LIB_DIR/ubuntu.sh"

# ------------------------------
# 設定のリンク
# ------------------------------
link_bash_dotfiles() {
    log_info "bash の設定のシンボリックリンクを作成中..."
    create_symlink "$DOTFILES_DIR/bash/.bashrc" "$HOME/.bashrc"
    create_symlink "$DOTFILES_DIR/bash/.bash_profile" "$HOME/.bash_profile"
    # エイリアスは zsh / fish と共通
    create_symlink "$DOTFILES_DIR/zsh/.zsh_aliases" "$HOME/.bash_aliases"

    link_starship
}

# ------------------------------
# ble.sh (補完・サジェスト・シンタックスハイライト)
# ------------------------------
# インストール後の更新は bash 上で ble-update を実行する
install_blesh() {
    local dest="$HOME/.local/share/blesh/ble.sh"
    if [ -f "$dest" ]; then
        log_success "ble.sh はインストール済みです (更新は bash で ble-update)"
        return
    fi
    log_info "ble.sh をインストール中..."
    local tmp
    tmp="$(mktemp -d)"
    curl -fsSL https://github.com/akinomyoga/ble.sh/releases/download/nightly/ble-nightly.tar.xz | tar xJf - -C "$tmp"
    bash "$tmp/ble-nightly/ble.sh" --install "$HOME/.local/share"
    rm -rf "$tmp"
    log_success "ble.sh をインストールしました"
}

# ------------------------------
# メイン処理
# ------------------------------
init_installer "$@"
require_ubuntu

# bash-completion: bash の補完定義 / xz-utils: ble.sh の展開に必要
install_apt_packages bash-completion xz-utils
link_bash_dotfiles
setup_ubuntu_tools
install_blesh

print_summary bash
