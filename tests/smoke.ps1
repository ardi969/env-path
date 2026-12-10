# Smoke test env-path.ps1 — dijalankan dengan pwsh di Linux.
# Semua aksi memakai -Scope Process (PATH sesi), jadi tidak menyentuh
# registry Windows. PATH awal tiap test dikontrol lewat $env:PATH yang
# diwariskan ke proses anak.
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$Script = Join-Path $PSScriptRoot '..' 'env-path.ps1' | Resolve-Path | ForEach-Object { $_.Path }
$Pwsh = Join-Path $PSHOME 'pwsh'
$TestRoot = Join-Path ([IO.Path]::GetTempPath()) 'envpath-smoke'
if (Test-Path -LiteralPath $TestRoot) { Remove-Item -LiteralPath $TestRoot -Recurse -Force }
$DirA = New-Item -ItemType Directory -Path (Join-Path $TestRoot 'a') -Force
$DirB = New-Item -ItemType Directory -Path (Join-Path $TestRoot 'b') -Force
$DirC = New-Item -ItemType Directory -Path (Join-Path $TestRoot 'c') -Force
$Missing = Join-Path $TestRoot 'tidak-ada'
$Missing2 = Join-Path $TestRoot 'tidak-ada-2'

$script:Passed = 0
$script:Failed = 0
$script:Failures = @()

function Assert-True {
    param([bool]$Cond, [string]$Name)
    if ($Cond) { $script:Passed++ } else { $script:Failed++; $script:Failures += $Name; Write-Host "FAIL: $Name" }
}
function Assert-Equal {
    param($Actual, $Expected, [string]$Name)
    Assert-True ($Actual -eq $Expected) "$Name (dapat: '$Actual', harap: '$Expected')"
}
function Assert-Match {
    param([string]$Text, [string]$Pattern, [string]$Name)
    Assert-True ($Text -match $Pattern) "$Name (tidak cocok '$Pattern' di: $($Text.Trim()))"
}

$script:PwshDir = Split-Path -Parent $Pwsh

function Get-JsonFromOutput {
    param([string]$Text)
    $clean = $Text -replace "$([char]27)\[[0-9;]*[A-Za-z]", ''
    $idx = $clean.IndexOf('[')
    if ($idx -lt 0) { return $null }
    $json = $clean.Substring($idx)
    $parsed = @($json | ConvertFrom-Json)
    # pwsh menambahkan direktori install-nya sendiri ke PATH saat startup;
    # entri itu bukan bagian fixture, jadi disaring dari hasil.
    return @($parsed | Where-Object { $_.Path -ne $script:PwshDir })
}

# Jalankan script sebagai proses anak dengan PATH awal yang dikontrol.
# pwsh -File dipakai supaya exit code script (0/1/2) terbaca lewat
# $proc.ExitCode — exit di dalam script yang dipanggil '&' dari script
# lain TIDAK menembus ke proses. PATH fixture diberi direktori pwsh di
# DEPAN: pwsh menambahkan direktorinya sendiri ke AWAL PATH saat startup
# kalau belum di posisi pertama (diuji: sudah di depan -> tidak didobel,
# di belakang -> didobel). Jadi indeks nyata = indeks fixture + 1;
# entri pwsh-dir disaring lagi di Get-JsonFromOutput.
# Mengembalikan @{ Code = <exit code>; Output = <semua output> }.
function Invoke-Target {
    param([string]$PathValue, [string[]]$TargetArgs)
    $saved = $env:PATH
    $sep = [IO.Path]::PathSeparator
    if ($PathValue -eq '') {
        $env:PATH = $script:PwshDir
    } else {
        $env:PATH = "$script:PwshDir$sep$PathValue"
    }
    $outFile = Join-Path $TestRoot 'child-stdout.txt'
    $errFile = Join-Path $TestRoot 'child-stderr.txt'
    try {
        $argList = @('-NoProfile', '-File', $Script) + $TargetArgs
        $proc = Start-Process -FilePath $Pwsh -ArgumentList $argList `
            -Wait -PassThru -NoNewWindow `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $code = $proc.ExitCode
        $raw = ''
        if (Test-Path -LiteralPath $outFile) { $raw += Get-Content -LiteralPath $outFile -Raw }
        if (Test-Path -LiteralPath $errFile) { $raw += Get-Content -LiteralPath $errFile -Raw }
    } finally {
        $env:PATH = $saved
    }
    return @{ Code = $code; Output = $raw }
}

$sep = [IO.Path]::PathSeparator
$base = "$($DirA.FullName)$sep$($DirB.FullName)$sep$Missing"

# --- 1. List: tabel + status Exists/Missing ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process')
Assert-Equal $r.Code 0 'list exit 0'
Assert-Match $r.Output '1 tidak ada di disk' 'list ringkasan sebut entri hilang'
Assert-Match $r.Output 'Missing' 'list tandai entri hilang'
Assert-Match $r.Output ([regex]::Escape($DirA.FullName)) 'list tampilkan path A'

# --- 2. List JSON: struktur + Exists benar ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-AsJson')
Assert-Equal $r.Code 0 'list json exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-True ($null -ne $j) 'list json bisa diparse'
Assert-Equal $j.Count 3 'list json 3 entri'
Assert-Equal $j[0].Index 2 'list json index A = 2 (index 1 = dir pwsh)'
Assert-Equal $j[0].Path $DirA.FullName 'list json path pertama'
Assert-True ($j[0].Exists -eq $true) 'list json A Exists true'
Assert-True ($j[2].Exists -eq $false) 'list json Missing Exists false'
Assert-True ($j[0].Duplicate -eq $false) 'list json tanpa duplikat'

# --- 3. Deteksi duplikat (case-insensitive) ---
$dupPath = "$($DirA.FullName)$sep$($DirB.FullName)$sep$($DirA.FullName.ToUpperInvariant())"
$r = Invoke-Target -PathValue $dupPath -TargetArgs @('-Scope', 'Process', '-AsJson')
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 3 'duplikat json 3 entri'
Assert-True ($j[2].Duplicate -eq $true) 'duplikat terdeteksi case-insensitive'
Assert-Match $r.Output 'Duplicate' 'duplikat terdeteksi di JSON'

# --- 4. Add: entri baru nempel di belakang ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Add', $DirC.FullName, '-AsJson')
Assert-Equal $r.Code 0 'add exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 4 'add jadi 4 entri'
Assert-Equal $j[3].Path $DirC.FullName 'add entri baru paling belakang'
Assert-Match $r.Output 'Ditambah' 'add tampilkan pesan'

# --- 5. Add: entri yang sudah ada tidak didobel ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Add', $DirA.FullName, '-AsJson')
Assert-Equal $r.Code 0 'add sudah-ada exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 3 'add sudah-ada tetap 3 entri'
Assert-Match $r.Output 'sudah ada' 'add sudah-ada beri tahu'

# --- 6. Add: path tidak ada ditolak, -Force mengizinkan ---
# (Pakai $Missing2: $Missing sudah ada di $base sebagai entri Missing.)
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Add', $Missing2)
Assert-Equal $r.Code 2 'add path hilang exit 2'
Assert-Match $r.Output 'tidak ada di disk' 'add path hilang pesan jelas'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Add', $Missing2, '-Force', '-AsJson')
Assert-Equal $r.Code 0 'add -Force exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 4 'add -Force jadi 4 entri'

# --- 7. Remove: by path dan by nomor ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Remove', $DirB.FullName, '-AsJson')
Assert-Equal $r.Code 0 'remove by path exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 2 'remove by path sisa 2 entri'
Assert-True ($j.Path -notcontains $DirB.FullName) 'remove by path B hilang'
# Nomor urut dihitung dari PATH asli (index 1 = dir pwsh, A = 2).
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Remove', '2', '-AsJson')
Assert-Equal $r.Code 0 'remove by nomor exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 2 'remove by nomor sisa 2 entri'
Assert-Equal $j[0].Path $DirB.FullName 'remove by nomor entri pertama jadi B'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Remove', '/tidak/ada')
Assert-Equal $r.Code 1 'remove tidak ketemu exit 1'
Assert-Match $r.Output 'tidak ditemukan' 'remove tidak ketemu pesan jelas'

# --- 8. Dedupe: duplikat hilang, pertama dipertahankan ---
$r = Invoke-Target -PathValue $dupPath -TargetArgs @('-Scope', 'Process', '-Dedupe', '-AsJson')
Assert-Equal $r.Code 0 'dedupe exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 2 'dedupe sisa 2 entri'
Assert-Equal $j[0].Path $DirA.FullName 'dedupe pertahankan kemunculan pertama'
Assert-Match $r.Output '1 entri duplikat' 'dedupe laporkan jumlah'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Dedupe')
Assert-Equal $r.Code 1 'dedupe tanpa duplikat exit 1'
Assert-Match $r.Output 'Tidak ada duplikat' 'dedupe tanpa duplikat beri tahu'

# --- 9. Move: pindah posisi (indeks nyata: pwsh=1, A=2, B=3, Missing=4) ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Move', '4', '-To', '2', '-AsJson')
Assert-Equal $r.Code 0 'move exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j[0].Path $Missing 'move entri 3 jadi pertama'
Assert-Equal $j[1].Path $DirA.FullName 'move A geser ke kedua'
Assert-Equal $j[2].Path $DirB.FullName 'move B geser ke ketiga'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Move', '2', '-To', '4', '-AsJson')
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j[2].Path $DirA.FullName 'move 1 ke 3: A jadi terakhir'
Assert-Equal $j[0].Path $DirB.FullName 'move 1 ke 3: B jadi pertama'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Move', '3', '-To', '3')
Assert-Equal $r.Code 1 'move ke posisi sama exit 1'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Move', '9', '-To', '1')
Assert-Equal $r.Code 2 'move di luar jangkauan exit 2'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Move', '1')
Assert-Equal $r.Code 2 'move tanpa -To exit 2'

# --- 10. ExportCsv ---
$csv = Join-Path $TestRoot 'path.csv'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-ExportCsv', $csv, '-Quiet')
Assert-Equal $r.Code 0 'export csv exit 0'
$rows = @(Import-Csv -LiteralPath $csv | Where-Object { $_.Path -ne $script:PwshDir })
Assert-Equal $rows.Count 3 'export csv 3 baris'
Assert-Equal $rows[1].Path $DirB.FullName 'export csv baris kedua benar'
Assert-True ($rows[2].Exists -eq 'False') 'export csv Exists False untuk Missing'

# --- 11. WhatIf: tidak mengubah apa-apa ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Add', $DirC.FullName, '-WhatIf', '-AsJson')
Assert-Equal $r.Code 0 'whatif exit 0'
$j = Get-JsonFromOutput -Text $r.Output
Assert-Equal $j.Count 3 'whatif tidak menambah entri'

# --- 12. PATH kosong: list exit 1 ---
# Diuji in-process (bukan anak proses): pwsh selalu menambahkan direktorinya
# sendiri ke PATH anak proses, jadi PATH benar-benar kosong hanya bisa
# didapat di sesi ini. 'exit' di dalam script yang dipanggil '&' tidak
# mematikan sesi pemanggil, jadi pemanggilan ini aman.
$savedPath = $env:PATH
$env:PATH = ''
try {
    $emptyOut = & $Script -Scope Process *>&1 | Out-String
} finally {
    $env:PATH = $savedPath
}
Assert-Match $emptyOut 'kosong' 'list kosong beri tahu'

# --- 13. Scope User/Machine di Linux: error jelas, exit 2 ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'User')
Assert-Equal $r.Code 2 'scope User di Linux exit 2'
Assert-Match $r.Output 'hanya tersedia di Windows' 'scope User di Linux pesan jelas'
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Machine')
Assert-Equal $r.Code 2 'scope Machine di Linux exit 2'

# --- 14. Dua aksi sekaligus: ditolak ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Add', $DirC.FullName, '-Dedupe')
Assert-Equal $r.Code 2 'dua aksi exit 2'
Assert-Match $r.Output 'Hanya satu aksi' 'dua aksi pesan jelas'

# --- 15. -Quiet: tanpa tabel ---
$r = Invoke-Target -PathValue $base -TargetArgs @('-Scope', 'Process', '-Quiet')
Assert-Equal $r.Code 0 'quiet exit 0'
Assert-True ($r.Output -notmatch 'entri') 'quiet tidak tampilkan tabel'

Remove-Item -LiteralPath $TestRoot -Recurse -Force -ErrorAction SilentlyContinue

$total = $script:Passed + $script:Failed
Write-Host "SMOKE: $script:Passed/$total lolos"
if ($script:Failed -gt 0) {
    Write-Host 'Gagal:'
    $script:Failures | ForEach-Object { Write-Host " - $_" }
    exit 1
}
exit 0
