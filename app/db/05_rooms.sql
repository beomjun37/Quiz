-- 방(방 코드) — 여러 행사가 동시에 한잔 퀴즈를 따로 돌릴 수 있게 한다.
--
-- 방식: 방마다 Postgres 스키마(r_<코드>)를 하나 만들고, 게임 테이블(상태·참가자·문제·답안·경품…)을 똑같이 복제한다.
--   클라이언트는 요청 헤더 x-hq-room 에 방 코드를 실어 보내고, 모든 RPC 가 맨 처음 hq_enter() 를 불러
--   search_path 를 'r_<코드>, public' 으로 바꾼다. 그래서 기존 함수 본문은 그대로 두고 방마다 다른 테이블을 쓴다.
--   헤더가 없으면 지금까지처럼 public(기본 방)을 쓴다 → 기존 링크·저장 세트 그대로 동작.
-- 공용(방끼리 함께 씀): 문제 은행(hq_bank*), 저장 세트(hq_saved_sets — 덮어쓰기·삭제는 만든 방만).
--
-- ⚠️ 게임 테이블(아래 hq_room_tables)에 열을 추가하는 등 스키마를 바꾸면 마지막에 꼭 select hq_room_sync(); 를 실행한다.
--    (방 테이블은 public 과 열 순서가 같아야 한다: 함수 변수 타입은 public 테이블 기준이라서)

create table if not exists hq_rooms (
  code text primary key check (code ~ '^[A-Z0-9]{6}$'),
  name text not null default '',
  created_at timestamptz not null default now()
);
alter table hq_rooms enable row level security;   -- 정책 없음: RPC 로만 접근

alter table hq_saved_sets add column if not exists room text;   -- 저장한 방(없으면 기본 방)

-- 방마다 복제하는 게임 테이블
create or replace function hq_room_tables() returns text[] language sql immutable as $$
  select array['hq_state','hq_players','hq_questions','hq_answers','hq_bets','hq_config','hq_draw',
               'hq_audio','hq_reactions','hq_images','hq_prizes','hq_gift_img','hq_script','hq_captions']
$$;

-- 지금 요청의 방 코드(기본 방이면 null)
create or replace function hq_room() returns text language sql stable as $$
  select nullif(current_setting('hq.room', true), '')
$$;

-- 모든 RPC 맨 앞에서 부른다. SET 절이 없어야 바꾼 search_path 가 부른 함수 끝까지 유지된다.
create or replace function hq_enter() returns void language plpgsql as $$
declare c text := upper(coalesce(current_setting('request.headers', true)::json->>'x-hq-room', ''));
begin
  if c = '' then perform set_config('hq.room', '', true); return; end if;
  if c !~ '^[A-Z0-9]{6}$' or not exists (select 1 from public.hq_rooms where code = c) then raise exception 'NO_ROOM'; end if;
  perform set_config('hq.room', c, true);
  perform set_config('search_path', 'r_' || lower(c) || ', ' || current_setting('search_path'), true);
end $$;
revoke all on function hq_enter() from public, anon, authenticated;

-- 방 만들기(게임존에서 누구나). {code, name}
create or replace function hq_room_create(p_name text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare c text; sch text; t text; chars text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; tries int := 0;
begin
  if length(coalesce(p_pin, '')) not between 4 and 12 then raise exception 'BAD_PIN_FORMAT'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'BAD_NAME'; end if;
  if (select count(*) from hq_rooms where created_at > now() - interval '1 hour') >= 30 then raise exception 'TOO_MANY_ROOMS'; end if;
  if (select count(*) from hq_rooms) >= 300 then raise exception 'TOO_MANY_ROOMS'; end if;
  loop
    c := (select string_agg(substr(chars, 1 + floor(random() * length(chars))::int, 1), '') from generate_series(1, 6));
    exit when not exists (select 1 from hq_rooms where code = c);
    tries := tries + 1; if tries > 20 then raise exception 'TRY_AGAIN'; end if;
  end loop;
  sch := 'r_' || lower(c);
  insert into hq_rooms (code, name) values (c, left(trim(p_name), 30));
  execute format('create schema %I', sch);
  foreach t in array hq_room_tables() loop
    execute format('create table %I.%I (like public.%I including all)', sch, t, t);
    execute format('alter table %I.%I enable row level security', sch, t);
  end loop;
  execute format('alter table %I.hq_answers add foreign key (player_id) references %I.hq_players(id) on delete cascade', sch, sch);
  execute format('alter table %I.hq_bets add foreign key (player_id) references %I.hq_players(id) on delete cascade', sch, sch);
  execute format('alter table %I.hq_captions add foreign key (player_id) references %I.hq_players(id) on delete cascade', sch, sch);
  execute format('create trigger hq_guard_questions before insert or update or delete on %I.hq_questions for each row execute function public.hq_guard_questions()', sch);
  execute format('create trigger hq_state_phase_at before update on %I.hq_state for each row execute function public.hq_state_phase_at()', sch);
  -- 상태만 공개 읽기(실시간 알림용). 나머지는 RPC 로만
  execute format('create policy hq_state_read on %I.hq_state for select using (true)', sch);
  execute format('grant usage on schema %I to anon, authenticated', sch);
  execute format('grant select on %I.hq_state to anon, authenticated', sch);
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute format('alter publication supabase_realtime add table %I.hq_state', sch);
  end if;
  execute format('insert into %I.hq_state (id) values (1)', sch);
  execute format('update %I.hq_state set end_msg = %L where id = 1', sch, '오늘 함께해 주셔서 고맙습니다!');
  execute format('insert into %I.hq_config (id, pin_hash) values (1, crypt(%L, gen_salt(''bf'')))', sch, p_pin);
  execute format('insert into %I.hq_draw (id) values (1)', sch);
  return jsonb_build_object('code', c, 'name', left(trim(p_name), 30));
end $$;
revoke all on function hq_room_create(text, text) from public;
grant execute on function hq_room_create(text, text) to anon, authenticated;

-- 방 이름 확인(참가자 화면 위에 보여 주기·코드 입력 확인용)
create or replace function hq_room_info(p_code text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', code, 'name', name) from hq_rooms where code = upper(trim(p_code))
$$;
grant execute on function hq_room_info(text) to anon, authenticated;

-- 게임 테이블에 열이 추가되면 모든 방에도 같은 열을 붙인다(public 과 열 순서를 맞춤)
create or replace function hq_room_sync() returns int language plpgsql set search_path = public as $$
declare r record; n int := 0;
begin
  -- 새로 생긴 게임 테이블(예: hq_captions)은 이미 있는 방에도 만든다
  for r in select rm.code, t from hq_rooms rm cross join unnest(hq_room_tables()) t
            where to_regclass(format('%I.%I', 'r_' || lower(rm.code), t)) is null loop
    execute format('create table %I.%I (like public.%I including all)', 'r_' || lower(r.code), r.t, r.t);
    if r.t = 'hq_captions' then
      execute format('alter table %I.hq_captions add foreign key (player_id) references %I.hq_players(id) on delete cascade', 'r_' || lower(r.code), 'r_' || lower(r.code));
    end if;
    n := n + 1;
  end loop;
  for r in
    select rm.code, c.table_name, c.column_name, format_type(a.atttypid, a.atttypmod) typ, pg_get_expr(d.adbin, d.adrelid) def, a.attnotnull nn
      from hq_rooms rm
      cross join information_schema.columns c
      join pg_attribute a on a.attrelid = ('public.' || c.table_name)::regclass and a.attname = c.column_name
      left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
     where c.table_schema = 'public' and c.table_name = any (hq_room_tables())
       and not exists (select 1 from information_schema.columns x where x.table_schema = 'r_' || lower(rm.code) and x.table_name = c.table_name and x.column_name = c.column_name)
     order by rm.code, c.table_name, c.ordinal_position
  loop
    execute format('alter table %I.%I add column %I %s%s%s', 'r_' || lower(r.code), r.table_name, r.column_name, r.typ,
      case when r.def is not null then ' default ' || r.def else '' end, case when r.nn then ' not null' else '' end);
    n := n + 1;
  end loop;
  -- 검사 제약(예: 문제 유형 목록)이 바뀌었으면 방에도 같은 내용으로 다시 건다(방 테이블은 만들 때 복사해 둔 것이라 따로 맞춰야 한다)
  for r in
    select rm.code, cl.relname t, co.conname, pg_get_constraintdef(co.oid) def
      from hq_rooms rm
      cross join pg_constraint co join pg_class cl on cl.oid = co.conrelid join pg_namespace ns on ns.oid = cl.relnamespace
     where ns.nspname = 'public' and cl.relname = any (hq_room_tables()) and co.contype = 'c'
       and not exists (select 1 from pg_constraint c2 join pg_class cl2 on cl2.oid = c2.conrelid join pg_namespace n2 on n2.oid = cl2.relnamespace
                        where n2.nspname = 'r_' || lower(rm.code) and cl2.relname = cl.relname and c2.conname = co.conname
                          and pg_get_constraintdef(c2.oid) = pg_get_constraintdef(co.oid))
  loop
    execute format('alter table %I.%I drop constraint if exists %I', 'r_' || lower(r.code), r.t, r.conname);
    execute format('alter table %I.%I add constraint %I %s', 'r_' || lower(r.code), r.t, r.conname, r.def);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function hq_room_sync() from public, anon, authenticated;

-- 내부 함수는 클라이언트가 직접 못 부르게
revoke all on function hq_open_q() from public, anon, authenticated;
revoke all on function hq_reveal() from public, anon, authenticated;
revoke all on function hq_cap_vote() from public, anon, authenticated;
