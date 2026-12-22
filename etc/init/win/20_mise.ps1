# mise セットアップスクリプト (Windows)
# mise, Node.js LTS, Bun, ni をインストールします
# Run with: powershell -ExecutionPolicy Bypass -File 20_mise.ps1

# NOTE: 外部コマンド（mise / winget / npm）は非ゼロで終了しても例外にならず、
# try/catch では失敗を検出できない。実行直後に $LASTEXITCODE を確認する。

Write-Host "`n==> mise セットアップを開始します" -ForegroundColor Blue

# Install mise if not present
if (-not (Get-Command mise -ErrorAction SilentlyContinue)) {
    Write-Host "mise をインストールしています..." -ForegroundColor Yellow

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id jdx.mise --silent `
            --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -ne 0) {
            Write-Host "! winget install が失敗しました (exit code: $LASTEXITCODE)" -ForegroundColor Yellow
        }
    } else {
        # Direct download fallback — detect architecture
        if (-not [System.Environment]::Is64BitOperatingSystem) {
            Write-Host "✗ 32-bit Windows は mise の直接ダウンロードインストールではサポートされていません" -ForegroundColor Red
            exit 1
        }
        $proc = [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture
        $arch = if ($proc -eq [System.Runtime.InteropServices.Architecture]::Arm64) {
            "aarch64"
        } else {
            "x86_64"
        }
        $miseDir = "$env:USERPROFILE\.local\bin"
        New-Item -ItemType Directory -Force -Path $miseDir | Out-Null
        $miseUrl = "https://github.com/jdx/mise/releases/latest/download/mise-${arch}-pc-windows-msvc.zip"
        $zipPath = "$env:TEMP\mise.zip"
        Write-Host "Downloading mise ($arch) from $miseUrl..." -ForegroundColor Yellow
        Invoke-WebRequest -Uri $miseUrl -OutFile $zipPath
        Expand-Archive -Path $zipPath -DestinationPath $miseDir -Force
        Remove-Item $zipPath -Force
        $env:PATH = "$miseDir;$env:PATH"
    }
}

if (-not (Get-Command mise -ErrorAction SilentlyContinue)) {
    Write-Host "✗ mise のインストールに失敗しました" -ForegroundColor Red
    exit 1
}

Write-Host "✓ mise が検出されました" -ForegroundColor Green

# Copy mise config if not already present
$miseConfigDir = "$env:USERPROFILE\.config\mise"
$dotpath = Resolve-Path "$PSScriptRoot\..\..\..\" -ErrorAction SilentlyContinue
if ($dotpath) {
    $miseConfigSrc = Join-Path $dotpath ".config\mise\config.toml"
    if (-not (Test-Path "$miseConfigDir\config.toml") -and (Test-Path $miseConfigSrc)) {
        Write-Host "mise設定ファイルをコピーしています..." -ForegroundColor Yellow
        New-Item -ItemType Directory -Force -Path $miseConfigDir | Out-Null
        Copy-Item $miseConfigSrc "$miseConfigDir\config.toml"
        Write-Host "✓ mise設定ファイルをコピーしました" -ForegroundColor Green
    }
}

# Install Node.js LTS
Write-Host "`n==> Node.js LTS をインストールしています..." -ForegroundColor Blue
mise use --global node@lts
# Node.js は以降の ni インストールに必須のため、失敗したら中断する
if ($LASTEXITCODE -ne 0) {
    Write-Host "✗ Node.js LTS のインストールに失敗しました (exit code: $LASTEXITCODE)" -ForegroundColor Red
    exit 1
}
Write-Host "✓ Node.js LTS がインストールされました" -ForegroundColor Green

# Install Bun
Write-Host "`n==> Bun をインストールしています..." -ForegroundColor Blue
try {
    mise use --global bun@latest
    if ($LASTEXITCODE -ne 0) {
        throw "mise use failed (exit code: $LASTEXITCODE)"
    }
    Write-Host "✓ Bun がインストールされました" -ForegroundColor Green
} catch {
    Write-Host "! Bun のインストールに失敗しました（スキップ）: $_" -ForegroundColor Yellow
}

# Install the remaining tools listed in config.toml (python, go, uv, ...)
Write-Host "`n==> 設定ファイルのツールをインストールしています..." -ForegroundColor Blue
try {
    mise install
    if ($LASTEXITCODE -ne 0) {
        throw "mise install failed (exit code: $LASTEXITCODE)"
    }
    Write-Host "✓ ツールがインストールされました" -ForegroundColor Green
} catch {
    Write-Host "! 一部のツールのインストールに失敗しました: $_" -ForegroundColor Yellow
}

# Install ni via npm
Write-Host "`n==> ni (パッケージマネージャー統一ツール) をインストールしています..." -ForegroundColor Blue
try {
    mise exec -- npm install -g @antfu/ni
    if ($LASTEXITCODE -ne 0) {
        throw "npm install failed (exit code: $LASTEXITCODE)"
    }
    Write-Host "✓ ni がインストールされました" -ForegroundColor Green
} catch {
    Write-Host "! ni のインストールに失敗しました: $_" -ForegroundColor Yellow
}

# Show installed tools
Write-Host "`n==> インストール済みツール:" -ForegroundColor Blue
mise list

Write-Host "`n✓ mise セットアップが完了しました" -ForegroundColor Green
