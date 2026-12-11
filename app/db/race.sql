-- 🏁 브레인 악셀 그랑프리 — 팀 대표 3명이 4라운드 미니게임으로 서열을 가린다.
--   R1 스타트 신호(반응속도) · R2 풀악셀(연타 + 팀원 연타) · R3 눈치 숫자(심리전) · 결승 숫자야구(추리, 2배)
--   라운드 결과 때 꼴찌 팀은 1등에게 🍌 바나나(-1점)를 한 번 던질 수 있다
-- 송년회 퀴즈(hq_*)와 완전히 따로. 모든 객체에 rc_ 접두어. hq_ 는 건드리지 않는다.
-- Supabase 는 WHERE 없는 DELETE/UPDATE 를 막으므로(safeupdate) 전부 where 를 붙인다.
-- SQL Editor 에서 통째로 실행(재실행 안전. 인증번호는 처음 한 번만 만든다).
create extension if not exists pgcrypto;

-- 예전 퀴즈 레이스 함수 정리(테이블 rc_questions 는 남겨도 무해)
drop function if exists rc_answer(uuid, int);
drop function if exists rc_boost(uuid);
drop function if exists rc_score(int);
drop function if exists rc_rank_now();
drop function if exists rc_totals();
drop function if exists rc_boost_state(int);
drop function if exists rc_zone(uuid, int);
drop function if exists rc_view(uuid, bigint);
drop function if exists rc_view(uuid, bigint, bigint);
drop function if exists rc_run(uuid, int, int, boolean);
drop function if exists rc_pick(uuid, text);

-- ── 테이블 ──────────────────────────────────────────────
create table if not exists rc_state (
  id int primary key default 1 check (id = 1),
  phase text not null default 'lobby',
  phase_at timestamptz not null default now(),
  ranks int[] not null default '{}',
  cook_order int[] not null default '{}',
  updated_at timestamptz not null default now()
);
insert into rc_state (id) values (1) on conflict do nothing;
-- phase: lobby | intro | play | result | podium | pick | end
alter table rc_state add column if not exists stage text;            -- r1 | r2 | r3 | fin
alter table rc_state add column if not exists attempt int not null default 0;   -- r1 출발 n번째, r3 랩 n번째
alter table rc_state add column if not exists lights_at timestamptz; -- r1: 첫 빨간불
alter table rc_state add column if not exists go_at timestamptz;     -- 출발(불 꺼짐·GO·스톱워치 시작)
alter table rc_state add column if not exists end_at timestamptz;    -- 이 시각 이후엔 기록을 안 받는다
alter table rc_state add column if not exists zones int[] not null default '{}';  -- r3: 칸별 점수(이번 랩)
alter table rc_state add column if not exists seed int not null default 0;         -- fin: 지시 순서(모든 폰이 같은 순서)

create table if not exists rc_config (
  id int primary key default 1 check (id = 1),
  pin_hash text not null,
  codes jsonb not null default '{}',
  fails int not null default 0,
  locked_until timestamptz
);
insert into rc_config (id, pin_hash, codes) values (1, crypt('1234', gen_salt('bf')),
  jsonb_build_object('1', lpad((floor(random() * 9000) + 1000)::int::text, 4, '0'),
                     '2', lpad((floor(random() * 9000) + 1000)::int::text, 4, '0'),
                     '3', lpad((floor(random() * 9000) + 1000)::int::text, 4, '0')))
on conflict do nothing;

create table if not exists rc_racers (
  team int primary key check (team between 1 and 3),
  token uuid not null default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 10),
  avatar text not null,
  color text,
  joined_at timestamptz not null default now()
);
alter table rc_racers add column if not exists slot int;   -- 요리 대결 차례(1·2·3번째)

create table if not exists rc_fans (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 10),
  team int not null check (team between 1 and 3),
  boosted boolean not null default false,
  last_cheer timestamptz,
  created_at timestamptz not null default now()
);

-- 라운드 기록: r1 = 반응 ms(attempt 1~3), r2 = 대표 연타 수, r3 = 고른 칸(attempt = 랩), fin = 멈춘 ms
create table if not exists rc_runs (
  team int not null,
  stage text not null,
  attempt int not null,
  val int,
  foul boolean not null default false,         -- r1 부정출발
  pts int,                                     -- r3 랩 점수(랩이 끝날 때)
  at timestamptz not null default now(),
  primary key (team, stage, attempt)
);
-- r2 참관 팀원 연타
create table if not exists rc_taps (
  fan uuid primary key references rc_fans(id) on delete cascade,
  team int not null,
  n int not null default 0
);
-- 라운드 결과: score(라운드 기록) → place(순위) → pts(포인트)
create table if not exists rc_points (
  team int not null,
  stage text not null,
  score int not null,
  place int not null,
  pts int not null,
  primary key (team, stage)
);

create table if not exists rc_cheers (
  id bigserial primary key,
  team int not null,
  emoji text not null,
  at timestamptz not null default now()
);

-- 응원단 채팅(빔에 탄막처럼 흘러간다)
create table if not exists rc_chat (
  id bigserial primary key,
  team int not null,
  name text not null,
  body text not null check (char_length(body) between 1 and 30),
  at timestamptz not null default now()
);
alter table rc_chat enable row level security;
-- 🍌 꼴찌 역전 아이템: 라운드마다 한 번, 꼴찌 팀이 1등에게 던진다(-1점)
create table if not exists rc_bananas (
  stage text primary key,
  from_team int not null,
  to_team int not null,
  by_name text not null,
  at timestamptz not null default now()
);
alter table rc_bananas enable row level security;

-- ⚾ 결승 숫자야구: 모든 대표가 같은 비밀 숫자(서버에만 있음)를 맞힌다
alter table rc_config add column if not exists bb_secret text;
create table if not exists rc_guesses (
  team int not null,
  n int not null,                              -- 몇 번째 추측
  guess text not null,
  s int not null,
  b int not null,
  at timestamptz not null default now(),
  primary key (team, n)
);
alter table rc_guesses enable row level security;

-- 🎯 R3 눈치 숫자: 응원단 텔레파시(우리 대표가 낼 숫자 맞히기)
create table if not exists rc_tele (
  fan uuid not null references rc_fans(id) on delete cascade,
  attempt int not null,
  n int not null check (n between 1 and 5),
  primary key (fan, attempt)
);
alter table rc_tele enable row level security;
-- 🔮 응원단 우승 예측: 라운드 소개 때 '이번 라운드 1등'을 찍는다. 맞히면 +1(결승 +2)
create table if not exists rc_preds (
  fan uuid not null references rc_fans(id) on delete cascade,
  stage text not null,
  team int not null check (team between 1 and 3),
  primary key (fan, stage)
);
alter table rc_preds enable row level security;
alter table rc_fans add column if not exists last_chat timestamptz;
alter table rc_state add column if not exists chat_on boolean not null default true;

alter table rc_state enable row level security;
alter table rc_config enable row level security;
alter table rc_racers enable row level security;
alter table rc_fans enable row level security;
alter table rc_runs enable row level security;
alter table rc_taps enable row level security;
alter table rc_points enable row level security;
alter table rc_cheers enable row level security;
drop policy if exists rc_state_read on rc_state;
create policy rc_state_read on rc_state for select using (true);

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'rc_state') then
    execute 'alter publication supabase_realtime add table rc_state';
  end if;
end $$;

-- ── 내부 함수 ────────────────────────────────────────────
create or replace function rc_stage_next(p text)
returns text language sql immutable as $$
  select case p when 'r1' then 'r2' when 'r2' then 'r3' when 'r3' then 'fin' end
$$;
create or replace function rc_stage_prev(p text)
returns text language sql immutable as $$
  select case p when 'r2' then 'r1' when 'r3' then 'r2' when 'fin' then 'r3' end
$$;

-- 한 시도(출발·랩·피트스톱)를 연다: 시각을 서버에서 정한다
create or replace function rc_open(p_stage text, p_attempt int)
returns void language plpgsql set search_path = public as $$
declare l timestamptz; g timestamptz; z int[];
begin
  delete from rc_runs where stage = p_stage and attempt = p_attempt;
  if p_stage = 'r1' then
    l := now() + interval '3 seconds';                                  -- 준비 3초 → 빨간불 5개(1초 간격)
    g := l + interval '4 seconds' + (0.6 + random() * 2.2) * interval '1 second';   -- 다 켜진 뒤 0.6~2.8초 사이 랜덤 소등
    update rc_state set lights_at = l, go_at = g, end_at = g + interval '3 seconds' where id = 1;
  elsif p_stage = 'r2' then
    delete from rc_taps where true;
    update rc_state set lights_at = null, go_at = now() + interval '4 seconds', end_at = now() + interval '14 seconds' where id = 1;
  elsif p_stage = 'r3' then
    delete from rc_tele where attempt = p_attempt;                      -- 눈치 숫자: 20초 동안 몰래 고르기
    update rc_state set lights_at = null, go_at = now() + interval '3 seconds', end_at = now() + interval '23 seconds' where id = 1;
  else                                                                  -- 숫자야구: 1~9 중 서로 다른 3자리, 제한 3분
    delete from rc_guesses where true;
    update rc_config set bb_secret = (select string_agg(d::text, '') from (select d from generate_series(1, 9) d order by random() limit 3) z) where id = 1;
    update rc_state set lights_at = null, go_at = now() + interval '4 seconds', end_at = now() + interval '184 seconds' where id = 1;
  end if;
  update rc_state set phase = 'play', stage = p_stage, attempt = p_attempt, phase_at = now(), updated_at = now() where id = 1;
end $$;

-- r3 판 채점(눈치 숫자): 남과 안 겹친 숫자 중 가장 큰 숫자를 낸 대표만 그 숫자만큼 점수
create or replace function rc_lap_score(p_attempt int, p_zones int[])
returns void language sql set search_path = public as $$
  with u as (select val from rc_runs where stage = 'r3' and attempt = p_attempt and val is not null group by val having count(*) = 1)
  update rc_runs r set pts = case when r.val = (select max(val) from u) then r.val else 0 end
  where r.stage = 'r3' and r.attempt = p_attempt
$$;

-- 종합 점수 = 라운드 포인트 합 - 맞은 바나나 수
create or replace function rc_total(p_team int)
returns int language sql stable set search_path = public as $$
  select (select coalesce(sum(pts), 0) from rc_points where team = p_team)::int - (select count(*) from rc_bananas where to_team = p_team)::int
$$;

-- 응원단 예측 점수(맞힌 라운드 수, 결승 2배)
create or replace function rc_pred_pts(p_fan uuid)
returns int language sql stable set search_path = public as $$
  select coalesce(sum(case when p.stage = 'fin' then 2 else 1 end), 0)::int from rc_preds p
  where p.fan = p_fan and exists (select 1 from rc_points x where x.stage = p.stage and x.team = p.team and x.place = 1)
$$;

-- 풀악셀 응원 보너스: 팀 응원단 연타 상위 3명 평균의 절반(인원수와 상관없고, 대충 누른 사람은 빠진다). 아무도 안 눌렀으면 null
create or replace function rc_fan_bonus(p_team int)
returns int language sql stable set search_path = public as $$
  select round(0.5 * avg(n))::int from (select n from rc_taps where team = p_team and n > 0 order by n desc limit 3) z
$$;

-- 라운드 정산: 기록 → 순위(동점은 같은 순위) → 포인트(1등 3·2등 2·3등 1, 결승 2배)
create or replace function rc_settle(p_stage text)
returns void language plpgsql set search_path = public as $$
begin
  delete from rc_points where stage = p_stage;
  with fb as (
    select g.team, rc_fan_bonus(g.team) b from generate_series(1, 3) g(team) where rc_fan_bonus(g.team) is not null
  ), base as (
    select r.team,
      case p_stage
        when 'r1' then (select coalesce(sum(case when x.foul then 1000 else least(coalesce(x.val, 1000), 1000) end), 0)
                         + (3 - (select count(*) from rc_runs y where y.team = r.team and y.stage = 'r1')) * 1000
                        from rc_runs x where x.team = r.team and x.stage = 'r1')
        when 'r2' then coalesce((select val from rc_runs x where x.team = r.team and x.stage = 'r2' and x.attempt = 1), 0)
                       -- 응원 보너스. 응원단이 없거나 아무도 안 누른 팀은 응원단 있는 팀 중 가장 낮은 보너스(0점 손해 방지)
                       + coalesce((select b from fb where fb.team = r.team), (select min(b) from fb), 0)
        when 'r3' then coalesce((select sum(pts) from rc_runs x where x.team = r.team and x.stage = 'r3'), 0)
        -- 숫자야구: 맞힌 팀 = 1000000 - 횟수 × 10000 - 걸린 초(적은 횟수 → 빠른 순)
        --          못 맞힌 팀 = 가장 가까웠던 추측 (S+B) × 10 + S (0~32)
        else coalesce((select 1000000 - val * 10000 - least(coalesce(pts, 0) / 1000, 9999) from rc_runs x where x.team = r.team and x.stage = 'fin' and x.attempt = 1 and not x.foul),
                      (select max((g.s + g.b) * 10 + g.s) from rc_guesses g where g.team = r.team), 0)
      end::int as score
    from rc_racers r
  ), ranked as (
    select team, score,
      rank() over (order by case when p_stage = 'r1' then score else -score end) as place
    from base
  )
  insert into rc_points (team, stage, score, place, pts)
  select team, p_stage, score, place, greatest(0, 4 - place) * case when p_stage = 'fin' then 2 else 1 end from ranked;
end $$;

-- 종합 순위: 종합 점수(바나나 반영) → 결승 기록 → 팀 번호
create or replace function rc_standings()
returns int[] language sql stable set search_path = public as $$
  select coalesce(array_agg(r.team order by
      rc_total(r.team) desc,
      (select score from rc_points p where p.team = r.team and p.stage = 'fin') desc nulls last,
      r.team), '{}')
  from rc_racers r
$$;

-- ── 참가자 RPC ──────────────────────────────────────────
create or replace function rc_join_racer(p_code text, p_name text, p_avatar text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t int; tok uuid; nm text := btrim(coalesce(p_name, ''));
begin
  select k::int into t from rc_config c, jsonb_each_text(c.codes) e(k, v) where c.id = 1 and v = btrim(coalesce(p_code, '')) limit 1;
  if t is null then return jsonb_build_object('ok', false, 'error', 'BAD_CODE'); end if;
  if p_name is null and p_avatar is null then
    return jsonb_build_object('ok', true, 'team', t,
      'taken', (select coalesce(jsonb_agg(avatar), '[]') from rc_racers where team <> t));
  end if;
  if char_length(nm) not between 1 and 10 then raise exception 'BAD_NAME'; end if;
  if p_avatar is null or char_length(p_avatar) > 16 then raise exception 'BAD_AVATAR'; end if;
  if exists (select 1 from rc_racers where team <> t and avatar = p_avatar) then raise exception 'AVATAR_TAKEN'; end if;
  insert into rc_racers (team, name, avatar) values (t, nm, p_avatar)
  on conflict (team) do update set name = excluded.name, avatar = excluded.avatar, token = gen_random_uuid()
  returning token into tok;
  update rc_state set updated_at = now() where id = 1;
  return jsonb_build_object('ok', true, 'team', t, 'token', tok);
end $$;

create or replace function rc_join_fan(p_name text, p_team int, p_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare fid uuid; nm text := btrim(coalesce(p_name, ''));
begin
  if char_length(nm) not between 1 and 10 then raise exception 'BAD_NAME'; end if;
  if p_team not between 1 and 3 then raise exception 'BAD_TEAM'; end if;
  if (select count(*) from rc_fans) >= 200 and p_id is null then raise exception 'FULL'; end if;
  -- 같은 폰에서 다시 들어오면(이름·팀 바꾸기) 예전 기록을 고쳐 쓴다(새로 쌓이지 않게)
  if p_id is not null then
    update rc_fans set name = nm, team = p_team where id = p_id returning id into fid;
    if fid is not null then update rc_taps set team = p_team where fan = fid and team <> p_team; end if;
  end if;
  if fid is null then insert into rc_fans (name, team) values (nm, p_team) returning id into fid; end if;
  return jsonb_build_object('ok', true, 'id', fid);
end $$;

-- r1 반응속도·fin 피트스톱 기록. 시간은 폰이 직접 잰다(통신 지연과 무관하게 공정하도록).
-- r1: p_val = 반응 ms / fin: p_val = 살아남은 랩 수, p_extra = 반응 시간 합(동점 처리)
create or replace function rc_run(p_token uuid, p_attempt int, p_val int, p_foul boolean default false, p_extra int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int;
begin
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select * into s from rc_state where id = 1;
  if s.phase <> 'play' or s.stage not in ('r1', 'fin') or s.attempt <> p_attempt then raise exception 'CLOSED'; end if;
  if clock_timestamp() > s.end_at + interval '2 seconds' then raise exception 'TOO_LATE'; end if;
  if s.stage = 'fin' and p_val not between 0 and 40 then raise exception 'BAD_VAL'; end if;
  insert into rc_runs (team, stage, attempt, val, foul, pts)
  values (t, s.stage, p_attempt, case when p_foul then null else greatest(0, least(p_val, 99999)) end, coalesce(p_foul, false),
          case when s.stage = 'fin' then greatest(0, least(coalesce(p_extra, 99999), 99999)) end)
  on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- r2 연타: 지금까지 누른 총합을 보낸다(재전송에 안전). 1초에 16번이 넘는 건 잘라낸다.
create or replace function rc_tap(p_me uuid, p_n int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; cap int;
begin
  select * into s from rc_state where id = 1;
  if s.phase <> 'play' or s.stage <> 'r2' then raise exception 'CLOSED'; end if;
  if clock_timestamp() > s.end_at + interval '3 seconds' then raise exception 'TOO_LATE'; end if;
  cap := greatest(0, ceil(extract(epoch from (least(clock_timestamp(), s.end_at) - s.go_at)) * 16) + 8)::int;
  select team into t from rc_racers where token = p_me;
  if t is not null then
    insert into rc_runs (team, stage, attempt, val) values (t, 'r2', 1, least(p_n, cap))
    on conflict (team, stage, attempt) do update set val = greatest(rc_runs.val, excluded.val), at = now();
    return jsonb_build_object('ok', true);
  end if;
  select team into t from rc_fans where id = p_me;
  if t is null then raise exception 'NOT_FAN'; end if;
  insert into rc_taps (fan, team, n) values (p_me, t, least(p_n, cap))
  on conflict (fan) do update set n = greatest(rc_taps.n, excluded.n);
  return jsonb_build_object('ok', true);
end $$;

-- r3 눈치 존: 지금 서 있는 칸(null = 가운데 피트, 점수 없음)
-- 🎯 눈치 숫자: 1~5 중 하나를 몰래 고른다(끝나기 전엔 바꿀 수 있음). 셋 다 고르면 3초 뒤 공개
create or replace function rc_num(p_token uuid, p_n int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int;
begin
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select * into s from rc_state where id = 1 for update;
  if s.phase <> 'play' or s.stage <> 'r3' then raise exception 'CLOSED'; end if;
  if clock_timestamp() < s.go_at then raise exception 'NOT_YET'; end if;
  if clock_timestamp() > s.end_at then raise exception 'TOO_LATE'; end if;
  if p_n is null or p_n not between 1 and 5 then raise exception 'BAD_VAL'; end if;
  insert into rc_runs (team, stage, attempt, val) values (t, 'r3', s.attempt, p_n)
  on conflict (team, stage, attempt) do update set val = excluded.val, at = now();
  if not exists (select 1 from rc_racers r where not exists (select 1 from rc_runs x where x.team = r.team and x.stage = 'r3' and x.attempt = s.attempt)) then
    update rc_state set end_at = least(end_at, clock_timestamp() + interval '3 seconds'), updated_at = now() where id = 1;
  else
    update rc_state set updated_at = now() where id = 1;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- 🤝 응원단 텔레파시: 우리 대표가 낼 숫자를 같이 찍는다
create or replace function rc_tele(p_fan uuid, p_n int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state;
begin
  if not exists (select 1 from rc_fans where id = p_fan) then raise exception 'NOT_FAN'; end if;
  select * into s from rc_state where id = 1;
  if s.phase <> 'play' or s.stage <> 'r3' or clock_timestamp() > s.end_at then raise exception 'CLOSED'; end if;
  if p_n is null or p_n not between 1 and 5 then raise exception 'BAD_VAL'; end if;
  insert into rc_tele (fan, attempt, n) values (p_fan, s.attempt, p_n)
  on conflict (fan, attempt) do update set n = excluded.n;
  return jsonb_build_object('ok', true);
end $$;

create or replace function rc_cheer(p_fan uuid, p_emoji text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t int;
begin
  if p_emoji not in ('👏', '🔥', '🚀', '💪', '😂', '❤️') then raise exception 'BAD_EMOJI'; end if;
  update rc_fans set last_cheer = now()
  where id = p_fan and (last_cheer is null or last_cheer < now() - interval '900 milliseconds')
  returning team into t;
  if t is null then return jsonb_build_object('ok', true, 'skipped', true); end if;
  insert into rc_cheers (team, emoji) values (t, p_emoji);
  return jsonb_build_object('ok', true);
end $$;

-- 채팅: 30자까지, 2초에 한 번. 진행자가 끌 수 있다
create or replace function rc_say(p_fan uuid, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare f rc_fans; b text := btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'));
begin
  if not (select chat_on from rc_state where id = 1) then raise exception 'CHAT_OFF'; end if;
  if char_length(b) not between 1 and 30 then raise exception 'BAD_TEXT'; end if;
  update rc_fans set last_chat = now()
  where id = p_fan and (last_chat is null or last_chat < now() - interval '2 seconds')
  returning * into f;
  if f.id is null then
    if not exists (select 1 from rc_fans where id = p_fan) then raise exception 'NOT_FAN'; end if;
    raise exception 'TOO_FAST';
  end if;
  insert into rc_chat (team, name, body) values (f.team, f.name, b);
  return jsonb_build_object('ok', true);
end $$;

-- 🍌 바나나: 라운드 결과 화면에서 꼴찌 팀(드라이버·응원단 누구나)이 1등에게 한 번
create or replace function rc_banana(p_me uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; nm text; rk int[];
begin
  select * into s from rc_state where id = 1 for update;     -- 동시에 눌러도 한 번만
  if s.phase <> 'result' or s.stage not in ('r1', 'r2', 'r3') then raise exception 'CLOSED'; end if;
  if exists (select 1 from rc_bananas where stage = s.stage) then raise exception 'ALREADY'; end if;
  select team, name into t, nm from rc_racers where token = p_me;
  if t is null then select team, name into t, nm from rc_fans where id = p_me; end if;
  if t is null then raise exception 'NOT_FAN'; end if;
  rk := rc_standings();
  if array_length(rk, 1) < 2 or t <> rk[array_length(rk, 1)] then raise exception 'NOT_LAST'; end if;
  if rc_total(rk[1]) <= rc_total(t) then raise exception 'NO_TARGET'; end if;
  insert into rc_bananas (stage, from_team, to_team, by_name) values (s.stage, t, rk[1], nm);
  update rc_state set updated_at = now() where id = 1;
  return jsonb_build_object('ok', true, 'to', rk[1]);
end $$;

-- 🔮 예측: 라운드 소개 화면에서만(경기가 시작되면 잠김)
create or replace function rc_predict(p_fan uuid, p_team int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state;
begin
  select * into s from rc_state where id = 1;
  if s.phase <> 'intro' then raise exception 'CLOSED'; end if;
  if not exists (select 1 from rc_fans where id = p_fan) then raise exception 'NOT_FAN'; end if;
  if not exists (select 1 from rc_racers where team = p_team) then raise exception 'BAD_TEAM'; end if;
  insert into rc_preds (fan, stage, team) values (p_fan, s.stage, p_team)
  on conflict (fan, stage) do update set team = excluded.team;
  return jsonb_build_object('ok', true);
end $$;

-- 혜택 고르기: 순위대로(1등 → 2등) 자기 차례에 드레스 코드 색 + 요리 차례(1·2·3번째)를 함께 고른다.
-- 마지막 사람은 남은 색·남은 차례로 자동. 다 정해지면 요리 순서(cook_order)를 만든다.
create or replace function rc_pick(p_token uuid, p_color text, p_slot int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; turn int; n int;
begin
  select * into s from rc_state where id = 1 for update;
  if s.phase <> 'pick' then raise exception 'CLOSED'; end if;
  if p_color not in ('yellow', 'red', 'green') then raise exception 'BAD_COLOR'; end if;
  if p_slot is null or p_slot not between 1 and 3 then raise exception 'BAD_SLOT'; end if;
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select r into turn from unnest(s.ranks) with ordinality u(r, o)
    where exists (select 1 from rc_racers x where x.team = r and x.color is null) order by o limit 1;
  if turn is distinct from t then raise exception 'NOT_YOUR_TURN'; end if;
  if exists (select 1 from rc_racers where color = p_color) then raise exception 'COLOR_TAKEN'; end if;
  if exists (select 1 from rc_racers where slot = p_slot) then raise exception 'SLOT_TAKEN'; end if;
  update rc_racers set color = p_color, slot = p_slot where team = t;
  -- 한 명만 남으면 남은 색·남은 차례로
  n := (select count(*) from rc_racers);
  if (select count(*) from rc_racers where color is not null) = n - 1 then
    update rc_racers set
      color = (select c from unnest(array['yellow', 'red', 'green']) c where c not in (select color from rc_racers where color is not null) limit 1),
      slot = (select x from generate_series(1, 3) x where x not in (select slot from rc_racers where slot is not null) order by x limit 1)
    where color is null;
  end if;
  if not exists (select 1 from rc_racers where slot is null) then
    update rc_state set cook_order = (select array_agg(team order by slot) from rc_racers) where id = 1;
  end if;
  update rc_state set updated_at = now() where id = 1;
  return jsonb_build_object('ok', true);
end $$;

create or replace function rc_order(p_token uuid, p_order int[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int;
begin
  select * into s from rc_state where id = 1 for update;
  if s.phase not in ('pick', 'end') then raise exception 'CLOSED'; end if;
  select team into t from rc_racers where token = p_token;
  if t is null or t <> s.ranks[1] then raise exception 'NOT_WINNER'; end if;
  if p_order is null or array_length(p_order, 1) <> 3 or (select array_agg(x order by x) from unnest(p_order) x) <> array[1, 2, 3] then
    raise exception 'BAD_ORDER';
  end if;
  update rc_state set cook_order = p_order, updated_at = now() where id = 1;
  return jsonb_build_object('ok', true);
end $$;

-- ⚾ 숫자야구 추측: 서버가 S·B 를 계산한다. 맞히면(3S) 기록, 10번 다 쓰면 실패. 모두 끝나면 바로 종료
create or replace function rc_guess(p_token uuid, p_guess text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; sec text; k int; st int := 0; bl int := 0; i int;
begin
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select * into s from rc_state where id = 1 for update;              -- 추측은 한 번에 하나씩(마지막 대표가 끝나면 확실히 종료)
  if s.phase <> 'play' or s.stage <> 'fin' then raise exception 'CLOSED'; end if;
  if clock_timestamp() < s.go_at then raise exception 'NOT_YET'; end if;
  if clock_timestamp() > s.end_at + interval '1 second' then raise exception 'TOO_LATE'; end if;
  if coalesce(p_guess, '') !~ '^[1-9]{3}$' or substr(p_guess, 1, 1) = substr(p_guess, 2, 1) or substr(p_guess, 1, 1) = substr(p_guess, 3, 1) or substr(p_guess, 2, 1) = substr(p_guess, 3, 1) then
    raise exception 'BAD_GUESS';
  end if;
  if exists (select 1 from rc_runs where team = t and stage = 'fin' and attempt = 1) then raise exception 'ALREADY'; end if;
  select count(*) into k from rc_guesses where team = t;
  if k >= 10 then raise exception 'ALREADY'; end if;
  if exists (select 1 from rc_guesses where team = t and guess = p_guess) then raise exception 'SAME_GUESS'; end if;
  select bb_secret into sec from rc_config where id = 1;
  for i in 1..3 loop
    if substr(p_guess, i, 1) = substr(sec, i, 1) then st := st + 1;
    elsif position(substr(p_guess, i, 1) in sec) > 0 then bl := bl + 1; end if;
  end loop;
  k := k + 1;
  insert into rc_guesses (team, n, guess, s, b) values (t, k, p_guess, st, bl);
  if st = 3 then
    insert into rc_runs (team, stage, attempt, val, pts) values (t, 'fin', 1, k, (extract(epoch from clock_timestamp() - s.go_at) * 1000)::int);
  elsif k >= 10 then
    insert into rc_runs (team, stage, attempt, val, foul) values (t, 'fin', 1, k, true);
  end if;
  -- 모든 대표가 끝났으면 타이머를 바로 끝낸다
  if not exists (select 1 from rc_racers r where not exists (select 1 from rc_runs x where x.team = r.team and x.stage = 'fin' and x.attempt = 1)) then
    update rc_state set end_at = least(end_at, clock_timestamp()), updated_at = now() where id = 1;
  else
    update rc_state set updated_at = now() where id = 1;
  end if;
  return jsonb_build_object('ok', true, 'n', k, 's', st, 'b', bl, 'solved', st = 3);
end $$;

-- ── 화면 데이터 ─────────────────────────────────────────
create or replace function rc_view(p_me uuid default null, p_cheers bigint default null, p_chat bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s rc_state; me jsonb := null; rk int[]; myteam int; reveal boolean;
begin
  select * into s from rc_state where id = 1;
  reveal := s.end_at is null or clock_timestamp() >= s.end_at;
  if p_me is not null then select team into myteam from rc_racers where token = p_me; end if;
  rk := case when s.phase = 'result' then rc_standings() end;
  if p_me is not null then
    select jsonb_build_object('role', 'racer', 'team', team, 'name', name, 'avatar', avatar) into me from rc_racers r where token = p_me;
    if me is null then
      select jsonb_build_object('role', 'fan', 'team', f.team, 'name', f.name, 'taps', coalesce(t.n, 0),
          'pred', (select team from rc_preds where fan = f.id and stage = s.stage), 'pred_pts', rc_pred_pts(f.id),
          'tele', case when s.stage = 'r3' and s.phase = 'play' then (select n from rc_tele where fan = f.id and attempt = s.attempt) end)
        into me from rc_fans f left join rc_taps t on t.fan = f.id where f.id = p_me;
    end if;
  end if;
  return jsonb_build_object(
    'server_now', now(),
    'phase', s.phase, 'stage', s.stage, 'attempt', s.attempt, 'phase_at', s.phase_at,
    'lights_at', s.lights_at, 'go_at', s.go_at, 'end_at', s.end_at, 'zones', s.zones, 'seed', s.seed,
    -- 🍌 이번 라운드 바나나(던졌으면 누가 누구에게), 아직이면 던질 수 있는 팀
    'banana', (select jsonb_build_object('from', from_team, 'to', to_team, 'name', by_name, 'at', at) from rc_bananas where stage = s.stage),
    'banana_from', case when s.phase = 'result' and s.stage in ('r1', 'r2', 'r3') and array_length(rk, 1) >= 2
        and not exists (select 1 from rc_bananas where stage = s.stage) and rc_total(rk[1]) > rc_total(rk[array_length(rk, 1)])
        then rk[array_length(rk, 1)] end,
    'banana_to', case when s.phase = 'result' then rk[1] end,
    -- 🔮 이번 라운드 응원단 예측(팀별 인원), 예측왕(결과·시상 때 상위 3명)
    'preds', case when s.stage is not null then (select coalesce(jsonb_object_agg(team, n), '{}') from (select team, count(*) n from rc_preds where stage = s.stage group by team) z) end,
    'pred_top', case when s.phase in ('result', 'podium', 'pick', 'end') then (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'team', team, 'pts', pts) order by pts desc, name), '[]')
        from (select f.name, f.team, rc_pred_pts(f.id) pts from rc_fans f where exists (select 1 from rc_preds p where p.fan = f.id) order by 3 desc, 1 limit 3) z where pts > 0) end,
    -- 풀악셀 응원 MVP(결과 때)
    'mvp', case when s.stage = 'r2' and s.phase = 'result' then (select jsonb_build_object('name', f.name, 'team', f.team, 'n', t.n)
        from rc_taps t join rc_fans f on f.id = t.fan where t.n > 0 order by t.n desc limit 1) end,
    'ranks', s.ranks, 'cook_order', s.cook_order, 'me', me,
    'bb_secret', case when s.stage = 'fin' and s.phase in ('result', 'podium', 'pick', 'end') then (select bb_secret from rc_config where id = 1) end,
    'teams', (select jsonb_agg(jsonb_build_object(
        'team', g.team, 'name', r.name, 'avatar', r.avatar, 'color', r.color, 'slot', r.slot,
        'fans', (select count(*) from rc_fans f where f.team = g.team),
        'total', rc_total(g.team),
        'bananas', (select count(*) from rc_bananas b where b.to_team = g.team),
        'points', (select coalesce(jsonb_object_agg(stage, jsonb_build_object('score', score, 'place', place, 'pts', pts)), '{}') from rc_points p where p.team = g.team),
        'runs', (select coalesce(jsonb_agg(jsonb_build_object('a', attempt, 'done', true, 'foul', foul, 'pts', pts,
                   -- 눈치 숫자: 공개 전에는 남의 숫자를 가린다
                   'val', case when s.stage = 'r3' and s.phase = 'play' and x.attempt = s.attempt and not reveal and g.team is distinct from myteam then null else val end) order by attempt), '[]')
                 from rc_runs x where x.team = g.team and x.stage = s.stage),
        'tele', case when s.stage = 'r3' and s.phase = 'play' then jsonb_build_object(
            'n', (select count(*) from rc_tele e join rc_fans f on f.id = e.fan where f.team = g.team and e.attempt = s.attempt),
            'hit', case when reveal then (select count(*) from rc_tele e join rc_fans f on f.id = e.fan join rc_runs x on x.team = f.team and x.stage = 'r3' and x.attempt = e.attempt
                     where f.team = g.team and e.attempt = s.attempt and x.val = e.n) end) end,
        'fan_taps', case when s.stage = 'r2' then (select coalesce(sum(n), 0) from rc_taps t where t.team = g.team) end,
        'fan_active', case when s.stage = 'r2' then (select count(*) from rc_taps t where t.team = g.team and n > 0) end,
        'fan_bonus', case when s.stage = 'r2' then rc_fan_bonus(g.team) end,
        -- ⚾ 숫자야구 추측 기록: 경기 중에는 내 팀 숫자만 보이고, 다른 팀은 힌트(S·B)만
        'bb', case when s.stage = 'fin' and s.phase <> 'intro' then (select coalesce(jsonb_agg(jsonb_build_object('n', n, 's', x.s, 'b', x.b,
            'g', case when s.phase <> 'play' or g.team = myteam then guess end) order by n), '[]') from rc_guesses x where x.team = g.team) end
      ) order by g.team)
      from generate_series(1, 3) g(team) left join rc_racers r on r.team = g.team),
    'fan_names', case when s.phase = 'lobby' then (select coalesce(jsonb_agg(jsonb_build_object('team', team, 'name', name) order by created_at), '[]') from rc_fans) end,
    'cheers', case when p_cheers is not null then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'team', team, 'emoji', emoji) order by id), '[]')
      from (select * from rc_cheers where id > p_cheers order by id desc limit 40) c) end,
    'cheer_last', case when p_cheers is not null then (select coalesce(max(id), 0) from rc_cheers) end,
    'chat_on', s.chat_on,
    -- 빔: 새 채팅(커서 이후). 응원단 폰: 최근 6개
    'chats', case when p_chat is not null then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'team', team, 'name', name, 'body', body) order by id), '[]')
      from (select * from rc_chat where id > p_chat order by id desc limit 30) c) end,
    'chat_last', case when p_chat is not null then (select coalesce(max(id), 0) from rc_chat) end,
    'chat_recent', case when me->>'role' = 'fan' then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'team', team, 'name', name, 'body', body) order by id), '[]')
      from (select * from rc_chat order by id desc limit 6) c) end
  );
end $$;

-- ── 진행자 ──────────────────────────────────────────────
-- 진행: lobby → [intro → play(시도 1..n) → result] × r1·r2·r3·fin → podium → pick → end
create or replace function rc_admin(p_pin text, p_action text, p_arg jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare s rc_state; c jsonb; laps int;
begin
  if exists (select 1 from rc_config where id = 1 and locked_until > now()) then raise exception 'PIN_LOCKED'; end if;
  if not exists (select 1 from rc_config where id = 1 and pin_hash = crypt(p_pin, pin_hash)) then
    update rc_config set
      locked_until = case when fails + 1 >= 10 then now() + interval '5 minutes' end,
      fails = case when fails + 1 >= 10 then 0 else fails + 1 end where id = 1;
    return jsonb_build_object('ok', false, 'error', 'BAD_PIN');
  end if;
  update rc_config set fails = 0 where id = 1 and fails > 0;
  select * into s from rc_state where id = 1 for update;
  laps := case s.stage when 'r1' then 3 when 'r3' then 3 else 1 end;

  if p_action = 'info' then
    return jsonb_build_object('ok', true, 'codes', (select codes from rc_config where id = 1),
      'fin', (select coalesce(jsonb_agg(jsonb_build_object('team', team, 'val', val, 'ms', pts)), '[]') from rc_runs where stage = 'fin'),
      'fans', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'team', team) order by team, created_at), '[]') from rc_fans),
      -- ⚾ 진행자만: 숫자야구 정답과 팀별 추측(숫자 포함)
      'secret', case when s.stage = 'fin' and s.phase <> 'intro' then (select bb_secret from rc_config where id = 1) end,
      'guesses', case when s.stage = 'fin' then (select coalesce(jsonb_object_agg(z.team, z.l), '{}') from (select x.team, jsonb_agg(x.guess || ' ' || x.s || 'S' || x.b || 'B' order by x.n) l from rc_guesses x group by x.team) z) end);

  elsif p_action in ('next', 'prev') then
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or coalesce(p_arg->>'from_stage', '') <> coalesce(s.stage, '') or (p_arg->>'from_attempt')::int <> s.attempt) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    if p_action = 'next' then
      if s.phase = 'lobby' then
        delete from rc_runs where true; delete from rc_guesses where true; delete from rc_tele where true; delete from rc_points where true; delete from rc_taps where true; delete from rc_bananas where true; delete from rc_preds where true;
        update rc_state set phase = 'intro', stage = 'r1', attempt = 0, phase_at = now(), updated_at = now() where id = 1;
      elsif s.phase = 'intro' then perform rc_open(s.stage, 1);
      elsif s.phase = 'play' then
        if s.stage = 'r3' then perform rc_lap_score(s.attempt, s.zones); end if;
        if s.attempt < laps then perform rc_open(s.stage, s.attempt + 1);
        else perform rc_settle(s.stage); update rc_state set phase = 'result', phase_at = now(), updated_at = now() where id = 1; end if;
      elsif s.phase = 'result' then
        if s.stage = 'fin' then
          update rc_racers set color = null, slot = null where color is not null or slot is not null;
          update rc_state set phase = 'podium', ranks = rc_standings(), cook_order = '{}', phase_at = now(), updated_at = now() where id = 1;
        else update rc_state set phase = 'intro', stage = rc_stage_next(s.stage), attempt = 0, phase_at = now(), updated_at = now() where id = 1; end if;
      elsif s.phase = 'podium' then update rc_state set phase = 'pick', phase_at = now(), updated_at = now() where id = 1;
      elsif s.phase = 'pick' then update rc_state set phase = 'end', phase_at = now(), updated_at = now() where id = 1;
      end if;
    else
      if s.phase = 'intro' then
        if s.stage = 'r1' then update rc_state set phase = 'lobby', stage = null, attempt = 0, phase_at = now(), updated_at = now() where id = 1;
        else update rc_state set phase = 'result', stage = rc_stage_prev(s.stage), attempt = case when rc_stage_prev(s.stage) in ('r1', 'r3') then 3 else 1 end, phase_at = now(), updated_at = now() where id = 1; end if;
      elsif s.phase = 'play' then
        delete from rc_runs where stage = s.stage and attempt = s.attempt;
        if s.stage = 'fin' then delete from rc_guesses where true; end if;
        if s.attempt > 1 then perform rc_open(s.stage, s.attempt - 1);
        else delete from rc_runs where stage = s.stage; update rc_state set phase = 'intro', attempt = 0, phase_at = now(), updated_at = now() where id = 1; end if;
      elsif s.phase = 'result' then
        delete from rc_points where stage = s.stage; delete from rc_bananas where stage = s.stage;
        update rc_runs set pts = null where stage = 'r3' and attempt = s.attempt and s.stage = 'r3';
        perform rc_open(s.stage, s.attempt);       -- 마지막 시도를 다시
      elsif s.phase = 'podium' then update rc_state set phase = 'result', phase_at = now(), updated_at = now() where id = 1;
      elsif s.phase = 'pick' then
        update rc_racers set color = null, slot = null where color is not null or slot is not null;
        update rc_state set phase = 'podium', cook_order = '{}', phase_at = now(), updated_at = now() where id = 1;
      elsif s.phase = 'end' then update rc_state set phase = 'pick', phase_at = now(), updated_at = now() where id = 1;
      end if;
    end if;

  elsif p_action = 'retry' then                     -- 지금 시도를 처음부터 다시(폰 문제 등)
    if s.phase <> 'play' then raise exception 'CLOSED'; end if;
    perform rc_open(s.stage, s.attempt);

  elsif p_action = 'restart' then
    delete from rc_runs where true; delete from rc_guesses where true; delete from rc_tele where true; delete from rc_points where true; delete from rc_taps where true; delete from rc_bananas where true; delete from rc_preds where true; delete from rc_cheers where true; delete from rc_chat where true;
    update rc_racers set color = null, slot = null where color is not null or slot is not null;
    update rc_state set phase = 'lobby', stage = null, attempt = 0, ranks = '{}', cook_order = '{}', phase_at = now(), updated_at = now() where id = 1;

  elsif p_action = 'wipe' then
    delete from rc_runs where true; delete from rc_guesses where true; delete from rc_tele where true; delete from rc_points where true; delete from rc_taps where true; delete from rc_bananas where true; delete from rc_preds where true; delete from rc_cheers where true; delete from rc_chat where true;
    delete from rc_fans where true; delete from rc_racers where true;
    update rc_state set phase = 'lobby', stage = null, attempt = 0, ranks = '{}', cook_order = '{}', phase_at = now(), updated_at = now() where id = 1;

  elsif p_action = 'kick' then
    delete from rc_racers where team = (p_arg->>'team')::int;
    update rc_state set updated_at = now() where id = 1;

  elsif p_action = 'kick_fan' then                   -- 잘못 들어온 응원단 한 명 내보내기
    delete from rc_fans where id = (p_arg->>'id')::uuid;
    update rc_state set updated_at = now() where id = 1;

  elsif p_action = 'set_codes' then
    c := p_arg->'codes';
    if c is null or (select count(distinct v) from jsonb_each_text(c) x(k, v) where k in ('1', '2', '3') and v ~ '^\d{4}$') <> 3 then
      raise exception 'BAD_CODES';
    end if;
    update rc_config set codes = jsonb_build_object('1', c->>'1', '2', c->>'2', '3', c->>'3') where id = 1;

  elsif p_action = 'chat' then                       -- 채팅 켜기/끄기
    update rc_state set chat_on = coalesce((p_arg->>'on')::boolean, true), updated_at = now() where id = 1;

  elsif p_action = 'chat_clear' then                 -- 채팅 전부 지우기
    delete from rc_chat where true;

  elsif p_action = 'set_pin' then
    if char_length(coalesce(p_arg->>'pin', '')) not between 4 and 12 then raise exception 'BAD_NEW_PIN'; end if;
    update rc_config set pin_hash = crypt(p_arg->>'pin', gen_salt('bf')) where id = 1;

  else raise exception 'BAD_ACTION';
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- 내부 함수는 RPC 로 못 부르게
revoke execute on function rc_open(text, int), rc_lap_score(int, int[]), rc_settle(text), rc_standings(), rc_stage_next(text), rc_stage_prev(text), rc_total(int), rc_pred_pts(uuid), rc_fan_bonus(int) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke execute on function rc_open(text, int), rc_lap_score(int, int[]), rc_settle(text), rc_standings(), rc_stage_next(text), rc_stage_prev(text), rc_total(int), rc_pred_pts(uuid), rc_fan_bonus(int) from anon, authenticated';
  end if;
end $$;

-- 처음 설치·예전 퀴즈 레이스에서 넘어올 때 대기 상태로
update rc_state set phase = 'lobby', stage = null, attempt = 0 where id = 1 and phase not in ('lobby', 'intro', 'play', 'result', 'podium', 'pick', 'end');
