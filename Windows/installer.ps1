#Requires -Version 5.1

<#
.SYNOPSIS
    Windows 開発環境セットアップスクリプト (winget + Scoop + mise + rustup + MoonBit + Lean)
.DESCRIPTION
    1. winget.json のアプリをインストールし、インストール済みのものは最新版にアップグレード
       (Version を指定したものはそのバージョンに固定)
    2. Scoop が無ければインストール
    3. scoopfile.json のバケット/アプリを scoop import でインストール
    4. 設定を適用する
       - mise / Yazi / Neovim: 設定ディレクトリをジャンクションでリンク
       - VS Code: settings.json / keybindings.json をシンボリックリンクでリンクし、
         vscode/extensions.txt の拡張機能をインストール
       - mpv: ユーザー環境変数 MPV_HOME を設定
       - PowerShell: プロファイルから dotfiles のプロファイルを読み込む
         (Starship の設定は dotfiles のプロファイルで STARSHIP_CONFIG を設定)
    5. mise install で言語ランタイムを、ya pkg install で Yazi のプラグインをインストール
    6. MSVC Build Tools (C++ / Rust 用) と、rustup で Rust (stable) と rust-analyzer をインストール
       (C++ の CMake / Ninja / LLVM / vcpkg は 3. の Scoop で入る)
    7. 公式インストーラーで MoonBit をインストール
    8. elan で Lean (stable) をインストール
.PARAMETER SkipWinget
    winget でのインストールを省略する (アプリが揃っていて時間を短縮したいとき)
.NOTES
    GUIアプリは winget、CLIツールは Scoop、言語ランタイムは mise (Rust は rustup、MoonBit は公式インストーラー、Lean は elan) で管理します。
    ディレクトリはジャンクションでリンクするため、開発者モードや管理者権限は不要です。
    ただし VS Code の設定ファイルはシンボリックリンクのため、開発者モードを有効にしておく必要があります
    (無効の場合は VS Code のリンクだけ省略します)。
#>

param(
    [switch]$SkipWinget
)

$ErrorActionPreference = 'Stop'

$DotfilesDir = Split-Path -Parent $PSScriptRoot
$WingetFile = Join-Path $PSScriptRoot 'winget.json'
$ScoopFile = Join-Path $PSScriptRoot 'scoopfile.json'
$MiseConfigSource = Join-Path $DotfilesDir 'mise'
$MiseConfigTarget = Join-Path $HOME '.config\mise'
# Windows 版 Yazi の設定ディレクトリは %APPDATA%\yazi\config
$YaziConfigSource = Join-Path $DotfilesDir 'yazi'
$YaziConfigTarget = Join-Path $env:APPDATA 'yazi\config'
# Windows 版 Neovim の設定ディレクトリは %LOCALAPPDATA%\nvim
$NvimConfigSource = Join-Path $DotfilesDir 'nvim'
$NvimConfigTarget = Join-Path $env:LOCALAPPDATA 'nvim'
# VS Code のユーザー設定は %APPDATA%\Code\User
# (フォルダには履歴や拡張機能の状態もあるため、管理する 2 ファイルだけをシンボリックリンクにする)
$VSCodeConfigSource = Join-Path $DotfilesDir 'vscode'
$VSCodeConfigTarget = Join-Path $env:APPDATA 'Code\User'
$VSCodeConfigFiles = @('settings.json', 'keybindings.json')
$VSCodeExtensionsFile = Join-Path $VSCodeConfigSource 'extensions.txt'
# Scoop 版 mpv は本体横の portable_config を読むため、MPV_HOME で dotfiles を優先させる
# (エクスプローラーから起動しても効くよう、プロファイルではなくユーザー環境変数に設定する)
$MpvConfigSource = Join-Path $DotfilesDir 'mpv'
$ProfileSource = Join-Path $PSScriptRoot 'Microsoft.PowerShell_profile.ps1'
# Windows PowerShell 5.1 から実行しても PowerShell 7 のプロファイルを対象にする
$ProfileTarget = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'
# rustup のインストール先 (既定の CARGO_HOME)
$RustupExe = Join-Path $HOME '.cargo\bin\rustup.exe'
# MoonBit のインストール先 (公式インストーラーの既定。VS Code の拡張機能もここを参照する)
$MoonExe = Join-Path $HOME '.moon\bin\moon.exe'
# elan (Lean のバージョン管理ツール) のインストール先 (既定の ELAN_HOME)
$ElanBin = Join-Path $HOME '.elan\bin'

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $color = switch ($Level) {
        'ERROR'   { 'Red' }
        'WARN'    { 'Yellow' }
        'SUCCESS' { 'Green' }
        default   { 'Cyan' }
    }
    Write-Host "[$Level] $Message" -ForegroundColor $color
}

function Test-Command {
    param([string]$Name)
    [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Update-SessionPath {
    $env:PATH = @(
        [Environment]::GetEnvironmentVariable('PATH', 'User')
        [Environment]::GetEnvironmentVariable('PATH', 'Machine')
    ) -join ';'
}

# winget の終了コード
$WingetUpdateNotApplicable = -1978335189  # 0x8A15002B: 利用可能なアップグレードが無い
$WingetNoInstalledPackage = -1978335212   # 0x8A150014: インストールされていない

# winget.json のパッケージを { Id, Version, Source } の一覧にする
function Get-WingetPackages {
    foreach ($source in (Get-Content -LiteralPath $WingetFile -Raw | ConvertFrom-Json).Sources) {
        foreach ($pkg in $source.Packages) {
            [pscustomobject]@{
                Id      = $pkg.PackageIdentifier
                Version = $pkg.Version
                Source  = $source.SourceDetails.Name
            }
        }
    }
}

function Import-WingetApps {
    if (-not (Test-Command 'winget')) {
        throw 'winget が見つかりません。Microsoft Store から「アプリ インストーラー」をインストールしてください'
    }

    # 1. 未インストールのものだけ入れる (Version 指定のものはそのバージョンで入る)
    #    アップグレードは 3. で行い、Version 指定のものが上がらないようにする
    Write-Log "winget import $WingetFile"
    winget import --import-file $WingetFile --no-upgrade --ignore-unavailable `
        --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) {
        # 一部の失敗で後続 (Scoop / mise) を止めない
        Write-Log "一部のパッケージのインストールに失敗しました (exit code: $LASTEXITCODE)。上のログを確認してください" 'WARN'
    }

    # 2. Version 指定のものをピン留め
    Add-WingetPins

    # 3. Version 指定の無いものを最新版にアップグレード
    Update-WingetApps

    # 4. PowerShell 7 は MSI 版で入れる / アップグレードする
    Install-PowerShellMsi

    Update-SessionPath
}

# winget.json で Version を指定したパッケージを、そのバージョンにピン留めする
# (手動の winget upgrade --all でも上がらないようにする)
function Add-WingetPins {
    foreach ($pkg in Get-WingetPackages | Where-Object { $_.Version }) {
        Write-Log "ピン留め: $($pkg.Id) $($pkg.Version)"
        # --force: 既存のピンがあれば上書きする
        winget pin add --id $pkg.Id --exact --source $pkg.Source --version $pkg.Version --force `
            --accept-source-agreements
        if ($LASTEXITCODE -ne 0) {
            Write-Log "$($pkg.Id) のピン留めに失敗しました (exit code: $LASTEXITCODE)" 'WARN'
        }
    }
}

# winget.json のうち Version 指定の無いパッケージだけを最新版にする
# (winget upgrade --all だと winget.json に無いランタイム等まで上がるため 1 つずつ実行する)
# PowerShell 7 を MSI 版でインストール / アップグレードする
# - winget の既定は MSIX 版で、パッケージ化されたアプリとして動くため
#   ファイル・レジストリへの書き込みが仮想化されるなど、Claude Code などのツールが正常に動かない
# - MSI 版は winget の --id 指定では「インストールされていない」と判定され winget upgrade が使えないため、
#   pwsh.exe のバージョンと winget の最新版を比べ、古ければ MSI を上書きインストールする
#   (MSI 版は上書きインストールでアップグレードされる)
# - winget.json の一括インストールに含めると MSIX 版が入るため、winget.json には書かない
function Install-PowerShellMsi {
    $id = 'Microsoft.PowerShell'
    $pwshExe = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'

    if (Get-AppxPackage -Name 'Microsoft.PowerShell' -ErrorAction SilentlyContinue) {
        Write-Log 'MSIX 版の PowerShell が入っています。MSI 版と競合するため、削除を推奨します: Get-AppxPackage Microsoft.PowerShell | Remove-AppxPackage' 'WARN'
    }

    # winget の最新版 ("バージョン: 7.6.9.0" / "Version: 7.6.9.0" の行から取得)
    $latest = winget show --id $id --exact --source winget --installer-type wix --accept-source-agreements |
        Select-String -Pattern ':\s*(\d+\.\d+\.\d+)(\.\d+)?\s*$' |
        Select-Object -First 1 |
        ForEach-Object { [version]$_.Matches[0].Groups[1].Value }
    if (-not $latest) {
        Write-Log 'winget から PowerShell の最新バージョンを取得できませんでした' 'WARN'
        return
    }

    if (Test-Path -LiteralPath $pwshExe) {
        # ProductVersion は "7.6.9 SHA: ..." の形式
        $installed = [version](((Get-Item -LiteralPath $pwshExe).VersionInfo.ProductVersion -split ' ')[0])
        if ($installed -ge $latest) {
            Write-Log "PowerShell $installed (MSI 版) は最新です"
            return
        }
        Write-Log "PowerShell を $installed から $latest にアップグレードします (MSI 版)"
    }
    else {
        Write-Log "PowerShell $latest をインストールします (MSI 版)"
    }

    winget install --id $id --exact --source winget --installer-type wix --scope machine `
        --accept-package-agreements --accept-source-agreements | Out-Host
    if ($LASTEXITCODE -eq 0) {
        Write-Log "PowerShell $latest をインストールしました" 'SUCCESS'
    }
    else {
        Write-Log "PowerShell のインストールに失敗しました (exit code: $LASTEXITCODE)。PowerShell 7 から実行している場合は、Windows PowerShell から再実行してください" 'WARN'
    }
}

function Update-WingetApps {
    foreach ($pkg in Get-WingetPackages | Where-Object { -not $_.Version }) {
        Write-Log "アップグレード確認: $($pkg.Id)"
        winget upgrade --id $pkg.Id --exact --source $pkg.Source `
            --accept-package-agreements --accept-source-agreements | Out-Host
        switch ($LASTEXITCODE) {
            0 { Write-Log "$($pkg.Id) をアップグレードしました" 'SUCCESS' }
            $WingetUpdateNotApplicable { Write-Log "$($pkg.Id) は最新です" }
            $WingetNoInstalledPackage { Write-Log "$($pkg.Id) はインストールされていません (1. で失敗した可能性があります)" 'WARN' }
            default { Write-Log "$($pkg.Id) のアップグレードに失敗しました (exit code: $LASTEXITCODE)" 'WARN' }
        }
    }
}

function Install-Scoop {
    if (Test-Command 'scoop') {
        Write-Log 'Scoop はインストール済みです' 'SUCCESS'
        return
    }
    Write-Log 'Scoop をインストールします...'
    Invoke-RestMethod -Uri 'https://get.scoop.sh' | Invoke-Expression
    Update-SessionPath
    if (-not (Test-Command 'scoop')) {
        throw 'Scoop のインストールに失敗しました'
    }
    Write-Log 'Scoop をインストールしました' 'SUCCESS'
}

function Import-ScoopApps {
    # バケットの追加に git が必要
    if (-not (Test-Command 'git')) {
        Write-Log 'git が見つからないため Scoop でインストールします...'
        scoop install git
    }
    Write-Log "scoop import $ScoopFile"
    scoop import $ScoopFile
    Update-SessionPath
}

# 既存のファイル/ディレクトリを <パス>.bak_日時 に退避する
function Backup-Item {
    param([string]$Path)
    $backup = "$Path.bak_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
    Move-Item -LiteralPath $Path -Destination $backup
    Write-Log "既存のファイルをバックアップ: $backup" 'WARN'
}

# ディレクトリをジャンクションでリンクする
# (シンボリックリンクと違い、開発者モードや管理者権限が不要)
function New-DirectoryJunction {
    param([string]$Source, [string]$Target)

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Target) | Out-Null

    $existing = Get-Item -LiteralPath $Target -Force -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.LinkType -eq 'Junction' -and @($existing.Target)[0] -eq $Source) {
            Write-Log "リンク済み: $Target" 'SUCCESS'
            return
        }
        Backup-Item $Target
    }

    New-Item -ItemType Junction -Path $Target -Target $Source | Out-Null
    Write-Log "リンク作成: $Target -> $Source" 'SUCCESS'
}

# ファイルをシンボリックリンクでリンクする
# (開発者モードが有効なら管理者権限なしで作成できる)
function New-FileSymlink {
    param([string]$Source, [string]$Target)

    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
        Write-Log "ソースファイルが存在しません: $Source" 'WARN'
        return
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Target) | Out-Null

    $existing = Get-Item -LiteralPath $Target -Force -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.LinkType -eq 'SymbolicLink' -and @($existing.Target)[0] -eq $Source) {
            Write-Log "リンク済み: $Target" 'SUCCESS'
            return
        }
        Backup-Item $Target
    }

    if (-not (New-SymlinkWithMklink -Source $Source -Target $Target)) {
        throw "シンボリックリンクの作成に失敗しました: $Target"
    }
    Write-Log "リンク作成: $Target -> $Source" 'SUCCESS'
}

# mklink でファイルのシンボリックリンクを作る
# (Windows PowerShell 5.1 の New-Item は開発者モードでも管理者権限を求めるため mklink を使う)
function New-SymlinkWithMklink {
    param([string]$Source, [string]$Target)
    cmd /c mklink "$Target" "$Source" 2>&1 | Out-Null
    $LASTEXITCODE -eq 0
}

# シンボリックリンクを作成できるか (開発者モードが有効、または管理者として実行) を調べる
function Test-SymlinkAvailable {
    $dir = Join-Path ([IO.Path]::GetTempPath()) "symlink-test-$PID"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    try {
        $source = Join-Path $dir 'source'
        New-Item -ItemType File -Path $source | Out-Null
        New-SymlinkWithMklink -Source $source -Target (Join-Path $dir 'link')
    }
    finally {
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}

function Set-VSCodeConfig {
    if (-not (Test-SymlinkAvailable)) {
        Write-Log 'シンボリックリンクを作成できないため VS Code の設定のリンクを省略します (設定 → システム → 開発者向け で開発者モードを有効にしてください)' 'WARN'
        return
    }
    if (Get-Process -Name 'Code' -ErrorAction SilentlyContinue) {
        Write-Log 'VS Code が起動しています。設定が上書きされることがあるため、閉じてから再実行することを推奨します' 'WARN'
    }
    foreach ($file in $VSCodeConfigFiles) {
        New-FileSymlink -Source (Join-Path $VSCodeConfigSource $file) -Target (Join-Path $VSCodeConfigTarget $file)
    }
}

# vscode/extensions.txt の拡張機能のうち、未インストールのものをインストールする
# - 一覧に無い拡張機能はアンインストールしない
# - 拡張機能の更新は VS Code の自動更新に任せる
function Install-VSCodeExtensions {
    if (-not (Test-Command 'code')) {
        Write-Log 'code が見つからないため VS Code の拡張機能のインストールを省略します' 'WARN'
        return
    }
    $wanted = Get-Content -LiteralPath $VSCodeExtensionsFile |
        ForEach-Object { ($_ -replace '#.*$', '').Trim() } |
        Where-Object { $_ }
    # 拡張機能の ID は大文字小文字を区別しない (-notcontains も区別しない)
    $installed = @(code --list-extensions)
    $missing = @($wanted | Where-Object { $installed -notcontains $_ })
    if ($missing.Count -eq 0) {
        Write-Log 'VS Code の拡張機能はすべてインストール済みです' 'SUCCESS'
        return
    }
    foreach ($ext in $missing) {
        Write-Log "VS Code の拡張機能をインストール: $ext"
        code --install-extension $ext
        if ($LASTEXITCODE -ne 0) {
            Write-Log "$ext のインストールに失敗しました (exit code: $LASTEXITCODE)" 'WARN'
        }
    }
}

# PowerShell プロファイルは、dotfiles のプロファイルを読み込むだけのファイルにする
# (プロファイルのフォルダには他のファイルもあるためジャンクションにできない)
function Set-ProfileLoader {
    $loader = ". `"$ProfileSource`""
    $current = Get-Content -LiteralPath $ProfileTarget -Raw -ErrorAction SilentlyContinue
    if ($current -and $current.Trim() -eq $loader) {
        Write-Log "設定済み: $ProfileTarget" 'SUCCESS'
        return
    }
    if (Test-Path -LiteralPath $ProfileTarget) {
        Backup-Item $ProfileTarget
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $ProfileTarget) | Out-Null
    Set-Content -LiteralPath $ProfileTarget -Value $loader -Encoding UTF8
    Write-Log "プロファイル作成: $ProfileTarget -> $ProfileSource を読み込み" 'SUCCESS'
}

# ユーザー環境変数を設定する (現在のセッションにも反映)
function Set-UserEnvironment {
    param([string]$Name, [string]$Value)
    if ([Environment]::GetEnvironmentVariable($Name, 'User') -eq $Value) {
        Write-Log "設定済み: $Name=$Value" 'SUCCESS'
    }
    else {
        [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
        Write-Log "ユーザー環境変数を設定: $Name=$Value" 'SUCCESS'
    }
    Set-Item -Path "Env:$Name" -Value $Value
}

function Install-YaziPlugins {
    if (-not (Test-Command 'ya')) {
        Write-Log 'ya が見つからないため Yazi のプラグインのインストールを省略します' 'WARN'
        return
    }
    Write-Log 'ya pkg install を実行します...'
    ya pkg install
}

function Install-MiseTools {
    if (-not (Test-Command 'mise')) {
        throw 'mise が見つかりません (scoopfile.json に mise が含まれているか確認してください)'
    }
    Write-Log 'mise install を実行します...'
    mise install
    Write-Log 'mise のツールをインストールしました' 'SUCCESS'
}

# MSVC Build Tools の C++ ツール (C++ のコンパイラー、Rust の msvc ツールチェーンのリンカー) が入っているか
function Test-MsvcBuildTools {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) {
        return $false
    }
    # -products *: Build Tools は既定の検索対象 (Community などの IDE) に含まれないため指定する
    $path = & $vswhere -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -latest -property installationPath
    [bool]$path
}

# MSVC Build Tools をインストールする
# - winget import ではインストーラーに引数を渡せず、ワークロード無しの空の Build Tools が入るため winget.json には書かない
# - C++ ビルドツール (VCTools) のワークロードを、推奨コンポーネント (Windows SDK を含む) 付きで入れる
# - C++ と Rust に必要なため -SkipWinget でも実行する (インストール済みなら何もしない)
# - インストール後の更新は Visual Studio Installer から行う
function Install-MsvcBuildTools {
    if (Test-MsvcBuildTools) {
        Write-Log 'MSVC Build Tools はインストール済みです' 'SUCCESS'
        return
    }
    if (-not (Test-Command 'winget')) {
        Write-Log 'winget が見つからないため MSVC Build Tools のインストールを省略します' 'WARN'
        return
    }
    Write-Log 'MSVC Build Tools をインストールします (数 GB のダウンロードがあり時間がかかります)...'
    winget install --id Microsoft.VisualStudio.BuildTools --exact --source winget `
        --override '--quiet --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended' `
        --accept-package-agreements --accept-source-agreements | Out-Host
    if (Test-MsvcBuildTools) {
        Write-Log 'MSVC Build Tools をインストールしました' 'SUCCESS'
    }
    else {
        Write-Log "MSVC Build Tools の C++ ツールが見つかりません (exit code: $LASTEXITCODE)。Build Tools が入っている場合は、Visual Studio Installer から「C++ によるデスクトップ開発」を追加してください" 'WARN'
    }
}

# Rust を rustup でインストールする
# - mise では管理しない (プロジェクトごとのバージョンは rust-toolchain.toml で指定する)
# - winget の Rustlang.Rustup は使わない (winget upgrade と rustup self update で二重管理になるため)
# - rustup-init がユーザー環境変数 PATH に ~\.cargo\bin を追加する
# - インストール後の更新は rustup update を実行する
function Install-Rust {
    if (Test-Path -LiteralPath $RustupExe) {
        Write-Log 'rustup はインストール済みです (更新は rustup update)' 'SUCCESS'
    }
    elseif (-not (Test-MsvcBuildTools)) {
        # MSVC が無いと rustup-init -y が Visual Studio Community のインストールを始めるため省略する
        Write-Log 'MSVC Build Tools が見つからないため Rust のインストールを省略します' 'WARN'
        return
    }
    else {
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
        $url = "https://static.rust-lang.org/rustup/dist/$arch-pc-windows-msvc/rustup-init.exe"
        $init = Join-Path ([IO.Path]::GetTempPath()) "rustup-init-$PID.exe"
        Write-Log 'rustup と Rust (stable) をインストールします...'
        try {
            # Windows PowerShell 5.1 は進捗表示でダウンロードが遅くなるため消す
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $url -OutFile $init -UseBasicParsing
            & $init -y --default-toolchain stable --profile default
            $code = $LASTEXITCODE
        }
        finally {
            Remove-Item -LiteralPath $init -Force -ErrorAction SilentlyContinue
        }
        if ($code -ne 0) {
            Write-Log "Rust のインストールに失敗しました (exit code: $code)" 'WARN'
            return
        }
        Update-SessionPath
        Write-Log 'Rust をインストールしました' 'SUCCESS'
    }
    # Neovim (LazyVim の rust extra) が使う rust-analyzer は、ツールチェーンとバージョンを揃えるため rustup で入れる
    & $RustupExe component add rust-analyzer
    if ($LASTEXITCODE -ne 0) {
        Write-Log 'rust-analyzer のインストールに失敗しました (rustup default stable を実行してから再実行してください)' 'WARN'
    }
}

# MoonBit を公式インストーラーでインストールする
# - mise では管理しない (mise の moon は MoonBit ではなく別のツール moonrepo)
# - 公式インストーラーがユーザー環境変数 PATH に ~\.moon\bin を追加する
# - native ビルドの C コンパイラーには MSVC Build Tools が自動で使われる
# - インストール後の更新は moon upgrade を実行する
function Install-MoonBit {
    if (Test-Path -LiteralPath $MoonExe) {
        Write-Log 'MoonBit はインストール済みです (更新は moon upgrade)' 'SUCCESS'
        return
    }
    $script = Join-Path ([IO.Path]::GetTempPath()) "moonbit-install-$PID.ps1"
    Write-Log 'MoonBit をインストールします...'
    try {
        Invoke-WebRequest -Uri 'https://cli.moonbitlang.com/install/powershell.ps1' -OutFile $script -UseBasicParsing
        # 失敗時に Enter の入力待ちにならないよう、-NonInteractive の別プロセスで実行する
        & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script | Out-Host
        $code = $LASTEXITCODE
    }
    finally {
        Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue
    }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $MoonExe)) {
        Write-Log "MoonBit のインストールに失敗しました (exit code: $code)" 'WARN'
        return
    }
    Update-SessionPath
    Write-Log 'MoonBit をインストールしました' 'SUCCESS'
}

# Lean を elan でインストールする
# - mise や winget の Lean は elan を経由せず、プロジェクトの lean-toolchain で切り替わらないため使わない
# - 公式の elan-init.ps1 は失敗しても終了コードが 0 になるため、elan-init.exe を直接実行する
# - elan-init がユーザー環境変数 PATH に ~\.elan\bin を追加する
# - C コンパイラーは Lean に同梱されている (MSVC は不要)
function Install-Lean {
    $elan = Join-Path $ElanBin 'elan.exe'
    if (Test-Path -LiteralPath $elan) {
        Write-Log 'elan はインストール済みです (更新は elan self update)' 'SUCCESS'
        return
    }
    # Windows の ARM 版は無いため、常に x86_64 版を使う
    $url = 'https://github.com/leanprover/elan/releases/latest/download/elan-x86_64-pc-windows-msvc.zip'
    $dir = Join-Path ([IO.Path]::GetTempPath()) "elan-init-$PID"
    Write-Log 'elan と Lean (stable) をインストールします...'
    try {
        # Windows PowerShell 5.1 は進捗表示でダウンロードが遅くなるため消す
        $ProgressPreference = 'SilentlyContinue'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $zip = Join-Path $dir 'elan-init.zip'
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
        Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
        & (Join-Path $dir 'elan-init.exe') -y --default-toolchain leanprover/lean4:stable
        $code = $LASTEXITCODE
    }
    finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($code -ne 0 -or -not (Test-Path -LiteralPath $elan)) {
        Write-Log "elan のインストールに失敗しました (exit code: $code)" 'WARN'
        return
    }
    Update-SessionPath
    # elan-init は Lean 本体を入れないため、一度実行してダウンロードさせる
    & (Join-Path $ElanBin 'lean.exe') '+leanprover/lean4:stable' --version
    if ($LASTEXITCODE -ne 0) {
        Write-Log 'Lean のダウンロードに失敗しました (lean --version で再実行できます)' 'WARN'
        return
    }
    Write-Log 'Lean をインストールしました' 'SUCCESS'
}

if ($SkipWinget) {
    Write-Log 'winget のインストールを省略します' 'WARN'
}
else {
    Import-WingetApps
}
Install-Scoop
Import-ScoopApps
New-DirectoryJunction -Source $MiseConfigSource -Target $MiseConfigTarget
New-DirectoryJunction -Source $YaziConfigSource -Target $YaziConfigTarget
New-DirectoryJunction -Source $NvimConfigSource -Target $NvimConfigTarget
Set-VSCodeConfig
Install-VSCodeExtensions
Set-UserEnvironment -Name 'MPV_HOME' -Value $MpvConfigSource
Set-ProfileLoader
Install-MiseTools
Install-YaziPlugins
Install-MsvcBuildTools
Install-Rust
Install-MoonBit
Install-Lean

Write-Log 'セットアップが完了しました。PowerShell を再起動してください。' 'SUCCESS'
