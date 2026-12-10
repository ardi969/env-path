# env-path

Kelola PATH user dari CLI — list, tambah, hapus, hapus duplikat, dan
pindah posisi entri — tanpa edit registry manual.

PATH yang berantakan itu sumber masalah klasik: entri duplikat, folder
yang sudah dihapus tapi masih nyangkut, atau tools yang ketumpuk urutan
pencariannya. Script ini membaca dan menulis PATH lewat
`[Environment]` (registry `HKCU\Environment` untuk User, `HKLM` untuk
Machine), jadi perubahannya permanen dan langsung terbaca terminal baru.

## Cara pakai

```powershell
# Lihat semua entri User PATH (nomor, status, tanda duplikat)
.\env-path.ps1

# Tambah folder ke User PATH (paling belakang)
.\env-path.ps1 -Add 'C:\Tools\bin'

# Hapus entri nomor 3, atau hapus by path
.\env-path.ps1 -Remove 3
.\env-path.ps1 -Remove 'C:\Tools\bin'

# Hapus semua entri duplikat (pertahankan kemunculan pertama)
.\env-path.ps1 -Dedupe

# Pindah entri nomor 5 ke posisi pertama
.\env-path.ps1 -Move 5 -To 1

# Tambah ke Machine PATH (jalankan sebagai Administrator)
.\env-path.ps1 -Scope Machine -Add 'C:\Tools\bin'

# Ubah PATH sesi ini saja (hilang saat sesi ditutup)
.\env-path.ps1 -Scope Process -Add 'C:\Tools\bin'

# Lihat hasilnya sebagai JSON, atau simpan ke CSV
.\env-path.ps1 -AsJson
.\env-path.ps1 -ExportCsv .\path.csv -Quiet

# Cek dulu tanpa mengubah apa-apa
.\env-path.ps1 -Add 'C:\Tools\bin' -WhatIf
```

Contoh output:

```
  #  Path                      Status    Catatan
---  ------------------------  --------  ---------
  1  C:\Windows\system32       OK
  2  C:\Tools\bin              OK
  3  C:\Old\Folder             Missing
  4  C:\Tools\bin              OK        duplikat
4 entri, 1 tidak ada di disk, 1 duplikat
```

## Perilaku

- **Dedupe case-insensitive**: `C:\Tools\bin` dan `c:\tools\bin`
  dianggap entri yang sama (PATH Windows memang case-insensitive).
- **Tidak menambah dua kali**: `-Add` untuk entri yang sudah ada hanya
  memberi tahu, tanpa mengubah PATH.
- **Path yang tidak ada di disk ditolak** oleh `-Add`, kecuali dengan
  `-Force` (misal folder-nya baru mau dibuat).
- **Entri Missing tidak dihapus otomatis** — hapus manual dengan
  `-Remove` kalau memang sudah tidak dipakai.
- **Sesi ikut diperbarui**: setelah mengubah User atau Machine PATH,
  `$env:Path` di sesi PowerShell saat ini disusun ulang (Machine +
  User), jadi tidak perlu buka terminal baru untuk memakai entri yang
  baru ditambah. Terminal lain yang sudah terbuka tetap memakai PATH
  lama sampai dibuka ulang.
- **Aman**: `-WhatIf`/`-Confirm` didukung (SupportsShouldProcess),
  dan tidak ada penghapusan massal tanpa konfirmasi.

## Exit code

| Kode | Arti |
| ---: | ---- |
| 0 | Berhasil (atau entri sudah ada / tidak ada duplikat untuk `-Add`/`-Dedupe` tanpa perubahan — lihat pesan) |
| 1 | Tidak ada entri, tidak ada yang berubah, atau entri yang dicari tidak ketemu |
| 2 | Salah pakai atau error (misal scope User/Machine di luar Windows, Machine tanpa Administrator) |

## Catatan

- Scope `User`/`Machine` hanya tersedia di Windows (PATH disimpan di
  registry). Di Linux/macOS pakai `-Scope Process`.
- Scope `Machine` butuh Administrator.
- **Belum diuji di Windows asli** — baru logika + baca/tulis PATH sesi
  yang diuji di PowerShell 7.4.6 Linux (lihat `tests/smoke.ps1`).
  Penulisan ke registry User/Machine mengikuti API
  `[Environment]::SetEnvironmentVariable` standar .NET.

## Tes

```powershell
# Dari folder project (butuh pwsh)
.\tests\smoke.ps1
```
