-- 브레인 악셀 레이스 — 팀 대표 3명이 문제를 풀어 트랙을 달리는 게임.
-- Supabase 는 WHERE 없는 DELETE/UPDATE 를 막으므로(safeupdate) 전부 where 를 붙인다.
-- 송년회 퀴즈(hq_*)와 완전히 따로 쓰도록 모든 객체에 rc_ 접두어. hq_ 테이블·함수는 건드리지 않는다.
-- SQL Editor 에서 통째로 실행하면 된다(재실행 안전. 문제·인증번호는 처음 한 번만 넣는다).
create extension if not exists pgcrypto;

-- ── 테이블 ──────────────────────────────────────────────
create table if not exists rc_state (
  id int primary key default 1 check (id = 1),
  phase text not null default 'lobby',         -- lobby | q | answer | final | pick | end
  qi int not null default -1,                  -- 지금 문제 번호(0부터)
  q_started_at timestamptz,                    -- 보기를 누를 수 있게 되는 시각(문제 공개 3초 뒤)
  phase_at timestamptz not null default now(),
  ranks int[] not null default '{}',           -- 최종 순위(팀 번호, 1등부터). final 들어갈 때 고정
  cook_order int[] not null default '{}',      -- 1등이 정한 요리 대결 순서
  flash jsonb not null default '{}',           -- 방금 발동한 응원 부스터 {team, at}
  updated_at timestamptz not null default now()
);
insert into rc_state (id) values (1) on conflict do nothing;
-- 답 방식: button(보기 누르기) | zone(아바타를 정답 칸으로 옮기기)
alter table rc_state add column if not exists mode text not null default 'button';

-- 진행자 PIN + 팀별 인증번호(4자리). 비공개.
create table if not exists rc_config (
  id int primary key default 1 check (id = 1),
  pin_hash text not null,
  codes jsonb not null default '{}',           -- {"1":"1234","2":"…","3":"…"}
  fails int not null default 0,
  locked_until timestamptz
);
insert into rc_config (id, pin_hash, codes) values (1, crypt('1234', gen_salt('bf')),
  jsonb_build_object('1', lpad((floor(random() * 9000) + 1000)::int::text, 4, '0'),
                     '2', lpad((floor(random() * 9000) + 1000)::int::text, 4, '0'),
                     '3', lpad((floor(random() * 9000) + 1000)::int::text, 4, '0')))
on conflict do nothing;

-- 팀 대표(팀당 한 명). token 은 그 폰만 아는 비밀값(이걸로 답을 낸다).
create table if not exists rc_racers (
  team int primary key check (team between 1 and 3),
  token uuid not null default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 10),
  avatar text not null,
  color text,                                  -- 고른 드레스 코드: yellow | red | green
  joined_at timestamptz not null default now()
);

-- 참관 팀원. id 는 그 폰만 아는 비밀값.
create table if not exists rc_fans (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 10),
  team int not null check (team between 1 and 3),
  boosted boolean not null default false,      -- 응원 부스터 투표(1인 1회)
  last_cheer timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists rc_questions (
  idx int primary key,
  topic text not null check (topic in ('trend', 'brain')),   -- 트렌드 세터 | 브레인 악셀
  q text not null check (char_length(q) between 1 and 200),
  opts jsonb not null check (jsonb_array_length(opts) = 4),
  answer int not null check (answer between 0 and 3)
);

create table if not exists rc_answers (
  team int not null,
  qi int not null,
  choice int not null,
  ms int not null,                             -- 보기가 열린 뒤 누르기까지 걸린 시간
  correct boolean not null,
  gain int,                                    -- 정답 공개 때 정해지는 전진 칸 수(공개 전 null)
  boost boolean not null default false,        -- 이 답에서 응원 부스터 +1 이 쓰였나
  primary key (team, qi)
);

create table if not exists rc_cheers (
  id bigserial primary key,
  team int not null,
  emoji text not null,
  at timestamptz not null default now()
);

-- RLS: rc_state 만 공개 읽기(Realtime 알림용, 비밀 없음). 나머지는 RPC 로만.
alter table rc_state enable row level security;
alter table rc_config enable row level security;
alter table rc_racers enable row level security;
alter table rc_fans enable row level security;
alter table rc_questions enable row level security;
alter table rc_answers enable row level security;
alter table rc_cheers enable row level security;
drop policy if exists rc_state_read on rc_state;
create policy rc_state_read on rc_state for select using (true);

-- Realtime: 진행자가 단계를 넘기면 바로 알림(Supabase 에서만 있는 publication)
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'rc_state') then
    execute 'alter publication supabase_realtime add table rc_state';
  end if;
end $$;

-- ── 기본 문제 10개(처음 한 번만) ───────────────────────────
-- 마지막 문제가 '악셀 문제'(전진 칸 2배). 진행자 화면에서 고치거나 순서를 바꿀 수 있다.
insert into rc_questions (idx, topic, q, opts, answer)
select * from (values
  (0, 'trend', '신조어 ''스불재''의 뜻은?', '["스타일이 불타는 재킷","스스로 불러온 재앙","스케줄 불가 재택근무","스트레스 불러오는 재미"]'::jsonb, 1),
  (1, 'brain', '달리기 시합에서 2등을 제쳤어요. 지금 나는 몇 등일까요?', '["1등","2등","3등","꼴찌"]'::jsonb, 1),
  (2, 'trend', '요즘 말 ''추구미''는 무슨 뜻일까요?', '["추가로 구매한 미용템","추운 날 구워 먹는 고구마","내가 닮고 싶은 이미지·분위기","추억을 구하는 미션"]'::jsonb, 2),
  (3, 'brain', '철수 아버지에게는 아들이 셋 있어요. 일남, 이남, 그리고 마지막 아들 이름은?', '["삼남","사남","막내","철수"]'::jsonb, 3),
  (4, 'trend', '피스타치오 크림과 카다이프를 넣어 편의점 품절 대란을 일으킨 디저트는?', '["두바이 초콜릿","탕후루","약과 쿠키","크룽지"]'::jsonb, 0),
  (5, 'brain', '1년 열두 달 중 28일이 있는 달은 몇 개일까요?', '["1개","2개","6개","12개"]'::jsonb, 3),
  (6, 'trend', '''느좋''은 무슨 말의 줄임말일까요?', '["느긋해서 좋아","느낌 좋은","느린 게 좋아","느닷없이 좋아"]'::jsonb, 1),
  (7, 'brain', '빨간 펜으로 ''파랑''이라고 썼어요. 이 글자의 색은?', '["파랑","검정","빨강","알 수 없음"]'::jsonb, 2),
  (8, 'trend', '''중꺾마''는 무슨 말의 줄임말일까요?', '["중요한 건 꺾이지 않는 마음","중간에 꺾어도 마무리","중식은 꺾어 먹는 맛","중년의 꺾인 마음"]'::jsonb, 0),
  (9, 'brain', '규칙을 찾아보세요. O, T, T, F, F, S, S, 다음 글자는?', '["N","E","T","S"]'::jsonb, 1)
) v(idx, topic, q, opts, answer)
where not exists (select 1 from rc_questions);

-- ── 내부 함수 ────────────────────────────────────────────
-- 팀별 누적(공개된 문제만): 칸 수, 정답 시간 합(동점 처리), 정답 수
create or replace function rc_totals()
returns table (team int, pos int, time_ms bigint, correct int)
language sql stable set search_path = public as $$
  select t.team,
         coalesce(sum(a.gain), 0)::int,
         coalesce(sum(a.ms) filter (where a.correct), 0)::bigint,
         count(*) filter (where a.correct)::int
  from generate_series(1, 3) t(team)
  left join rc_answers a on a.team = t.team and a.gain is not null
  group by t.team
$$;

-- 순위: 칸 수 많은 순 → 정답 시간 합이 짧은 순 → 팀 번호
create or replace function rc_rank_now()
returns int[] language sql stable set search_path = public as $$
  select coalesce(array_agg(t.team order by t.pos desc, t.time_ms asc, t.team asc), '{}')
  from rc_totals() t where exists (select 1 from rc_racers r where r.team = t.team)
$$;

-- 응원 부스터 상태: none | armed(발동, 다음 정답에 +1 대기) | used
create or replace function rc_boost_state(p_team int)
returns text language sql stable set search_path = public as $$
  select case
    when exists (select 1 from rc_answers where team = p_team and boost and gain is not null) then 'used'
    when (select count(*) from rc_fans where team = p_team and boosted) >= 3 then 'armed'
    else 'none' end
$$;

-- 정답 공개: 정답자 중 빨리 누른 순서대로 +3/+2/+1(악셀 문제는 2배), 부스터 +1
create or replace function rc_score(p_qi int)
returns void language plpgsql set search_path = public as $$
declare accel boolean; r record; k int := 0; g int;
begin
  accel := p_qi = (select max(idx) from rc_questions);
  update rc_answers set gain = null, boost = false where qi = p_qi;
  for r in select team, correct from rc_answers where qi = p_qi order by correct desc, ms asc, team asc loop
    if r.correct then
      k := k + 1;
      g := greatest(0, 4 - k) * case when accel then 2 else 1 end;
      if rc_boost_state(r.team) = 'armed' then
        update rc_answers set gain = g + 1, boost = true where team = r.team and qi = p_qi;
      else
        update rc_answers set gain = g where team = r.team and qi = p_qi;
      end if;
    else
      update rc_answers set gain = 0 where team = r.team and qi = p_qi;
    end if;
  end loop;
end $$;

create or replace function rc_go(p_phase text, p_qi int)
returns void language sql set search_path = public as $$
  update rc_state set phase = p_phase, qi = p_qi, phase_at = now(), updated_at = now(),
    q_started_at = case when p_phase = 'q' then now() + interval '3 seconds' else q_started_at end
  where id = 1
$$;

-- ── 참가자 RPC ──────────────────────────────────────────
-- 팀 대표 입장: 인증번호로 팀을 찾는다. 같은 팀으로 다시 들어오면(폰 바꿈 등) 그 폰이 대표가 된다.
create or replace function rc_join_racer(p_code text, p_name text, p_avatar text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t int; tok uuid; nm text := btrim(coalesce(p_name, ''));
begin
  select k::int into t from rc_config c, jsonb_each_text(c.codes) e(k, v) where c.id = 1 and v = btrim(coalesce(p_code, '')) limit 1;
  if t is null then return jsonb_build_object('ok', false, 'error', 'BAD_CODE'); end if;
  if p_name is null and p_avatar is null then   -- 인증번호만 확인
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
  if p_id is not null then
    update rc_fans set name = nm, team = p_team, boosted = case when team = p_team then boosted else false end
    where id = p_id returning id into fid;
  end if;
  if fid is null then insert into rc_fans (name, team) values (nm, p_team) returning id into fid; end if;
  return jsonb_build_object('ok', true, 'id', fid);
end $$;

create or replace function rc_answer(p_token uuid, p_choice int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; q rc_questions; ms int;
begin
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select * into s from rc_state where id = 1;
  if s.phase <> 'q' then raise exception 'CLOSED'; end if;
  if p_choice not between 0 and 3 then raise exception 'BAD_CHOICE'; end if;
  ms := floor(extract(epoch from (clock_timestamp() - s.q_started_at)) * 1000);
  if ms < 0 then raise exception 'NOT_YET'; end if;
  if ms > 15500 then raise exception 'TOO_LATE'; end if;
  select * into q from rc_questions where idx = s.qi;
  insert into rc_answers (team, qi, choice, ms, correct) values (t, s.qi, p_choice, ms, p_choice = q.answer)
  on conflict do nothing;    -- 한 번 낸 답은 못 바꾼다(재전송에도 안전)
  return jsonb_build_object('ok', true);
end $$;

-- 응원 이모지: 1초에 한 번까지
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

-- 응원 부스터 투표: 팀당 참관자 3명이 누르면 발동
create or replace function rc_boost(p_fan uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t int; was text; s rc_state;
begin
  select * into s from rc_state where id = 1 for update;    -- 동시에 눌러도 발동 연출은 한 번
  if s.phase not in ('lobby', 'q', 'answer') then raise exception 'CLOSED'; end if;
  select team into t from rc_fans where id = p_fan;
  if t is null then raise exception 'NOT_FAN'; end if;
  was := rc_boost_state(t);
  update rc_fans set boosted = true where id = p_fan;
  if was = 'none' and rc_boost_state(t) = 'armed' then
    update rc_state set flash = jsonb_build_object('team', t, 'at', now()), updated_at = now() where id = 1;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- 드레스 코드 색 고르기: 1등 → 2등 차례. 2등이 고르면 3등은 남은 색으로 자동.
create or replace function rc_pick(p_token uuid, p_color text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; turn int; last_t int;
begin
  select * into s from rc_state where id = 1 for update;
  if s.phase <> 'pick' then raise exception 'CLOSED'; end if;
  if p_color not in ('yellow', 'red', 'green') then raise exception 'BAD_COLOR'; end if;
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select r into turn from unnest(s.ranks) with ordinality u(r, o)
    where not exists (select 1 from rc_racers x where x.team = r and x.color is not null) order by o limit 1;
  if turn is distinct from t then raise exception 'NOT_YOUR_TURN'; end if;
  if exists (select 1 from rc_racers where color = p_color) then raise exception 'COLOR_TAKEN'; end if;
  update rc_racers set color = p_color where team = t;
  -- 남은 한 팀은 남은 색으로
  if (select count(*) from rc_racers where color is not null) = 2 then
    last_t := s.ranks[3];
    update rc_racers set color = (select c from unnest(array['yellow', 'red', 'green']) c where c not in (select color from rc_racers where color is not null) limit 1)
    where team = last_t and color is null;
  end if;
  update rc_state set updated_at = now() where id = 1;
  return jsonb_build_object('ok', true);
end $$;

-- 요리 대결 순서: 1등 대표만, 1·2·3팀을 한 번씩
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

-- 정답 존 모드: 대표가 아바타를 옮겨 들어간 칸이 답. 칸을 바꾸면 답과 '들어간 시각'이 바뀐다.
-- p_zone null = 가운데 출발점(답 없음). 같은 칸을 다시 보내면 처음 들어간 시각을 그대로 둔다.
create or replace function rc_zone(p_token uuid, p_zone int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s rc_state; t int; q rc_questions; ms int;
begin
  select team into t from rc_racers where token = p_token;
  if t is null then raise exception 'NOT_RACER'; end if;
  select * into s from rc_state where id = 1;
  if s.phase <> 'q' or s.mode <> 'zone' then raise exception 'CLOSED'; end if;
  ms := floor(extract(epoch from (clock_timestamp() - s.q_started_at)) * 1000);
  if ms < 0 then raise exception 'NOT_YET'; end if;
  if ms > 15500 then raise exception 'TOO_LATE'; end if;
  if p_zone is null then
    delete from rc_answers where team = t and qi = s.qi;
  else
    if p_zone not between 0 and 3 then raise exception 'BAD_CHOICE'; end if;
    select * into q from rc_questions where idx = s.qi;
    insert into rc_answers (team, qi, choice, ms, correct) values (t, s.qi, p_zone, ms, p_zone = q.answer)
    on conflict (team, qi) do update set choice = excluded.choice, ms = excluded.ms, correct = excluded.correct
      where rc_answers.choice <> excluded.choice;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ── 화면 데이터(폰·빔·진행자 공용) ─────────────────────────
-- p_me: 대표 token 또는 참관자 id. p_cheers: 빔이 마지막으로 받은 응원 id(빔만 넘긴다)
create or replace function rc_view(p_me uuid default null, p_cheers bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s rc_state; q rc_questions; nq int; me jsonb := null; rv boolean;
begin
  select * into s from rc_state where id = 1;
  select * into q from rc_questions where idx = s.qi;
  select count(*) into nq from rc_questions;
  rv := s.phase <> 'q';                                     -- 지금 문제의 정답을 보여도 되나
  if p_me is not null then
    select jsonb_build_object('role', 'racer', 'team', team, 'name', name, 'avatar', avatar,
      'choice', (select choice from rc_answers a where a.team = r.team and a.qi = s.qi))
      into me from rc_racers r where token = p_me;
    if me is null then
      select jsonb_build_object('role', 'fan', 'team', team, 'name', name, 'boosted', boosted)
        into me from rc_fans where id = p_me;
    end if;
  end if;
  return jsonb_build_object(
    'server_now', now(),
    'phase', s.phase, 'qi', s.qi, 'nq', nq, 'q_started_at', s.q_started_at, 'phase_at', s.phase_at,
    'limit_sec', 15, 'mode', s.mode, 'ranks', s.ranks, 'cook_order', s.cook_order, 'flash', s.flash,
    'me', me,
    'question', case when q.idx is not null and s.phase in ('q', 'answer') then jsonb_build_object(
      'idx', q.idx, 'topic', q.topic, 'q', q.q, 'opts', q.opts, 'accel', q.idx = nq - 1,
      'answer', case when rv then q.answer end) end,
    'teams', (select jsonb_agg(jsonb_build_object(
        'team', t.team, 'name', r.name, 'avatar', r.avatar, 'color', r.color,
        'pos', t.pos, 'time_ms', t.time_ms, 'correct', t.correct,
        'fans', (select count(*) from rc_fans f where f.team = t.team),
        'votes', (select count(*) from rc_fans f where f.team = t.team and f.boosted),
        'boost', rc_boost_state(t.team),
        'submitted', a.team is not null,
        'zone', case when s.mode = 'zone' and s.phase = 'q' then a.choice end,   -- 정답 존: 어느 칸에 서 있나(빔에 다 보인다)
        'result', case when rv and a.team is not null then jsonb_build_object('choice', a.choice, 'correct', a.correct, 'ms', a.ms, 'gain', a.gain, 'boost', a.boost) end
      ) order by t.team)
      from rc_totals() t left join rc_racers r on r.team = t.team
      left join rc_answers a on a.team = t.team and a.qi = s.qi and s.phase in ('q', 'answer')),
    'fan_names', case when s.phase = 'lobby' then (select coalesce(jsonb_agg(jsonb_build_object('team', team, 'name', name) order by created_at), '[]') from rc_fans) end,
    'cheers', case when p_cheers is not null then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'team', team, 'emoji', emoji) order by id), '[]')
      from (select * from rc_cheers where id > p_cheers order by id desc limit 40) c) end,
    'cheer_last', case when p_cheers is not null then (select coalesce(max(id), 0) from rc_cheers) end
  );
end $$;

-- ── 진행자 ──────────────────────────────────────────────
create or replace function rc_admin(p_pin text, p_action text, p_arg jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare s rc_state; nq int; e jsonb; i int; c jsonb;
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
  select count(*) into nq from rc_questions;

  if p_action = 'info' then                         -- 진행자만 보는 것: 인증번호, 문제(정답 포함), 이번 문제 응답
    return jsonb_build_object('ok', true,
      'codes', (select codes from rc_config where id = 1),
      'questions', (select coalesce(jsonb_agg(jsonb_build_object('topic', topic, 'q', q, 'opts', opts, 'answer', answer) order by idx), '[]') from rc_questions),
      'answers', (select coalesce(jsonb_agg(jsonb_build_object('team', team, 'choice', choice, 'ms', ms, 'correct', correct)), '[]') from rc_answers where qi = s.qi));

  elsif p_action in ('next', 'prev') then
    -- 연타·재전송 대비: 누를 때 보던 단계와 지금이 다르면 이미 처리된 요청
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or (p_arg->>'from_qi')::int <> s.qi) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    if p_action = 'next' then
      if s.phase = 'lobby' then
        if nq = 0 then raise exception 'NO_QUESTIONS'; end if;
        delete from rc_answers where true; perform rc_go('q', 0);
      elsif s.phase = 'q' then
        perform rc_score(s.qi); perform rc_go('answer', s.qi);
      elsif s.phase = 'answer' then
        if s.qi + 1 < nq then perform rc_go('q', s.qi + 1);
        else update rc_state set ranks = rc_rank_now() where id = 1; perform rc_go('final', s.qi); end if;
      elsif s.phase = 'final' then
        update rc_racers set color = null where color is not null; update rc_state set cook_order = '{}' where id = 1;
        perform rc_go('pick', s.qi);
      elsif s.phase = 'pick' then perform rc_go('end', s.qi);
      end if;
    else
      if s.phase = 'q' then
        delete from rc_answers where qi = s.qi;
        if s.qi = 0 then perform rc_go('lobby', -1); else perform rc_go('answer', s.qi - 1); end if;
      elsif s.phase = 'answer' then
        update rc_answers set gain = null, boost = false where qi = s.qi;
        update rc_state set phase = 'q', phase_at = now(), updated_at = now() where id = 1;   -- 시간은 이미 끝난 상태로 돌아간다
      elsif s.phase = 'final' then perform rc_go('answer', s.qi);
      elsif s.phase = 'pick' then
        update rc_racers set color = null where color is not null; update rc_state set cook_order = '{}' where id = 1;
        perform rc_go('final', s.qi);
      elsif s.phase = 'end' then perform rc_go('pick', s.qi);
      end if;
    end if;

  elsif p_action = 'restart' then                   -- 다시 시작: 대표·참관자는 그대로, 점수·투표·색만 지운다
    delete from rc_answers where true; delete from rc_cheers where true;
    update rc_fans set boosted = false where boosted; update rc_racers set color = null where color is not null;
    update rc_state set ranks = '{}', cook_order = '{}', flash = '{}' where id = 1;
    perform rc_go('lobby', -1);

  elsif p_action = 'wipe' then                      -- 전체 초기화: 이름까지 전부 지운다(행사 후)
    delete from rc_answers where true; delete from rc_cheers where true; delete from rc_fans where true; delete from rc_racers where true;
    update rc_state set ranks = '{}', cook_order = '{}', flash = '{}' where id = 1;
    perform rc_go('lobby', -1);

  elsif p_action = 'kick' then                      -- 대표 자리 비우기(잘못 들어왔을 때)
    delete from rc_racers where team = (p_arg->>'team')::int;
    update rc_state set updated_at = now() where id = 1;

  elsif p_action = 'set_codes' then                 -- 팀별 인증번호(서로 다른 4자리 숫자)
    c := p_arg->'codes';
    if c is null or (select count(distinct v) from jsonb_each_text(c) x(k, v) where k in ('1', '2', '3') and v ~ '^\d{4}$') <> 3 then
      raise exception 'BAD_CODES';
    end if;
    update rc_config set codes = jsonb_build_object('1', c->>'1', '2', c->>'2', '3', c->>'3') where id = 1;

  elsif p_action = 'save_questions' then            -- 문제 전체 바꾸기(대기 단계에서만)
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    if jsonb_typeof(p_arg->'questions') <> 'array' or jsonb_array_length(p_arg->'questions') not between 1 and 30 then raise exception 'BAD_QUESTIONS'; end if;
    delete from rc_questions where true;
    i := 0;
    for e in select * from jsonb_array_elements(p_arg->'questions') loop
      insert into rc_questions (idx, topic, q, opts, answer)
      values (i, e->>'topic', btrim(e->>'q'), e->'opts', (e->>'answer')::int);
      i := i + 1;
    end loop;

  elsif p_action = 'set_mode' then                  -- 답 방식 바꾸기(문제가 열려 있을 땐 안 됨)
    if s.phase = 'q' then raise exception 'NOT_IN_Q'; end if;
    if p_arg->>'mode' not in ('button', 'zone') then raise exception 'BAD_MODE'; end if;
    update rc_state set mode = p_arg->>'mode', updated_at = now() where id = 1;

  elsif p_action = 'set_pin' then
    if char_length(coalesce(p_arg->>'pin', '')) not between 4 and 12 then raise exception 'BAD_NEW_PIN'; end if;
    update rc_config set pin_hash = crypt(p_arg->>'pin', gen_salt('bf')) where id = 1;

  else raise exception 'BAD_ACTION';
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- 내부 함수는 RPC 로 못 부르게
revoke execute on function rc_totals(), rc_rank_now(), rc_boost_state(int), rc_score(int), rc_go(text, int) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke execute on function rc_totals(), rc_rank_now(), rc_boost_state(int), rc_score(int), rc_go(text, int) from anon, authenticated';
  end if;
end $$;

-- 지우기(필요할 때만):
-- drop function if exists rc_view, rc_admin, rc_zone, rc_join_racer, rc_join_fan, rc_answer, rc_cheer, rc_boost, rc_pick, rc_order, rc_score, rc_go, rc_totals, rc_rank_now, rc_boost_state;
-- drop table if exists rc_cheers, rc_answers, rc_questions, rc_fans, rc_racers, rc_config, rc_state;
