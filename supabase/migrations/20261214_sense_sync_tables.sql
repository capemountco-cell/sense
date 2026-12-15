-- Applied to the Supabase project "fillsign". Service role only; the app reaches these via the sense-sync edge function.
create table if not exists public.sense_devices (
  device_id text primary key,
  secret_hash text not null,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);
alter table public.sense_devices enable row level security;

create table if not exists public.sense_records (
  device_id text not null references public.sense_devices(device_id) on delete cascade,
  id uuid not null,
  kind text not null check (kind in ('session','exercise','settings')),
  payload jsonb not null,
  updated_at timestamptz not null,
  deleted boolean not null default false,
  synced_at timestamptz not null default now(),
  primary key (device_id, id)
);
create index if not exists sense_records_sync_idx on public.sense_records (device_id, synced_at);
alter table public.sense_records enable row level security;
