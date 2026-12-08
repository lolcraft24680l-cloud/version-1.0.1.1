-- Lumio · Supabase-Schema für Konto & Synchronisierung
-- Im Supabase-Dashboard unter "SQL Editor" einfügen und ausführen.

-- 1) Tabelle für den Lernstand (ein Datensatz pro Nutzer)
create table if not exists public.lumio_snapshots (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  data       jsonb not null,
  updated_at timestamptz not null default now()
);

alter table public.lumio_snapshots enable row level security;

drop policy if exists "Snapshot lesen" on public.lumio_snapshots;
drop policy if exists "Snapshot anlegen" on public.lumio_snapshots;
drop policy if exists "Snapshot aktualisieren" on public.lumio_snapshots;

create policy "Snapshot lesen" on public.lumio_snapshots
  for select to authenticated using (auth.uid() = user_id);
create policy "Snapshot anlegen" on public.lumio_snapshots
  for insert to authenticated with check (auth.uid() = user_id);
create policy "Snapshot aktualisieren" on public.lumio_snapshots
  for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- 2) Privater Speicher-Bucket für die Original-Dokumente
insert into storage.buckets (id, name, public)
values ('documents', 'documents', false)
on conflict (id) do nothing;

drop policy if exists "Eigene Dokumente" on storage.objects;
create policy "Eigene Dokumente" on storage.objects
  for all to authenticated
  using (bucket_id = 'documents' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'documents' and (storage.foldername(name))[1] = auth.uid()::text);
