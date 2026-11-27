# IKB Learning – Panduan Setup (Supabase + GitHub Pages)

Website tetap **statis** (`index.html`, `css/style.css`, `js/app.js`). Semua data kini disimpan di **Supabase**, sehingga perubahan admin terlihat oleh semua pengunjung di perangkat mana pun.

## 1. Arsitektur singkat

```
Browser pengunjung / admin
   │  (HTML + CSS + Vanilla JS statis di GitHub Pages / hosting apa pun)
   │  supabase-js (CDN, tanpa build tools) memakai anon key
   ▼
Supabase
 ├─ Auth          → login email+kata sandi (akun dibuat admin, pendaftaran publik dimatikan)
 ├─ Postgres+RLS  → konten, pengaturan, tema, progres, catatan, log
 ├─ Storage       → bucket publik "assets" (logo, favicon, PDF materi)
 └─ Realtime      → perubahan konten/tema langsung muncul di semua tab pengunjung
```

**Mengapa Supabase, bukan Firebase?** Postgres + Row Level Security membuat aturan "pengunjung hanya baca, admin boleh tulis" ditulis sebagai SQL yang jelas dan bisa diaudit; library-nya cukup satu tag `<script>`; Auth, Storage, dan Realtime sudah satu paket di tier gratis.

### Struktur database

| Tabel | Isi | Baca | Tulis |
|---|---|---|---|
| `site_settings` (1 baris, id=1) | `content` (nama, slogan, kontak, profil, tautan pendaftaran) dan `theme` (warna, font, radius, navbar, section tampil/sembunyi, branding: judul tab, logo, favicon) | **Publik** | **Admin** |
| `items` | materi, kuis, assessment (tautan / PDF / soal bawaan, checklist, durasi, status terbit) | **Publik** (hanya yang terbit) | Admin dan Instruktur |
| `profiles` | username, nama, **peran**, status aktif (otomatis dibuat saat akun baru) | Diri sendiri; staf melihat semua | Admin (peran, status); diri sendiri (nama) |
| `progress` | nilai, status, umpan balik per peserta per konten | Pemilik; staf | Pemilik; Admin, Instruktur, Mentor (menilai) |
| `notes` | catatan mentoring | Peserta terkait; staf | Admin, Instruktur, Mentor |
| `activity_logs` | jejak aktivitas | Admin, Tim IT | Pengguna login (hanya atas namanya) |
| Storage `assets` | logo, favicon, PDF | **Publik** | Admin dan Instruktur |

Bila ingin **hanya Admin** yang boleh menulis konten, ubah fungsi `can_edit_content()` di `supabase/setup.sql` menjadi `in ('admin')`.

## 2. Setup Supabase (± 10 menit)

1. Daftar di **supabase.com** → **New project** (pilih region terdekat, misalnya Singapore). Simpan *Database Password*.
2. Buka **SQL Editor → New query**, tempel seluruh isi `supabase/setup.sql`, klik **Run**. Skrip ini membuat tabel, kebijakan keamanan (RLS), bucket Storage, Realtime, dan data awal. Aman dijalankan ulang.
3. **Project Settings → API**: salin **Project URL** dan **anon public key**, tempel ke dua konstanta paling atas `js/app.js`:
   ```js
   const SUPABASE_URL='https://xxxx.supabase.co';
   const SUPABASE_ANON_KEY='eyJ...';
   ```
   Anon key memang boleh publik. **Jangan pernah** menaruh `service_role` key di website.
4. **Authentication → Sign In / Providers → Email**: **matikan "Allow new users to sign up"** (agar orang asing tidak bisa mendaftar sendiri). Opsional: matikan "Confirm email".
5. **Authentication → Users → Add user → Create new user**, centang **Auto Confirm User**. Buat akun demo:

   | Login (nama pengguna) | Email | Kata sandi | Peran |
   |---|---|---|---|
   | admin | admin@ikblearning.id | admin123 | Admin |
   | Itr | itr@ikblearning.id | Itr123 | Instruktur |
   | Mentor | mentor@ikblearning.id | Mentor123 | Mentor |
   | IT | it@ikblearning.id | IT12345 | Tim IT |
   | peserta | peserta@ikblearning.id | peserta123 | Peserta |

   Supabase mewajibkan kata sandi minimal 6 karakter, jadi kata sandi Tim IT menjadi `IT12345` (bukan `IT123`). Kolom login menerima nama pengguna saja (otomatis ditambah `@ikblearning.id`; ubah lewat konstanta `EMAIL_DOMAIN`) atau email lengkap. Spasi pada kata sandi diabaikan, jadi `Itr 123` tetap bisa dipakai.
6. Kembali ke **SQL Editor**, jalankan bagian bawah `setup.sql` (bagian 8, hapus tanda `--`) untuk menetapkan peran tiap akun. Atau, setelah login sebagai admin, ubah peran di menu **Pengguna**.
7. Cek: **Storage** harus memiliki bucket `assets` (public) dan **Database → Replication** harus mencantumkan `items`, `site_settings`, `progress`, `notes`.

## 3. Menjalankan dan mempublikasikan

- **Lokal**: jalankan server statis, misalnya `python -m http.server 8000` di folder ini, lalu buka `http://localhost:8000`.
- **GitHub Pages**: unggah isi folder ke repo → **Settings → Pages → Deploy from a branch → main / root**. Lalu di Supabase **Authentication → URL Configuration**, isi *Site URL* dengan alamat GitHub Pages Anda.

## 4. Cara admin mengubah website (tanpa menyentuh kode)

- **Pengaturan Website → Informasi Website**: nama, slogan, kontak, profil, teks dan tautan pendaftaran.
- **Pengaturan Website → Tampilan & UI/UX**: warna (color picker), font Google Fonts, ukuran font, bentuk sudut (kotak / sedang / bulat), gaya navbar, tampil/sembunyi section, judul tab, logo, favicon. Perubahan tampil langsung sebagai pratinjau; klik **Simpan tampilan** agar berlaku untuk semua pengunjung.
- **Kelola Konten**: tambah, edit, terbitkan, atau hapus materi, kuis, dan assessment (tautan, PDF, atau soal pilihan ganda).

Tema bekerja lewat **CSS Variables** di `:root` (`--primary`, `--secondary`, `--accent`, `--dark`, `--bg`, `--surface`, `--text`, `--font`, `--fs`, `--r-card`, dst.). `js/app.js` membaca kolom `theme` dari `site_settings` dan menyuntikkannya ke `:root` saat halaman dimuat, serta saat Realtime mengabarkan ada perubahan.

## 5. Catatan keamanan

- Hak tulis ditegakkan oleh **RLS di database**, bukan oleh JavaScript. Menyembunyikan tombol di UI saja tidak cukup, dan tidak dipakai sebagai pengaman.
- Pengunjung anonim hanya bisa membaca pengaturan dan konten yang **terbit**.
- Soal kuis bawaan (termasuk kunci jawaban) ikut terbaca oleh pengunjung karena kuis dinilai di browser. Untuk ujian yang serius, pakai Google Form/Quizizz (tautan) atau tambahkan Edge Function untuk penilaian.
- Nilai kuis berbasis tautan diisi sendiri oleh peserta dan dapat dikoreksi oleh instruktur atau mentor.
- File di bucket `assets` bersifat publik (siapa pun yang tahu URL-nya bisa membuka). Jangan unggah dokumen rahasia.
- Akun baru dibuat lewat dashboard Supabase, karena pembuatan akun dari browser membutuhkan `service_role` key yang tidak boleh ada di website.

## 6. Pemecahan masalah

| Gejala | Penyebab / solusi |
|---|---|
| Layar "Website belum terhubung" | `SUPABASE_URL` / `SUPABASE_ANON_KEY` belum diisi |
| "Tidak dapat memuat data" | `setup.sql` belum dijalankan, atau URL/key salah |
| Login gagal | Akun belum dibuat / belum *Auto Confirm* / kata sandi kurang dari 6 karakter |
| "Akun belum aktif atau belum punya profil" | Jalankan ulang `setup.sql` (mengisi profil akun lama) |
| Admin tidak bisa menyimpan ("tidak punya izin") | Peran akun belum `admin` (langkah 6) |
| Perubahan tidak muncul otomatis di tab lain | Realtime belum aktif untuk tabel; data tetap muncul saat refresh |
