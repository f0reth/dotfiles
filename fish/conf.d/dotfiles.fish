# fish の設定 (CachyOS 用)
#
# ~/.config/fish/config.fish は CachyOS のもの (cachyos-fish-config を読み込む) をそのまま使い、
# dotfiles で追加したツールの設定と、zsh / bash と共通のエイリアスだけをこのファイルで設定する
#   それ以外の CachyOS の設定 (プロンプト、lt、man の表示など) はそのまま使う
#   conf.d は config.fish より先に読み込まれるため、ここで直接設定しても同じ名前のものは CachyOS の設定が優先される
# uv / mise などの補完は fish に同梱されているため、生成は不要

# ------------------------------
# 環境変数 (非対話シェルでも使う)
# ------------------------------
# デフォルトエディタ
set -gx EDITOR nvim
set -gx VISUAL nvim

# PATH設定
# --path : fish_user_paths (ユニバーサル変数) に保存せず、PATH だけを変更する
# 存在しないディレクトリと追加済みのディレクトリは fish_add_path が無視する
# mise のツールを非対話シェル (スクリプトやエディタからの起動) でも使えるようにする
# 対話シェルでは後の mise activate が実体のパスを前に追加するのでそちらが優先される
fish_add_path --path \
    $HOME/.local/share/mise/shims \
    $HOME/.local/bin \
    $HOME/.cargo/bin \
    $HOME/.bun/bin
# /usr/lib/rustup/bin: rust-analyzer (pacman の rustup はログインシェルでしか追加しないため、ここでも追加する)
fish_add_path --path --append $HOME/go/bin /usr/lib/rustup/bin

# C / C++
# vcpkg (コマンドは pacman、ライブラリの定義は install.sh で git clone したもの)
set -gx VCPKG_ROOT $HOME/.local/share/vcpkg
set -gx VCPKG_DISABLE_METRICS 1
# CMake: 既定のジェネレーターを Ninja にし、clangd 用の compile_commands.json を常に出力する
set -gx CMAKE_GENERATOR Ninja
set -gx CMAKE_EXPORT_COMPILE_COMMANDS ON

# 以降は対話シェルのみ
status is-interactive; or return

# ------------------------------
# mise
# ------------------------------
if type -q mise
    mise activate fish | source
end

# ------------------------------
# エイリアス
# ------------------------------
# zsh / bash と共通 (~/.config/fish/aliases.fish は zsh/.zsh_aliases へのリンク)
# CachyOS のエイリアス (ls / ll / la) を上書きするため、config.fish の後、最初のプロンプトの直前に一度だけ読み込む
function __dotfiles_load_aliases --on-event fish_prompt
    functions --erase __dotfiles_load_aliases
    if test -f $__fish_config_dir/aliases.fish
        source $__fish_config_dir/aliases.fish
    end
end
