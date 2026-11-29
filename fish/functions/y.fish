# Yazi (終了時のディレクトリに移動する。y で起動)
function y --description 'Yazi を起動し、終了時のディレクトリに移動する'
    set -l tmp (mktemp -t "yazi-cwd.XXXXXX")
    set -l cwd
    command yazi $argv --cwd-file="$tmp"
    if read -z cwd <"$tmp"; and test "$cwd" != "$PWD"; and test -d "$cwd"
        builtin cd -- "$cwd"
    end
    command rm -f -- "$tmp"
end
