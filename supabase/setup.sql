-- =====================================================================
-- IKB Learning – skema database + Row Level Security (RLS) untuk Supabase
-- Jalankan SEKALI di: Supabase Dashboard > SQL Editor > New query > Run
-- Aman dijalankan ulang (memakai "if not exists" / "or replace" / "drop policy if exists").
-- =====================================================================

-- ---------- 1. TABEL ----------
create table if not exists public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  username   text unique not null,
  full_name  text not null default '',
  role       text not null default 'peserta' check (role in ('peserta','instruktur','admin','mentor','it')),
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.site_settings (          -- satu baris (id = 1)
  id         int primary key default 1 check (id = 1),
  content    jsonb not null default '{}'::jsonb,           -- teks, kontak, profil, tautan pendaftaran
  theme      jsonb not null default '{}'::jsonb,           -- warna, font, radius, navbar, section, branding
  updated_at timestamptz not null default now()
);

create table if not exists public.items (                  -- materi, kuis, assessment
  id          text primary key default gen_random_uuid()::text,
  type        text not null check (type in ('materi','kuis','assessment')),
  title       text not null,
  category    text default '',
  description text default '',
  checklist   jsonb not null default '[]'::jsonb,
  duration    text default '',
  source      text not null check (source in ('link','pdf','builtin')),
  url         text,
  file_path   text,
  file_name   text,
  pass_score  int default 70,
  questions   jsonb not null default '[]'::jsonb,
  published   boolean not null default true,
  sort_order  int not null default 0,
  created_by  text default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create table if not exists public.progress (
  user_id    uuid not null references auth.users(id) on delete cascade,
  item_id    text not null references public.items(id) on delete cascade,
  status     text not null default 'proses' check (status in ('proses','selesai')),
  score      int check (score between 0 and 100),
  attempts   int not null default 0,
  feedback   text,
  graded_by  text,
  updated_at timestamptz not null default now(),
  primary key (user_id, item_id)
);

create table if not exists public.notes (
  id             uuid primary key default gen_random_uuid(),
  participant_id uuid not null references auth.users(id) on delete cascade,
  text           text not null,
  by_name        text,
  created_at     timestamptz not null default now()
);

create table if not exists public.activity_logs (
  id         bigserial primary key,
  user_id    uuid,
  user_name  text,
  action     text,
  created_at timestamptz not null default now()
);

-- ---------- 2. FUNGSI PERAN (security definer agar tidak rekursif di RLS) ----------
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid() and active = true
$$;
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$ select coalesce(public.my_role() = 'admin', false) $$;
-- Siapa yang boleh menulis konten? Ubah ke ('admin') saja bila hanya admin yang boleh.
create or replace function public.can_edit_content() returns boolean
language sql stable security definer set search_path = public as $$ select coalesce(public.my_role() in ('admin','instruktur'), false) $$;
create or replace function public.can_review() returns boolean
language sql stable security definer set search_path = public as $$ select coalesce(public.my_role() in ('admin','instruktur','mentor'), false) $$;
create or replace function public.can_view_all() returns boolean
language sql stable security definer set search_path = public as $$ select coalesce(public.my_role() in ('admin','instruktur','mentor','it'), false) $$;

-- ---------- 3. TRIGGER ----------
-- Profil otomatis dibuat (role = peserta) setiap ada akun baru di Authentication.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username, full_name)
  values (new.id, lower(split_part(new.email,'@',1)),
          coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email,'@',1)))
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Isi profil untuk akun yang sudah ada sebelum skrip ini dijalankan.
insert into public.profiles (id, username, full_name)
select id, lower(split_part(email,'@',1)), split_part(email,'@',1) from auth.users
on conflict (id) do nothing;

-- Peserta tidak boleh mengubah umpan balik / penilai; hanya staf penilai.
create or replace function public.protect_progress() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not public.can_review() then
    if tg_op = 'INSERT' then new.feedback := null; new.graded_by := null;
    else new.feedback := old.feedback; new.graded_by := old.graded_by; end if;
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists trg_protect_progress on public.progress;
create trigger trg_protect_progress before insert or update on public.progress
  for each row execute function public.protect_progress();

-- ---------- 4. ROW LEVEL SECURITY ----------
alter table public.profiles       enable row level security;
alter table public.site_settings  enable row level security;
alter table public.items          enable row level security;
alter table public.progress       enable row level security;
alter table public.notes          enable row level security;
alter table public.activity_logs  enable row level security;

-- profiles
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select to authenticated
  using (id = auth.uid() or public.can_view_all());
drop policy if exists profiles_update_admin on public.profiles;
create policy profiles_update_admin on public.profiles for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles for update to authenticated
  using (id = auth.uid())
  with check (id = auth.uid() and role = public.my_role() and active = true);   -- tidak bisa menaikkan peran sendiri

-- site_settings: PUBLIK baca, ADMIN tulis
drop policy if exists settings_read on public.site_settings;
create policy settings_read on public.site_settings for select to anon, authenticated using (true);
drop policy if exists settings_insert on public.site_settings;
create policy settings_insert on public.site_settings for insert to authenticated with check (public.is_admin());
drop policy if exists settings_update on public.site_settings;
create policy settings_update on public.site_settings for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- items: PUBLIK baca yang terbit, staf konten tulis
drop policy if exists items_read on public.items;
create policy items_read on public.items for select to anon, authenticated
  using (published or public.can_edit_content());
drop policy if exists items_insert on public.items;
create policy items_insert on public.items for insert to authenticated with check (public.can_edit_content());
drop policy if exists items_update on public.items;
create policy items_update on public.items for update to authenticated
  using (public.can_edit_content()) with check (public.can_edit_content());
drop policy if exists items_delete on public.items;
create policy items_delete on public.items for delete to authenticated using (public.can_edit_content());

-- progress
drop policy if exists progress_select on public.progress;
create policy progress_select on public.progress for select to authenticated
  using (user_id = auth.uid() or public.can_view_all());
drop policy if exists progress_insert on public.progress;
create policy progress_insert on public.progress for insert to authenticated
  with check (user_id = auth.uid() or public.can_review());
drop policy if exists progress_update on public.progress;
create policy progress_update on public.progress for update to authenticated
  using (user_id = auth.uid() or public.can_review()) with check (user_id = auth.uid() or public.can_review());
drop policy if exists progress_delete on public.progress;
create policy progress_delete on public.progress for delete to authenticated using (public.is_admin());

-- notes
drop policy if exists notes_select on public.notes;
create policy notes_select on public.notes for select to authenticated
  using (participant_id = auth.uid() or public.can_view_all());
drop policy if exists notes_insert on public.notes;
create policy notes_insert on public.notes for insert to authenticated with check (public.can_review());
drop policy if exists notes_delete on public.notes;
create policy notes_delete on public.notes for delete to authenticated using (public.can_review());

-- activity_logs
drop policy if exists logs_insert on public.activity_logs;
create policy logs_insert on public.activity_logs for insert to authenticated with check (user_id = auth.uid());
drop policy if exists logs_select on public.activity_logs;
create policy logs_select on public.activity_logs for select to authenticated using (public.my_role() in ('admin','it'));

-- ---------- 5. STORAGE (bucket publik "assets": logo, favicon, PDF) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('assets','assets', true, 31457280,
        array['image/png','image/jpeg','image/svg+xml','application/pdf'])
on conflict (id) do update set public = true, file_size_limit = 31457280,
        allowed_mime_types = array['image/png','image/jpeg','image/svg+xml','application/pdf'];

drop policy if exists assets_read on storage.objects;
create policy assets_read on storage.objects for select to anon, authenticated using (bucket_id = 'assets');
drop policy if exists assets_insert on storage.objects;
create policy assets_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'assets' and public.can_edit_content());
drop policy if exists assets_update on storage.objects;
create policy assets_update on storage.objects for update to authenticated
  using (bucket_id = 'assets' and public.can_edit_content());
drop policy if exists assets_delete on storage.objects;
create policy assets_delete on storage.objects for delete to authenticated
  using (bucket_id = 'assets' and public.can_edit_content());

-- ---------- 6. REALTIME (perubahan langsung terlihat tanpa refresh) ----------
do $$ begin
  begin alter publication supabase_realtime add table public.items;         exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.site_settings; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.progress;      exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.notes;         exception when duplicate_object then null; end;
end $$;

-- ---------- 7. DATA AWAL (konten program Optimalisasi Pemasaran) ----------
insert into public.site_settings (id, content, theme) values (1, $json$
{"siteName":"ikb learning","tagline":"Pusat Pembelajaran Optimalisasi Pemasaran dan Kompetensi",
 "heroDesc":"Pelatihan terfokus pada Optimalisasi Pemasaran Media Sosial dan Digital untuk UMKM melalui 3 pilar utama: Optimasi Profil, Mengelola Konten, dan Copywriting yang persuasif.",
 "registrationTitle":"Pendaftaran Kelas Optimalisasi Pemasaran","registrationBtnLabel":"Buka Form Pendaftaran Peserta",
 "registrationUrl":"https://docs.google.com/forms",
 "registrationDesc":"Lengkapi data diri Anda melalui formulir Google Form resmi untuk mendaftar kelas Optimalisasi Pemasaran (Optimasi Profil, Mengelola Konten, dan Copywriting).",
 "profile":"ikb learning adalah pusat pembelajaran praktis yang berfokus pada Optimalisasi Pemasaran untuk membantu pelaku usaha dan profesional membangun kehadiran digital yang kuat.\n\nMelalui program pelatihan terfokus ini, peserta dibimbing mulai dari penataan profil bisnis yang meyakinkan, pengelolaan konten terjadwal berbasis pilar komunikasi, hingga penyusunan copywriting yang mendorong respons dan penjualan secara berkelanjutan.",
 "email":"akademik@ikblearning.id","phone":"+62 812-8899-2026","whatsapp":"6281288992026",
 "address":"Menara Cakrawala Lt. 12, Jl. M.H. Thamrin No. 9, Jakarta Pusat"}
$json$::jsonb, '{}'::jsonb) on conflict (id) do nothing;

insert into public.items (id,type,title,category,description,checklist,duration,source,url,published,sort_order) values
('mat-profil','materi','Modul 1: Optimasi Profil Bisnis dan Kredibilitas Digital','Optimasi Profil',
 'Ubah halaman profil atau akun bisnis Anda menjadi etalase yang jelas, kredibel, dan mudah dipahami calon pelanggan dalam hitungan detik.',
 '["Gunakan foto profil/logo beresolusi tinggi dengan kontras yang jelas","Susun bio singkat yang memuat keunikan nilai (USP) dan target audiens","Rapikan sorotan/highlight informasi produk, testimoni, dan jam layanan","Sematkan tautan Call-to-Action (CTA) / WhatsApp aktif yang mudah diakses"]'::jsonb,
 '','link','https://www.youtube.com/watch?v=nU-IIXBWlS4',true,1),
('mat-konten','materi','Modul 2: Mengelola Konten dan Jadwal Publikasi Konsisten','Mengelola Konten',
 'Bangun sistem pengelolaan konten terstruktur agar produksi konten tidak lagi dadakan, tetap relevan, dan seimbang antara edukasi, sosial bukti, serta promosi.',
 '["Bagi pilar konten (Edukasi, Problem-Solution, Testimoni, dan Penawaran)","Susun kalender konten mingguan/bulanan beserta jadwal posting tetap","Siapkan bank aset visual dan template desain agar produksi lebih cepat","Evaluasi performa jangkauan, simpanan, dan interaksi secara berkala"]'::jsonb,
 '','link','https://www.youtube.com/watch?v=WEDIj9JBTC8',true,2),
('mat-copywriting','materi','Modul 3: Copywriting Persuasif dan Ajakan Bertindak (CTA)','Copywriting',
 'Latih keterampilan menulis teks pemasaran yang memikat perhatian sejak baris pertama, menyentuh kebutuhan pembaca, dan mengarahkan ke tindakan nyata.',
 '["Tulis headline/hook pembuka yang spesifik dan relevan dengan masalah audiens","Gunakan bahasa yang lugas, empatik, dan fokus pada manfaat (benefit)","Sertakan bukti sosial atau detail pendukung untuk mengurangi keraguan","Tutup dengan Call-to-Action (CTA) yang jelas dan mudah diikuti pembaca"]'::jsonb,
 '','link','https://www.youtube.com/watch?v=Z90xp_111_0',true,3),
('quiz-1','kuis','Pre-Test: Pemetaan Dasar Optimalisasi Pemasaran','Pre-Test',
 'Ukur pemahaman awal Anda mengenai optimasi profil, pengelolaan konten, dan dasar copywriting sebelum memulai modul.',
 '[]'::jsonb,'15 Menit','link','https://docs.google.com/forms',true,4),
('quiz-2','assessment','Assessment Praktik: Audit Profil, Kalender Konten dan Copywriting','Studi Kasus / Assessment',
 'Evaluasi penerapan langsung 3 modul: perbaikan bio/profil, rencana konten, serta naskah copywriting promosi.',
 '[]'::jsonb,'30 Menit','link','https://quizizz.com',true,5)
on conflict (id) do nothing;

-- ---------- 8. SETELAH MEMBUAT AKUN DI AUTHENTICATION > USERS, JALANKAN BAGIAN INI ----------
-- (hapus tanda -- pada baris di bawah, sesuaikan username dengan bagian sebelum @ pada email akun)
-- update public.profiles set role='admin',      full_name='Admin Demo'      where username='admin';
-- update public.profiles set role='instruktur', full_name='Instruktur Demo' where username='itr';
-- update public.profiles set role='mentor',     full_name='Mentor Demo'     where username='mentor';
-- update public.profiles set role='it',         full_name='Tim IT Demo'     where username='it';
-- update public.profiles set role='peserta',    full_name='Peserta Demo'    where username='peserta';
