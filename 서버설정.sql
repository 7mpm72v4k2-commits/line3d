-- =====================================================================
-- 3D 선로관리 — 서버(Supabase) 한 번에 설정
-- Supabase › SQL Editor › New query 에 이 파일 전부 붙여넣고 [Run] 한 번.
-- 경고 창이 뜨면 [Run this query] 를 누르세요. 여러 번 실행해도 괜찮아요.
-- 만들어지는 것: 선로·기별사진 표, 사진 보관함, 회원(가입·관리자 승인),
--               순시 위치공유·응급신호, 이도측정 결과, 외물접촉(중장비 접근) 신고
-- =====================================================================

-- ■ A. 선로·기별사진 표
-- 1) 선로 표 (3D 뷰어)
create table if not exists public.tower3d_lines (
  id text primary key,
  data jsonb not null,
  updated_by text,
  updated_at timestamptz not null default now()
);

-- 2) 기별사진 표
create table if not exists public.tower3d_photos (
  id text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);

-- 3) 고칠 때마다 수정 시각 갱신 (다른 사람 폰에 바로 반영되게)
create or replace function public.tower3d_touch() returns trigger
language plpgsql as $$ begin new.updated_at = now(); return new; end $$;
drop trigger if exists tower3d_lines_touch on public.tower3d_lines;
create trigger tower3d_lines_touch before update on public.tower3d_lines
  for each row execute function public.tower3d_touch();
drop trigger if exists tower3d_photos_touch on public.tower3d_photos;
create trigger tower3d_photos_touch before update on public.tower3d_photos
  for each row execute function public.tower3d_touch();

-- 4) 사진 보관함
insert into storage.buckets (id, name, public) values ('tower-photos', 'tower-photos', false)
  on conflict (id) do nothing;

-- ■ B. 회원 (맨 처음 가입한 사람이 관리자)
-- 철탑 3D + 기별사진 v21: 회원가입(아이디) · 관리자 승인 · 비회원은 보기만

-- 1) 회원 표
create table if not exists public.tower3d_members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  login text unique not null,
  name text not null default '',
  approved boolean not null default false,
  is_admin boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.tower3d_members enable row level security;
grant select on public.tower3d_members to authenticated;

create or replace function public.tower3d_is_member() returns boolean
language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.tower3d_members where user_id = auth.uid() and approved) $$;

create or replace function public.tower3d_is_admin() returns boolean
language sql stable security definer set search_path = public as
$$ select exists(select 1 from public.tower3d_members where user_id = auth.uid() and approved and is_admin) $$;

drop policy if exists "tower3d members read" on public.tower3d_members;
create policy "tower3d members read" on public.tower3d_members for select to authenticated
  using (user_id = auth.uid() or public.tower3d_is_admin());

-- 2) 가입 신청 (맨 처음 가입한 사람은 자동으로 관리자·승인)
create or replace function public.tower3d_register(p_login text, p_name text) returns public.tower3d_members
language plpgsql security definer set search_path = public as $$
declare r public.tower3d_members; first boolean;
begin
  if auth.uid() is null then raise exception '로그인이 필요해요'; end if;
  select not exists(select 1 from public.tower3d_members where is_admin) into first;
  insert into public.tower3d_members(user_id, login, name, approved, is_admin)
    values (auth.uid(), lower(p_login), coalesce(p_name, ''), first, first)
    on conflict (user_id) do update set name = case when excluded.name <> '' then excluded.name else tower3d_members.name end
    returning * into r;
  return r;
end $$;
grant execute on function public.tower3d_register(text, text) to authenticated;

-- 3) 관리자: 승인·승인 취소·관리자 지정
create or replace function public.tower3d_set_member(p_uid uuid, p_approved boolean, p_admin boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.tower3d_is_admin() then raise exception '관리자만 할 수 있어요'; end if;
  if p_uid = auth.uid() and (not p_admin or not p_approved) then raise exception '내 관리자 권한은 스스로 뺄 수 없어요'; end if;
  update public.tower3d_members set approved = p_approved, is_admin = (p_admin and p_approved) where user_id = p_uid;
end $$;
grant execute on function public.tower3d_set_member(uuid, boolean, boolean) to authenticated;

-- 4) 선로·사진 표: 보기는 누구나, 고치기는 승인된 회원만
drop policy if exists "tower3d open lines"  on public.tower3d_lines;
drop policy if exists "tower3d open photos" on public.tower3d_photos;
revoke insert, update, delete on public.tower3d_lines  from anon;
revoke insert, update, delete on public.tower3d_photos from anon;
grant select on public.tower3d_lines  to anon, authenticated;
grant select on public.tower3d_photos to anon, authenticated;
grant insert, update, delete on public.tower3d_lines  to authenticated;
grant insert, update, delete on public.tower3d_photos to authenticated;

drop policy if exists "tower3d read lines"   on public.tower3d_lines;
drop policy if exists "tower3d write lines"  on public.tower3d_lines;
drop policy if exists "tower3d read photos"  on public.tower3d_photos;
drop policy if exists "tower3d write photos" on public.tower3d_photos;
create policy "tower3d read lines"   on public.tower3d_lines  for select to anon, authenticated using (true);
create policy "tower3d write lines"  on public.tower3d_lines  for all to authenticated
  using (public.tower3d_is_member()) with check (public.tower3d_is_member());
create policy "tower3d read photos"  on public.tower3d_photos for select to anon, authenticated using (true);
create policy "tower3d write photos" on public.tower3d_photos for all to authenticated
  using (public.tower3d_is_member()) with check (public.tower3d_is_member());

-- 5) 사진 보관함: 보기는 누구나, 올리기·지우기는 승인된 회원만
drop policy if exists "tower3d open storage"   on storage.objects;
drop policy if exists "tower3d read storage"   on storage.objects;
drop policy if exists "tower3d insert storage" on storage.objects;
drop policy if exists "tower3d update storage" on storage.objects;
drop policy if exists "tower3d delete storage" on storage.objects;
create policy "tower3d read storage"   on storage.objects for select to anon, authenticated using (bucket_id = 'tower-photos');
create policy "tower3d insert storage" on storage.objects for insert to authenticated
  with check (bucket_id = 'tower-photos' and public.tower3d_is_member());
create policy "tower3d update storage" on storage.objects for update to authenticated
  using (bucket_id = 'tower-photos' and public.tower3d_is_member()) with check (bucket_id = 'tower-photos' and public.tower3d_is_member());
create policy "tower3d delete storage" on storage.objects for delete to authenticated
  using (bucket_id = 'tower-photos' and public.tower3d_is_member());


-- ■ C. 선로 삭제는 관리자만
-- v21.4 선로 삭제는 관리자만 (서버에서도 막기)
drop policy if exists "tower3d write lines"  on public.tower3d_lines;
drop policy if exists "tower3d insert lines" on public.tower3d_lines;
drop policy if exists "tower3d update lines" on public.tower3d_lines;
drop policy if exists "tower3d delete lines" on public.tower3d_lines;
create policy "tower3d insert lines" on public.tower3d_lines for insert to authenticated
  with check (public.tower3d_is_member());
create policy "tower3d update lines" on public.tower3d_lines for update to authenticated
  using (public.tower3d_is_member()) with check (public.tower3d_is_member());
create policy "tower3d delete lines" on public.tower3d_lines for delete to authenticated
  using (public.tower3d_is_admin());


-- ■ D. 순시 위치공유 · 응급신호
-- 3D 기별관리 v21.88: 순시 중 위치 공유 + 🆘 응급 신호
-- 직원 위치는 민감한 정보라서 보기도 '승인된 회원'만 할 수 있어요 (비회원·보기 전용은 못 봄).
-- 위치는 순시 중이거나 응급 신호를 보냈을 때만 올라가고, 한 사람당 한 줄(마지막 위치)만 남아요.

create table if not exists public.tower3d_live (
  user_id    uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  name       text not null default '',
  phone      text not null default '',              -- 응급 때 동료가 걸 수 있는 번호 (선택)
  line_id    text,
  line_name  text not null default '',
  lat        double precision,
  lng        double precision,
  acc        real,                                   -- 위치 정확도 (m)
  status     text not null default 'patrol' check (status in ('patrol','sos','off')),
  sos_at     timestamptz,
  sos_reason text not null default '',
  ack_name   text not null default '',               -- 응급 신호를 확인한 사람
  ack_at     timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.tower3d_live enable row level security;
revoke all on public.tower3d_live from anon;
grant select, insert, update, delete on public.tower3d_live to authenticated;

drop policy if exists "tower3d live read"   on public.tower3d_live;
drop policy if exists "tower3d live insert" on public.tower3d_live;
drop policy if exists "tower3d live update" on public.tower3d_live;
drop policy if exists "tower3d live delete" on public.tower3d_live;
create policy "tower3d live read"   on public.tower3d_live for select to authenticated
  using (public.tower3d_is_member());
create policy "tower3d live insert" on public.tower3d_live for insert to authenticated
  with check (public.tower3d_is_member() and user_id = auth.uid());
create policy "tower3d live update" on public.tower3d_live for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "tower3d live delete" on public.tower3d_live for delete to authenticated
  using (user_id = auth.uid() or public.tower3d_is_admin());

-- 다른 직원의 응급 신호에 "확인(출동 중)" 표시만 남기는 함수 (위치·상태는 못 바꿈)
create or replace function public.tower3d_live_ack(p_uid uuid, p_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.tower3d_is_member() then raise exception '승인된 회원만 할 수 있어요'; end if;
  update public.tower3d_live set ack_name = coalesce(p_name, ''), ack_at = now()
   where user_id = p_uid and status = 'sos';
end $$;
grant execute on function public.tower3d_live_ack(uuid, text) to authenticated;

-- 응급 신호가 바로 뜨도록 실시간 알림에 넣기 (이미 들어 있으면 건너뜀)
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tower3d_live') then
    execute 'alter publication supabase_realtime add table public.tower3d_live';
  end if;
exception when undefined_object then null;
end $$;


-- ■ E. 이도측정 결과
-- 이도측정 앱(SagMeasure) ↔ 3D 기별관리 연동: 이도 측정 결과 표
-- 보기: 누구나 (3D 기별관리와 같음) · 올리기: 승인된 회원 · 지우기: 올린 사람 또는 관리자

create table if not exists public.tower3d_sag (
  id          bigserial primary key,
  client_key  text unique not null,              -- 앱이 만든 고유번호 (같은 측정이 두 번 올라가지 않게)
  line_id     text,                              -- 3D 기별관리 선로 id (목록에서 골랐을 때)
  line_name   text not null default '',
  kv          int,
  span_from   text,                              -- 경간 시작 철탑 번호 (예: 12)
  span_to     text,                              -- 경간 끝 철탑 번호 (예: 13)
  span_label  text not null default '',          -- 앱에 적힌 선로명/경간 그대로
  phase       text not null default '',
  sag         numeric not null,                  -- 경간 중앙 이도 (m)
  sag_err     numeric,
  span_len    numeric,
  dh          numeric,
  ratio       numeric,                           -- 이도/경간 (%)
  air_t       numeric,
  weather     text,
  conductor   text,
  spacer      int,
  survey      numeric,                           -- 측량기 이도 (비교용)
  worker      text,
  memo        text,
  mode        text,
  app_ver     text,
  measured_at timestamptz not null,
  data        jsonb,                             -- ①②③ 측정점 원본
  created_by  uuid default auth.uid() references auth.users(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists tower3d_sag_line on public.tower3d_sag(line_id, measured_at desc);

alter table public.tower3d_sag enable row level security;
grant select on public.tower3d_sag to anon, authenticated;
grant insert, update, delete on public.tower3d_sag to authenticated;
grant usage, select on sequence public.tower3d_sag_id_seq to authenticated;

drop policy if exists "tower3d sag read"   on public.tower3d_sag;
drop policy if exists "tower3d sag insert" on public.tower3d_sag;
drop policy if exists "tower3d sag update" on public.tower3d_sag;
drop policy if exists "tower3d sag delete" on public.tower3d_sag;
create policy "tower3d sag read"   on public.tower3d_sag for select to anon, authenticated using (true);
create policy "tower3d sag insert" on public.tower3d_sag for insert to authenticated
  with check (public.tower3d_is_member() and created_by = auth.uid());
create policy "tower3d sag update" on public.tower3d_sag for update to authenticated
  using (public.tower3d_is_member() and (created_by = auth.uid() or public.tower3d_is_admin()))
  with check (public.tower3d_is_member());
create policy "tower3d sag delete" on public.tower3d_sag for delete to authenticated
  using (created_by = auth.uid() or public.tower3d_is_admin());


-- ■ F. 외물접촉 (중장비 접근 신고)
-- 외물접촉 (중장비 송전선 접근경보) v21.99
--
-- · 크레인·펌프카 기사 앱(crane.html)은 로그인 없이 씀. 선로 표를 직접 읽지 못하고,
--   서버 함수 oemul_span 이 "지금 위치에서 100m 안의 경간 하나(철탑 2기)"만 돌려줌 → 선로 전체 좌표는 폰에 안 감
-- · 기사가 [작업 예정]을 누르면 oemul_report 가 tower3d_equip 표에 한 줄 남김 (기기마다 한 줄, 마지막 상태)
-- · 보기·확인은 승인된 회원(직원)만 → 3D 기별관리 앱에 알림 띠·3D 표시·길찾기

create table if not exists public.tower3d_equip (
  id         uuid primary key default gen_random_uuid(),
  token_hash text unique not null,                    -- 기사 폰 표식(원문은 저장 안 함)
  eq         text not null default 'crane',           -- crane / pump / lift
  boom       real,                                    -- 붐 최대 길이 (m)
  lat        double precision,
  lng        double precision,
  acc        real,
  line_id    text,
  line_name  text not null default '',
  span       text not null default '',                -- 예: No.21→No.22
  dist_h     real,                                    -- 가장 가까운 경간까지 수평 거리 (m)
  clear_min  real,                                    -- 기사 앱이 계산한 붐~전선 최소 이격 (m)
  work       text not null default '',
  dur        text not null default '',
  phone      text not null default '',
  status     text not null default 'planned' check (status in ('planned','danger','done')),
  ack_name   text not null default '',
  ack_at     timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.tower3d_equip enable row level security;
revoke all on public.tower3d_equip from anon;
grant select, update, delete on public.tower3d_equip to authenticated;
drop policy if exists "oemul read"   on public.tower3d_equip;
drop policy if exists "oemul update" on public.tower3d_equip;
drop policy if exists "oemul delete" on public.tower3d_equip;
create policy "oemul read"   on public.tower3d_equip for select to authenticated using (public.tower3d_is_member());
create policy "oemul update" on public.tower3d_equip for update to authenticated using (public.tower3d_is_member()) with check (public.tower3d_is_member());
create policy "oemul delete" on public.tower3d_equip for delete to authenticated using (public.tower3d_is_admin());

-- 위치에서 가장 가까운 경간 찾기 (위치가 찍힌 철탑끼리 차례로 이음)
create or replace function public.oemul_nearest(p_lat double precision, p_lng double precision)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  r record; t jsonb; prev jsonb; best jsonb := null; bd double precision := 1e12;
  kx double precision := 111320 * cos(radians(p_lat)); kz double precision := 110574;
  x1 double precision; y1 double precision; x2 double precision; y2 double precision;
  dx double precision; dy double precision; u double precision; d double precision; L2 double precision;
begin
  for r in select id, data from public.tower3d_lines loop
    prev := null;
    for t in select value from jsonb_array_elements(coalesce(r.data->'towers','[]'::jsonb)) loop
      if jsonb_typeof(t->'gps') = 'array' and jsonb_array_length(t->'gps') = 2 then
        if prev is not null then
          x1 := ((prev->'gps'->>1)::float8 - p_lng) * kx; y1 := ((prev->'gps'->>0)::float8 - p_lat) * kz;
          x2 := ((t->'gps'->>1)::float8 - p_lng) * kx;    y2 := ((t->'gps'->>0)::float8 - p_lat) * kz;
          dx := x2 - x1; dy := y2 - y1; L2 := dx*dx + dy*dy;
          u := case when L2 > 0 then greatest(0, least(1, -(x1*dx + y1*dy) / L2)) else 0 end;
          d := sqrt((x1 + u*dx)^2 + (y1 + u*dy)^2);
          if d < bd then
            bd := d;
            best := jsonb_build_object(
              'line_id', r.id,
              'line_name', coalesce(r.data->>'kv','') || 'kV ' || regexp_replace(coalesce(r.data->>'name',''), '\s*T/?L\s*$', '') || ' T/L',
              'kv', coalesce(round(nullif(r.data->>'kv','')::numeric)::int, 154),
              'circuits', coalesce(round(nullif(r.data->>'circuits','')::numeric)::int, 2),
              'a', jsonb_build_object('label', prev->>'label', 'lat', (prev->'gps'->>0)::float8, 'lng', (prev->'gps'->>1)::float8, 'h', prev->'h', 'cir', prev->'cir'),
              'b', jsonb_build_object('label', t->>'label',    'lat', (t->'gps'->>0)::float8,    'lng', (t->'gps'->>1)::float8,    'h', t->'h',    'cir', t->'cir'),
              'u', u);
          end if;
        end if;
        prev := t;
      end if;
    end loop;
  end loop;
  if best is null then return jsonb_build_object('near', false); end if;
  return best || jsonb_build_object('dist', round(bd::numeric, 1));
end $$;
revoke all on function public.oemul_nearest(double precision, double precision) from public, anon, authenticated;

-- 기사 앱용: 100m 안일 때만 그 경간 하나를 돌려줌 (밖이면 near=false 만)
create or replace function public.oemul_span(p_lat double precision, p_lng double precision)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare j jsonb;
begin
  if p_lat is null or p_lng is null or abs(p_lat) > 90 or abs(p_lng) > 180 then return jsonb_build_object('near', false); end if;
  j := public.oemul_nearest(p_lat, p_lng);
  if coalesce((j->>'near')::boolean, true) = false or (j->>'dist')::float8 > 100 then
    return jsonb_build_object('near', false);
  end if;
  return j || jsonb_build_object('near', true);
end $$;
grant execute on function public.oemul_span(double precision, double precision) to anon, authenticated;

-- 기사 앱용: 작업 예정 / 위험 / 작업 끝 알리기 (기기마다 한 줄)
create or replace function public.oemul_report(
  p_token text, p_eq text, p_boom real, p_lat double precision, p_lng double precision, p_acc real,
  p_work text, p_dur text, p_phone text, p_status text, p_clear real)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare j jsonb; h text; rid uuid;
begin
  if p_token is null or length(p_token) < 16 then raise exception '기기 표식이 잘못됐어요'; end if;
  if p_status not in ('planned','danger','done') then raise exception '상태 값이 잘못됐어요'; end if;
  h := md5(p_token);
  if p_status = 'done' then
    update public.tower3d_equip set status = 'done', updated_at = now() where token_hash = h returning id into rid;
    return jsonb_build_object('ok', true, 'id', rid);
  end if;
  j := public.oemul_span(p_lat, p_lng);
  if not coalesce((j->>'near')::boolean, false) then raise exception '송전선로 100m 안이 아니에요'; end if;
  insert into public.tower3d_equip as e (token_hash, eq, boom, lat, lng, acc, line_id, line_name, span, dist_h, clear_min, work, dur, phone, status, updated_at)
  values (h, left(coalesce(p_eq,'crane'),20), p_boom, p_lat, p_lng, p_acc, j->>'line_id', j->>'line_name',
          'No.' || (j->'a'->>'label') || '→No.' || (j->'b'->>'label'), (j->>'dist')::real, p_clear,
          left(coalesce(p_work,''),60), left(coalesce(p_dur,''),30), left(regexp_replace(coalesce(p_phone,''),'[^0-9-]','','g'),20), p_status, now())
  on conflict (token_hash) do update set
    eq = excluded.eq, boom = excluded.boom, lat = excluded.lat, lng = excluded.lng, acc = excluded.acc,
    line_id = excluded.line_id, line_name = excluded.line_name, span = excluded.span, dist_h = excluded.dist_h,
    clear_min = excluded.clear_min,
    work = case when excluded.work <> '' then excluded.work else e.work end,
    dur = case when excluded.dur <> '' then excluded.dur else e.dur end,
    phone = case when excluded.phone <> '' then excluded.phone else e.phone end,
    status = excluded.status,
    created_at = case when e.status = 'done' then now() else e.created_at end,
    ack_name = case when e.status = 'done' then '' else e.ack_name end,
    ack_at = case when e.status = 'done' then null else e.ack_at end,
    updated_at = now()
  returning id into rid;
  return jsonb_build_object('ok', true, 'id', rid, 'span', 'No.' || (j->'a'->>'label') || '→No.' || (j->'b'->>'label'), 'line_name', j->>'line_name');
end $$;
grant execute on function public.oemul_report(text, text, real, double precision, double precision, real, text, text, text, text, real) to anon, authenticated;

-- 기사 앱용: 직원이 확인했는지 보기 (내 기기 줄만)
create or replace function public.oemul_mine(p_token text)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_build_object('status', status, 'ack_name', ack_name, 'ack_at', ack_at, 'span', span, 'line_name', line_name)
                     from public.tower3d_equip where token_hash = md5(p_token)), '{}'::jsonb);
$$;
grant execute on function public.oemul_mine(text) to anon, authenticated;

-- 직원 앱용: 확인(출동) 표시
create or replace function public.oemul_ack(p_id uuid, p_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.tower3d_is_member() then raise exception '승인된 회원만 할 수 있어요'; end if;
  update public.tower3d_equip set ack_name = coalesce(p_name,''), ack_at = now() where id = p_id;
end $$;
grant execute on function public.oemul_ack(uuid, text) to authenticated;

-- 새 작업 예정이 바로 뜨도록 실시간 알림에 넣기
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'tower3d_equip') then
    execute 'alter publication supabase_realtime add table public.tower3d_equip';
  end if;
exception when undefined_object then null;
end $$;

