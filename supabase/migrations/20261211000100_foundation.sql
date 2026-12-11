-- Foundation: locations, people, data-driven RBAC, tamper-evident audit log, event outbox.
-- Every later module attaches to these tables through foreign keys; nothing here is reshaped
-- to add a module (see docs/DATA_MODEL.md).

create extension if not exists citext with schema extensions;
create extension if not exists vector with schema extensions;
create extension if not exists pg_trgm with schema extensions;

-- Bilingual content: {"en": "...", "hi": "..."}; English is mandatory, other locales optional.
create domain public.localized_text as jsonb
  check (jsonb_typeof(value) = 'object' and value ? 'en');

create function public.set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Locations (multi-location ready from day one)
-- ---------------------------------------------------------------------------
create table public.locations (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  name public.localized_text not null,
  timezone text not null default 'Asia/Kolkata',
  currency char(3) not null default 'INR',
  country char(2) not null default 'IN',
  address jsonb not null default '{}',
  lat numeric(9, 6),
  lng numeric(9, 6),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger locations_updated_at before update on public.locations
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Identity: profiles (logins) and people (anyone we hold a record for)
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  full_name text,
  phone_e164 text,
  preferred_locale text not null default 'en' check (preferred_locale in ('en', 'hi')),
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger profiles_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();

create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, new.raw_user_meta_data ->> 'full_name');
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- A person may be a guest, lead, student, pilot or instructor (or several). Guests and leads
-- usually have no login, so profile_id is optional.
create type public.person_kind as enum ('guest', 'lead', 'student', 'pilot', 'instructor', 'staff');

create table public.people (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid unique references public.profiles (id) on delete set null,
  kinds public.person_kind[] not null default '{}',
  full_name text not null,
  email extensions.citext,
  phone_e164 text check (phone_e164 is null or phone_e164 ~ '^\+[1-9][0-9]{6,14}$'),
  country char(2),
  date_of_birth date,
  gender text,
  weight_kg numeric(5, 1),
  emergency_contact jsonb,
  marketing_consent boolean not null default false,
  whatsapp_opt_in_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index people_email_idx on public.people (email);
create unique index people_phone_uidx on public.people (phone_e164) where phone_e164 is not null;
create index people_name_trgm_idx on public.people using gin (full_name extensions.gin_trgm_ops);
create trigger people_updated_at before update on public.people
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- RBAC: roles and permissions are rows, so new roles (Pilot, Accountant, Location Manager)
-- are configuration, not code.
-- ---------------------------------------------------------------------------
create table public.roles (
  key text primary key,
  name text not null,
  description text,
  is_staff boolean not null default true
);

create table public.permissions (
  key text primary key,
  module text not null,
  description text
);

create table public.role_permissions (
  role_key text not null references public.roles (key) on delete cascade,
  permission_key text not null references public.permissions (key) on delete cascade,
  primary key (role_key, permission_key)
);

-- location_id null = all locations.
create table public.memberships (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  role_key text not null references public.roles (key),
  location_id uuid references public.locations (id) on delete cascade,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique nulls not distinct (user_id, role_key, location_id)
);

create function public.has_permission(p_permission text, p_location uuid default null)
returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.memberships m
    join public.role_permissions rp on rp.role_key = m.role_key
    where m.user_id = (select auth.uid())
      and m.active
      and rp.permission_key = p_permission
      and (m.location_id is null or p_location is null or m.location_id = p_location)
  );
$$;

create function public.is_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.memberships m
    join public.roles r on r.key = m.role_key
    where m.user_id = (select auth.uid()) and m.active and r.is_staff
  );
$$;

create function public.current_person_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.people where profile_id = (select auth.uid());
$$;

-- ---------------------------------------------------------------------------
-- Settings (feature flags, AI kill switch, policies), optionally per location
-- ---------------------------------------------------------------------------
create table public.settings (
  key text not null,
  location_id uuid references public.locations (id) on delete cascade,
  value jsonb not null,
  updated_by uuid references public.profiles (id),
  updated_at timestamptz not null default now(),
  unique nulls not distinct (key, location_id)
);

-- ---------------------------------------------------------------------------
-- Audit log: append-only, hash-chained so tampering is detectable.
-- ---------------------------------------------------------------------------
create table public.audit_log (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  actor_kind text not null default 'user' check (actor_kind in ('user', 'system', 'ai')),
  actor_id uuid,
  action text not null,
  entity_type text not null,
  entity_id text,
  location_id uuid,
  data jsonb not null default '{}',
  prev_hash text,
  hash text not null
);
create index audit_log_entity_idx on public.audit_log (entity_type, entity_id);

create function public.audit_log_chain() returns trigger
language plpgsql as $$
begin
  perform pg_advisory_xact_lock(hashtext('public.audit_log'));
  select hash into new.prev_hash from public.audit_log order by id desc limit 1;
  new.hash := encode(
    sha256(convert_to(
      coalesce(new.prev_hash, '') || new.occurred_at::text || new.actor_kind ||
      coalesce(new.actor_id::text, '') || new.action || new.entity_type ||
      coalesce(new.entity_id, '') || new.data::text,
      'UTF8')),
    'hex');
  return new;
end $$;
create trigger audit_log_chain before insert on public.audit_log
  for each row execute function public.audit_log_chain();

create function public.audit_log_immutable() returns trigger
language plpgsql as $$
begin
  raise exception 'audit_log is append-only';
end $$;
create trigger audit_log_no_update before update or delete on public.audit_log
  for each row execute function public.audit_log_immutable();

create function public.write_audit(
  p_action text, p_entity_type text, p_entity_id text,
  p_data jsonb default '{}', p_actor_kind text default 'user', p_location uuid default null
) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor_kind, actor_id, action, entity_type, entity_id, location_id, data)
  values (p_actor_kind, (select auth.uid()), p_action, p_entity_type, p_entity_id, p_location, p_data);
$$;

-- ---------------------------------------------------------------------------
-- Domain events (transactional outbox). Producers insert in the same transaction as the
-- state change; the worker claims and dispatches them to subscribers (email, WhatsApp, AI).
-- ---------------------------------------------------------------------------
create table public.domain_events (
  id bigint generated always as identity primary key,
  type text not null,
  aggregate_type text not null,
  aggregate_id text not null,
  location_id uuid,
  payload jsonb not null default '{}',
  occurred_at timestamptz not null default now(),
  available_at timestamptz not null default now(),
  attempts int not null default 0,
  locked_until timestamptz,
  processed_at timestamptz,
  last_error text
);
create index domain_events_pending_idx on public.domain_events (available_at)
  where processed_at is null;

create function public.emit_event(
  p_type text, p_aggregate_type text, p_aggregate_id text,
  p_payload jsonb default '{}', p_location uuid default null
) returns bigint
language sql security definer set search_path = '' as $$
  insert into public.domain_events (type, aggregate_type, aggregate_id, payload, location_id)
  values (p_type, p_aggregate_type, p_aggregate_id, p_payload, p_location)
  returning id;
$$;

create function public.claim_events(p_limit int default 50, p_lease interval default '2 minutes')
returns setof public.domain_events
language sql security definer set search_path = '' as $$
  update public.domain_events e
  set locked_until = now() + p_lease, attempts = e.attempts + 1
  where e.id in (
    select id from public.domain_events
    where processed_at is null
      and available_at <= now()
      and (locked_until is null or locked_until < now())
      and attempts < 10
    order by id
    for update skip locked
    limit p_limit
  )
  returning e.*;
$$;

-- ---------------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------------
alter table public.locations enable row level security;
alter table public.profiles enable row level security;
alter table public.people enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.memberships enable row level security;
alter table public.settings enable row level security;
alter table public.audit_log enable row level security;
alter table public.domain_events enable row level security;

create policy "locations are public" on public.locations for select using (active);
create policy "staff manage locations" on public.locations for all
  using (public.has_permission('settings.manage')) with check (public.has_permission('settings.manage'));

create policy "read own profile" on public.profiles for select
  using (id = (select auth.uid()) or public.is_staff());
create policy "update own profile" on public.profiles for update
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy "read own person or staff" on public.people for select
  using (profile_id = (select auth.uid()) or public.has_permission('people.read'));
create policy "staff manage people" on public.people for all
  using (public.has_permission('people.manage')) with check (public.has_permission('people.manage'));

create policy "staff read rbac" on public.roles for select using (public.is_staff());
create policy "staff read permissions" on public.permissions for select using (public.is_staff());
create policy "staff read role permissions" on public.role_permissions for select using (public.is_staff());
create policy "read own memberships" on public.memberships for select
  using (user_id = (select auth.uid()) or public.has_permission('staff.manage'));
create policy "manage memberships" on public.memberships for all
  using (public.has_permission('staff.manage')) with check (public.has_permission('staff.manage'));

create policy "staff read settings" on public.settings for select using (public.is_staff());
create policy "manage settings" on public.settings for all
  using (public.has_permission('settings.manage')) with check (public.has_permission('settings.manage'));

create policy "read audit log" on public.audit_log for select using (public.has_permission('audit.read'));
-- domain_events: service role only (no policies).

revoke execute on function public.emit_event, public.claim_events, public.write_audit
  from public, anon, authenticated;
grant execute on function public.write_audit to authenticated;
