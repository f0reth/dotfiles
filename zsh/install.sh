#!/bin/bash
#
# zsh の開発環境セットアップスクリプト (Ubuntu / WSL 用。apt + mise)
#
# 1. apt でパッケージ (zsh・ビルドツールなど) をインストール
# 2. デフォルトシェルを zsh に変更
# 3. zsh・Sheldon・Starship の設定をシンボリックリンクで適用 (既存のものは <パス>.bak_日時 に退避)
# 4. bash と共通の部分をセットアップ (lib/ubuntu.sh の setup_ubuntu_tools)
#    mise とツール、mise / Yazi / Neovim の設定、Yazi のプラグイン、Rust、MoonBit、vcpkg、win32yank (WSL のみ)、Docker
#
# 何度実行しても同じ結果になるようにしている (リンク済み・インストール済みのものは省略)
# bash も使う場合は bash/install.sh も実行する
#
# 使い方:
#   ./zsh/install.sh                   # すべて実行
#   ./zsh/install.sh --skip-packages   # apt と Docker を省略 (設定のリンクと mise だけ反映したいとき。--skip-apt も可)

set -euo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
source "$LIB_DIR/common.sh"
source "$LIB_DIR/ubuntu.sh"

# ------------------------------
# デフォルトシェル
# ------------------------------
set_default_shell() {
    local zsh_path
    zsh_path="$(command -v zsh || true)"
    if [ -z "$zsh_path" ]; then
        log_warn "zsh が見つからないため、デフォルトシェルの変更を省略します"
        return
    fi
    if [ "$(getent passwd "$USER" | cut -d: -f7)" = "$zsh_path" ]; then
        log_success "デフォルトシェルは zsh です"
        return
    fi
    log_info "デフォルトシェルを zsh に変更中..."
    chsh -s "$zsh_path"
    log_success "デフォルトシェルを zsh に変更しました (再ログイン後に反映)"
}

# ------------------------------
# 設定のリンク
# ------------------------------
link_zsh_dotfiles() {
    log_info "zsh の設定のシンボリックリンクを作成中..."
    create_symlink "$DOTFILES_DIR/zsh/.zshrc" "$HOME/.zshrc"
    create_symlink "$DOTFILES_DIR/zsh/.zshenv" "$HOME/.zshenv"
    create_symlink "$DOTFILES_DIR/zsh/.zsh_aliases" "$HOME/.zsh_aliases"

    # Sheldon (zsh のプラグインマネージャー)
    create_symlink "$DOTFILES_DIR/sheldon/plugins.toml" "$HOME/.config/sheldon/plugins.toml"

    link_starship
}

# ------------------------------
# メイン処理
# ------------------------------
init_installer "$@"
require_ubuntu

install_apt_packages zsh
set_default_shell
link_zsh_dotfiles
setup_ubuntu_tools

print_summary zsh
