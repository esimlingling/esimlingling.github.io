# eSIM Lingling — Script đẩy website lên GitHub Pages an toàn (Windows PowerShell)
# Tự động dựng lại HTML, chạy kiểm tra bảo mật & giá, commit và đẩy lên nhánh main.
# Cách dùng lần đầu (đồng bộ đè bản upload tay cũ):
#   powershell -ExecutionPolicy Bypass -File .\tools\push_github.ps1 -RepoUrl "https://github.com/esimlingling/esimlingling.github.io.git" -FirstPush
# Cách dùng từ lần thứ 2 trở đi:
#   powershell -ExecutionPolicy Bypass -File .\tools\push_github.ps1 -Message "Cap nhat gia moi"

param(
    [string]$RepoUrl = "",
    [string]$Message = ("Cap nhat website " + (Get-Date -Format "dd/MM/yyyy HH:mm")),
    [switch]$FirstPush
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $RepoRoot

Write-Output "=== Buoc 1: Dung lai toan bo trang tinh ==="
powershell -ExecutionPolicy Bypass -File (Join-Path $RepoRoot "tools\build.ps1")

Write-Output "`n=== Buoc 2: Kiem tra an toan bao mat & khop gia ==="
powershell -ExecutionPolicy Bypass -File (Join-Path $RepoRoot "tools\verify.ps1")
if ($LASTEXITCODE -ne 0) {
    throw "KIEM TRA THAT BAI - Da huy day len GitHub de bao ve website!"
}

Write-Output "`n=== Buoc 3: Kiem tra ket noi GitHub (remote origin) ==="
$existingRemote = (git remote get-url origin 2>$null)
if ($RepoUrl) {
    if ($existingRemote) {
        git remote set-url origin $RepoUrl
    } else {
        git remote add origin $RepoUrl
    }
    Write-Output "Da gan remote origin -> $RepoUrl"
} elseif (-not $existingRemote) {
    Write-Output "Chua gan dia chi kho GitHub!"
    Write-Output 'Hay chay lai voi tham so -RepoUrl, vi du:'
    Write-Output '  powershell -ExecutionPolicy Bypass -File .\tools\push_github.ps1 -RepoUrl "https://github.com/esimlingling/esimlingling.github.io.git" -FirstPush'
    exit 1
}

Write-Output "`n=== Buoc 4: Luu thay doi (commit) ==="
git add -A
$pending = git status --porcelain
if ($pending) {
    git commit -m $Message
} else {
    Write-Output "Khong co thay doi moi can commit, tiep tuc day len GitHub..."
}

Write-Output "`n=== Buoc 5: Day len GitHub (nhanh main) ==="
if ($FirstPush) {
    git push -u origin main --force
} else {
    git push -u origin main
}

if ($LASTEXITCODE -eq 0) {
    Write-Output "`nTHANH CONG! Cho 1-2 phut roi mo https://esimlingling.github.io/ de kiem tra."
}
