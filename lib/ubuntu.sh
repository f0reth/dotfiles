# shellcheck shell=bash
#
# bash / zsh の install.sh で共通の処理 (Ubuntu / WSL 用。common.sh の後に source で読み込む)
#
# CLI ツールと言語ランタイムは mise、それ以外のパッケージは apt で管理する

# mise と rustup は公式のインストーラーで入れる
MISE="$HOME/.local/bin/mise"
RUST_BIN="$HOME/.cargo/bin"
# MoonBit のインストール先 (公式インストーラーの既定)
MOON_BIN="$HOME/.moon/bin"

require_ubuntu() {
    if ! command -v apt-get >/dev/null 2>&1; then
        log_error "このスクリプトは Ubuntu / WSL 用です (apt が必要)。CachyOS では fish/install.sh を使ってください"
        exit 1
    fi
}

is_wsl() {
    grep -qi microsoft /proc/version 2>/dev/null
}

# ------------------------------
# apt
# ------------------------------
# 引数: シェルごとに必要なパッケージ
install_apt_packages() {
    if [ "$SKIP_PACKAGES" = true ]; then
        log_warn "apt と Docker のインストールを省略します"
        return
    fi

    log_info "システムをアップデート中..."
    sudo apt-get update
    sudo apt-get upgrade -y

    # build-essential: Neovim の Treesitter パーサーのビルドと、Rust のリンカー (cc) に必要
    log_info "基本的な依存関係をインストール中..."
    sudo apt-get install -y curl wget git unzip gpg ca-certificates build-essential "$@"

    # C / C++ (gcc / g++ は build-essential に含まれる。CMake / Ninja は mise で入れる)
    # clangd / clang-format / clang-tidy: エディタ (Neovim / VS Code) の補完・フォーマット・静的解析
    # zip / pkg-config: vcpkg がライブラリのビルドに使う
    log_info "C / C++ の開発ツールをインストール中..."
    sudo apt-get install -y clang clangd clang-format clang-tidy gdb lldb zip pkg-config
}

cleanup_apt() {
    sudo apt-get autoremove -y
    sudo apt-get autoclean -y
}

# ------------------------------
# mise
# ------------------------------
install_mise() {
    if [ -x "$MISE" ]; then
        log_success "mise はインストール済みです"
        return
    fi
    log_info "mise をインストール中..."
    curl -fsSL https://mise.run | sh
    log_success "mise をインストールしました"
}

# ------------------------------
# Starship
# ------------------------------
link_starship() {
    create_symlink "$DOTFILES_DIR/starship/starship.toml" "$HOME/.config/starship.toml"
}

# ------------------------------
# Yazi のプラグイン
# ------------------------------
install_yazi_plugins() {
    if ! "$MISE" which ya >/dev/null 2>&1; then
        log_warn "ya が見つからないため Yazi のプラグインのインストールを省略します"
        return
    fi
    log_info "ya pkg install を実行します..."
    "$MISE" exec -- ya pkg install
}

# ------------------------------
# Rust (rustup)
# ------------------------------
# Rust は mise ではなく rustup で管理する (プロジェクトごとのバージョンは rust-toolchain.toml で指定する)
# PATH は .zshenv / .bashrc で設定するため --no-modify-path を付ける
# インストール後の更新は rustup update を実行する
install_rust() {
    if [ -x "$RUST_BIN/rustup" ]; then
        log_success "rustup はインストール済みです (更新は rustup update)"
    else
        log_info "rustup と Rust (stable) をインストール中..."
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs |
            sh -s -- -y --no-modify-path --default-toolchain stable --profile default
        log_success "Rust をインストールしました"
    fi
    install_rust_analyzer
}

# ------------------------------
# MoonBit
# ------------------------------
# mise では管理せず、公式インストーラーで ~/.moon に入れる (mise の moon は MoonBit ではなく別のツール moonrepo)
# PATH は .zshenv / .bashrc で設定する。公式インストーラーは moon が PATH に無いと .zshrc / .bashrc に追記するため、
# 先に PATH を通して実行する
# native ビルドの C コンパイラーには build-essential の gcc が使われる
# インストール後の更新は moon upgrade を実行する
install_moonbit() {
    if [ -x "$MOON_BIN/moon" ]; then
        log_success "MoonBit はインストール済みです (更新は moon upgrade)"
        return
    fi
    log_info "MoonBit をインストール中..."
    curl -fsSL https://cli.moonbitlang.com/install/unix.sh | PATH="$MOON_BIN:$PATH" bash
    log_success "MoonBit をインストールしました"
}

# ------------------------------
# vcpkg (C++ のパッケージマネージャー)
# ------------------------------
# ~/.local/share/vcpkg に clone する (VCPKG_ROOT と PATH は .zshenv / .bashrc で設定)
# インストール後の更新は git -C ~/.local/share/vcpkg pull && ~/.local/share/vcpkg/bootstrap-vcpkg.sh -disableMetrics
install_vcpkg() {
    local dest="$HOME/.local/share/vcpkg"
    if [ -x "$dest/vcpkg" ]; then
        log_success "vcpkg はインストール済みです"
        return
    fi
    log_info "vcpkg をインストール中..."
    if [ ! -d "$dest/.git" ]; then
        git clone https://github.com/microsoft/vcpkg.git "$dest"
    fi
    "$dest/bootstrap-vcpkg.sh" -disableMetrics
    log_success "vcpkg をインストールしました"
}

# ------------------------------
# win32yank (WSL のみ)
# ------------------------------
# .zshenv / .bashrc で Windows 側の PATH を除外しているため、Neovim がクリップボード連携に使えるよう ~/.local/bin に配置する
install_win32yank() {
    if ! is_wsl; then
        return
    fi
    local dest="$HOME/.local/bin/win32yank.exe"
    if [ -x "$dest" ]; then
        log_success "win32yank はインストール済みです"
        return
    fi
    log_info "win32yank をインストール中..."
    local tmp
    tmp="$(mktemp -d)"
    curl -fsSL -o "$tmp/win32yank.zip" https://github.com/equalsraf/win32yank/releases/download/v0.1.1/win32yank-x64.zip
    unzip -o -q "$tmp/win32yank.zip" win32yank.exe -d "$tmp"
    install -D -m 0755 "$tmp/win32yank.exe" "$dest"
    rm -rf "$tmp"
    log_success "win32yank をインストールしました"
}

# ------------------------------
# Docker
# ------------------------------
# Docker の公式リポジトリからインストールする
install_docker() {
    if dpkg -s docker-ce >/dev/null 2>&1; then
        log_success "Docker はインストール済みです (apt upgrade で更新済み)"
    else
        log_info "Docker をインストール中..."

        # 競合する古いパッケージを削除 (インストールされているものだけ)
        local pkg old_pkgs=()
        for pkg in docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc; do
            if dpkg -s "$pkg" >/dev/null 2>&1; then
                old_pkgs+=("$pkg")
            fi
        done
        if [ "${#old_pkgs[@]}" -gt 0 ]; then
            log_warn "競合するパッケージを削除: ${old_pkgs[*]}"
            sudo apt-get remove -y "${old_pkgs[@]}"
        fi

        # Docker の公式 GPG キーを追加
        sudo install -m 0755 -d /etc/apt/keyrings
        sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
        sudo chmod a+r /etc/apt/keyrings/docker.asc

        # Docker リポジトリを追加
        echo \
            "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
            $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" |
            sudo tee /etc/apt/sources.list.d/docker.list >/dev/null

        sudo apt-get update
        sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
        log_success "Docker をインストールしました"
    fi
}

# ------------------------------
# まとめて実行
# ------------------------------
# シェルによらない部分 (mise・共通の設定・Yazi のプラグイン・Rust・MoonBit・vcpkg・win32yank・Docker) をセットアップする
setup_ubuntu_tools() {
    install_mise
    link_common_dotfiles
    install_mise_tools
    install_yazi_plugins
    install_rust
    install_moonbit
    install_vcpkg
    install_win32yank
    if [ "$SKIP_PACKAGES" = false ]; then
        install_docker
        setup_docker
        cleanup_apt
    fi
}
