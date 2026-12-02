-- 한잔 퀴즈 — 스키마. 기존 프로젝트와 섞여도 안전하도록 모든 객체에 hq_ 접두어.
-- 재실행하려면 맨 아래 주석의 drop 문을 먼저 실행한다.
create extension if not exists pgcrypto;

create table if not exists hq_state (
  id int primary key default 1 check (id = 1),
  phase text not null default 'lobby',          -- lobby | bet | q | answer | final | draw
  qi int not null default -1,                   -- 현재 문항 index (0부터)
  q_started_at timestamptz,
  tables int not null default 6 check (tables between 2 and 20),
  winner_id uuid,
  drawn_at timestamptz,
  updated_at timestamptz not null default now()
);
insert into hq_state (id) values (1) on conflict do nothing;

create table if not exists hq_players (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 12),
  table_no int not null,
  score int not null default 0,
  active boolean not null default false,        -- 1문항 이상 응답 → 팀 평균 분모에 포함
  is_bot boolean not null default false,
  won boolean not null default false,           -- 추첨 당첨(중복 당첨 방지)
  created_at timestamptz not null default now()
);

create table if not exists hq_questions (
  idx int primary key,
  round text not null,
  type text not null check (type in ('ox','mc')),
  q text not null,
  opts jsonb not null default '[]',
  answer int not null,
  note text not null default '',
  is_bet boolean not null default false,
  limit_sec int not null default 15
);

create table if not exists hq_answers (
  player_id uuid references hq_players(id) on delete cascade,
  qi int not null,
  choice int not null,
  at timestamptz not null default now(),
  primary key (player_id, qi)
);

create table if not exists hq_bets (
  player_id uuid primary key references hq_players(id) on delete cascade,
  pct int not null check (pct in (0,50,100))
);

create table if not exists hq_config (
  id int primary key default 1 check (id = 1),
  pin_hash text not null
);

-- RLS: 상태·참가자(이름/테이블/점수)만 공개 읽기. 정답·응답·베팅·PIN 은 전면 차단(RPC 로만 접근).
alter table hq_state enable row level security;
alter table hq_players enable row level security;
alter table hq_questions enable row level security;
alter table hq_answers enable row level security;
alter table hq_bets enable row level security;
alter table hq_config enable row level security;
drop policy if exists hq_state_read on hq_state;
create policy hq_state_read on hq_state for select using (true);
-- hq_players 는 공개하지 않는다: id 가 새면 남의 답을 대신 낼 수 있다. 화면은 전부 hq_view 로 본다.
drop policy if exists hq_players_read on hq_players;

alter table hq_players add column if not exists won boolean not null default false;
alter table hq_players add column if not exists prev_score int not null default 0;
alter table hq_players add column if not exists prev_rank int;
alter table hq_players add column if not exists last_gain int not null default 0;
alter table hq_players add column if not exists streak int not null default 0;          -- 연속 정답 수
alter table hq_players add column if not exists last_bonus jsonb not null default '{}';  -- 이번 문제 보너스 내역
alter table hq_players add column if not exists card text;                               -- 사용한 찬스 카드: fifty | double
alter table hq_players add column if not exists card_qi int;                             -- 카드를 쓴 문제
alter table hq_players add column if not exists card_hide jsonb;                         -- 50:50 으로 지운 보기

alter table hq_questions add column if not exists host text not null default '';  -- 진행자 멘트(선택)

alter table hq_players add column if not exists max_streak int not null default 0;   -- 최고 연속 정답
alter table hq_state add column if not exists winner_ids uuid[] not null default '{}';  -- (더 이상 쓰지 않음: hq_state 는 공개라 id 가 샌다)
-- 방금 뽑힌 행운상: 참가자 id 가 들어 있으므로 공개 테이블(hq_state)이 아니라 비공개 테이블에 둔다
create table if not exists hq_draw (id int primary key default 1 check (id = 1), winner_ids uuid[] not null default '{}');
insert into hq_draw (id) values (1) on conflict do nothing;
alter table hq_draw enable row level security;
update hq_state set winner_ids = '{}' where id = 1;
-- 진행자 PIN 무차별 대입 방지: 10번 틀리면 5분 잠금
alter table hq_config add column if not exists fails int not null default 0;
alter table hq_config add column if not exists locked_until timestamptz;
alter table hq_state add column if not exists end_msg text not null default '오늘 함께해 주셔서 감사합니다! 즐거운 저녁 되세요';

-- 사진 연출: '' | zoom(확대→축소) | blur(흐림→선명) | pixel(모자이크→선명) | silhouette(그림자→원본)
alter table hq_questions add column if not exists reveal text not null default '';

-- 문항 고정: 랜덤 세트를 다시 만들어도 남는 문제(사진 문제처럼 직접 만든 것)
alter table hq_questions add column if not exists pinned boolean not null default false;

-- 문제 은행: 랜덤 세트 재료. used 가 적은 문제부터 뽑아 매번 다른 문제가 나오게 한다.
create table if not exists hq_bank (
  id serial primary key,
  cat text not null,                 -- 추억 | 요즘 말 | 예능 | 상식 | 베팅
  diff int not null check (diff between 1 and 3),   -- 1 쉬움 2 보통 3 어려움
  type text not null check (type in ('ox','mc')),
  q text not null, opts jsonb not null default '[]', answer int not null,
  note text not null default '', host text not null default '',
  used int not null default 0,
  unique (q)
);
alter table hq_bank enable row level security;
alter table hq_bank add column if not exists topic text not null default '';  -- 같은 주제는 한 세트에 하나만
-- 다수결(survey)·소수결(minority): 정답이 참가자 응답으로 정해져서 은행에는 정답이 없다
alter table hq_bank alter column answer drop not null;
alter table hq_bank drop constraint if exists hq_bank_type_check;
alter table hq_bank add constraint hq_bank_type_check check (type in ('ox','mc','survey','minority','num','stop'));

-- 마무리 화면 맨 아래 작은 글씨(사진 출처 등)
alter table hq_state add column if not exists end_credits text not null default '';

-- 노래 퀴즈: 진행자가 자기 폰으로 틀 노래의 검색어(예: "쿨 해변의 여인"). 음원은 앱에 넣지 않는다.
-- 정답이 드러나므로 참가자용 hq_view 에는 싣지 않고 진행자 RPC(current)로만 내려준다.
alter table hq_questions add column if not exists media text not null default '';
alter table hq_bank add column if not exists media text not null default '';
-- 노래 문제는 문제 글이 같아서(지금 나오는 노래 제목은?) 문제 글 + 노래 검색어로 구분한다
alter table hq_bank drop constraint if exists hq_bank_q_key;
create unique index if not exists hq_bank_q_media on hq_bank (q, media);

-- 노래 음원 조각(진행자가 자기 폰에서 올린 20초 클립, WAV data URL). 진행자 PIN 으로만 꺼낼 수 있다.
create table if not exists hq_audio (idx int primary key, data text not null);
alter table hq_audio enable row level security;

-- 정답 공개 되돌리기용 스냅샷
alter table hq_players add column if not exists prev_streak int not null default 0;
alter table hq_players add column if not exists prev_max_streak int not null default 0;
alter table hq_players add column if not exists prev_active boolean not null default false;

-- 정답 공개 때 리액션(👏😂🍺🔥) 집계
create table if not exists hq_reactions (qi int not null, kind text not null check (kind in ('clap','lol','beer','fire')), n int not null default 0, primary key (qi, kind));
alter table hq_reactions enable row level security;

-- 투표형(정답 없음) 문항 허용
alter table hq_questions alter column answer drop not null;
alter table hq_questions drop constraint if exists hq_questions_type_check;
alter table hq_questions add constraint hq_questions_type_check check (type in ('ox','mc','poll','survey','minority','num','stop'));

-- 문항 이미지(어린 시절 사진 등). 폰에서 줄인 JPEG data URL. 현재 문제일 때만 RPC 로 꺼낼 수 있다.
create table if not exists hq_images (idx int primary key, data text not null);
alter table hq_images enable row level security;

-- 정답 추가 인정(복수 정답): 공개 후 진행자가 '이것도 정답'으로 인정한 보기들
alter table hq_questions add column if not exists alt jsonb not null default '[]';
-- 현장에서 '문제 교체'된 은행 문제: 다음 랜덤 뽑기에서 빼고 점검 화면에서 모아 본다
alter table hq_bank add column if not exists flagged boolean not null default false;

-- 문제 묶음: boss(부장님 회식용) | peer(94~00년생 동기 송년회용) | all(둘 다)
alter table hq_bank add column if not exists pack text not null default 'boss';
alter table hq_bank drop constraint if exists hq_bank_pack_check;
alter table hq_bank add constraint hq_bank_pack_check check (pack in ('boss', 'peer', 'all'));
alter table hq_state add column if not exists pack text not null default 'boss';  -- 지금 세트를 뽑은 묶음(문제 교체 때 같은 묶음에서 고른다)

-- 게임 전 몸풀기 연습 문제: 점수·연속 정답·찬스 카드에 영향 없음
alter table hq_questions add column if not exists practice boolean not null default false;

-- 숫자 맞히기(num): 정답은 숫자, opts[0] 은 단위(예: "층"). 가장 가까운 사람이 정답, 가까울수록 점수
alter table hq_questions drop constraint if exists hq_questions_type_check;
alter table hq_questions add constraint hq_questions_type_check check (type in ('ox','mc','poll','survey','minority','num','stop'));
alter table hq_bank drop constraint if exists hq_bank_type_check;
alter table hq_bank add constraint hq_bank_type_check check (type in ('ox','mc','survey','minority','num','stop'));

-- 진행자가 은행에서 지운 문제: 문제 은행 파일(04_bank.sql)을 다시 적용해도 되살아나지 않게 기억해 둔다
create table if not exists hq_bank_deleted (q text not null, media text not null default '', primary key (q, media));
alter table hq_bank_deleted enable row level security;

-- 연상 퀴즈 힌트(시간이 지나며 하나씩 공개) · 스톱워치(stop: answer = 목표 ms, 응답 = 내가 잰 ms)
alter table hq_questions add column if not exists hints jsonb not null default '[]';
alter table hq_bank add column if not exists hints jsonb not null default '[]';

-- Realtime: hq_state 한 행만 구독하면 된다.
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table hq_state; exception when duplicate_object then null; end;
  end if;
end $$;

-- 관리자 PIN 설정 (배포 직후 반드시 바꾼다):
--   insert into hq_config (id, pin_hash) values (1, crypt('1234', gen_salt('bf')))
--   on conflict (id) do update set pin_hash = excluded.pin_hash;

-- 전체 삭제:
--   drop table if exists hq_bets, hq_answers, hq_questions, hq_players, hq_state, hq_config cascade;
-- 한잔 퀴즈 — RPC. 전부 create or replace 라 여러 번 실행해도 안전하다.
-- 채점·마감·추첨은 전부 서버에서 한다. 클라이언트는 보여주기만 한다.
-- 주의: Supabase API 경로는 WHERE 없는 UPDATE/DELETE 를 막는다(pg-safeupdate). 전체 대상이면 `where true`.

-- 점수: 정답이면 500 + 남은시간 비율 × 500 (빨리 맞힐수록 최대 1000)
create or replace function hq_points(p_correct boolean, p_started timestamptz, p_at timestamptz, p_limit int)
returns int language sql immutable set search_path = public as $$
  select case when not coalesce(p_correct, false) then 0
    else round(500 + 500 * greatest(0, p_limit - extract(epoch from (p_at - p_started))) / p_limit)::int end
$$;

create or replace function hq_nopts(q hq_questions)
returns int language sql immutable set search_path = public as $$
  select case when q.type = 'ox' then 2 when q.type in ('num', 'stop') then 0 else jsonb_array_length(q.opts) end
$$;

-- 참가 ----------------------------------------------------------------
drop function if exists hq_join(text, int);
drop function if exists hq_join(text);
-- 개인전: 닉네임만 받는다(대소문자·공백 무시하고 중복 불가).
-- p_id: 폰이 미리 만든 id. 통신이 끊겨 같은 요청이 다시 와도 같은 사람으로 처리한다.
create or replace function hq_join(p_name text, p_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r hq_players;
begin
  p_name := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  -- 재전송이면 같은 사람으로 처리. 단 닉네임까지 같을 때만(남의 id 만 알아서는 그 사람이 될 수 없게)
  if p_id is not null then
    select * into r from hq_players where id = p_id and lower(replace(name, ' ', '')) = lower(replace(p_name, ' ', ''));
    if found then return to_jsonb(r); end if;
    if exists (select 1 from hq_players where id = p_id) then p_id := null; end if;
  end if;
  if char_length(p_name) < 1 or char_length(p_name) > 12 then raise exception 'BAD_NAME'; end if;
  if exists (select 1 from hq_players where lower(replace(name, ' ', '')) = lower(replace(p_name, ' ', ''))) then
    raise exception 'NAME_TAKEN';
  end if;
  insert into hq_players (id, name, table_no) values (coalesce(p_id, gen_random_uuid()), p_name, 0) returning * into r;
  return to_jsonb(r);
end $$;

create or replace function hq_answer(p_player uuid, p_choice int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; p hq_players;
begin
  select * into s from hq_state where id = 1;
  if s.phase <> 'q' then raise exception 'NOT_OPEN'; end if;
  select * into q from hq_questions where idx = s.qi;
  select * into p from hq_players where id = p_player;
  if p.id is null then raise exception 'NO_PLAYER'; end if;
  if q.type in ('num', 'stop') then
    if p_choice < -1000000000 or p_choice > 1000000000 then raise exception 'BAD_CHOICE'; end if;
  elsif p_choice < 0 or p_choice >= hq_nopts(q) then raise exception 'BAD_CHOICE'; end if;
  if p.card = 'fifty' and p.card_qi = s.qi and p.card_hide ? p_choice::text then raise exception 'BAD_CHOICE'; end if;
  if now() > s.q_started_at + make_interval(secs => q.limit_sec + 2) then raise exception 'TOO_LATE'; end if;
  -- 초성 퀴즈는 보기를 5초 늦게 보여 준다(보기가 바로 보이면 너무 쉽다)
  if q.q like '초성%' and now() < s.q_started_at + interval '4.5 seconds' then raise exception 'TOO_EARLY'; end if;
  insert into hq_answers (player_id, qi, choice) values (p_player, s.qi, p_choice) on conflict do nothing;  -- 한 번 내면 못 바꾼다
  return jsonb_build_object('ok', true);
end $$;

-- 찬스 카드: 게임 전체에서 딱 한 장. 문제가 열려 있고 아직 답을 안 냈을 때만.
--   fifty  : 4지선다에서 오답 2개를 지운다
--   double : 이번 문제를 맞히면 문제 점수 2배 (틀려도 감점 없음)
create or replace function hq_card(p_player uuid, p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; p hq_players; hide jsonb;
begin
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  select * into p from hq_players where id = p_player for update;
  if p.id is null then raise exception 'NO_PLAYER'; end if;
  if p.card is not null then
    if p.card = p_kind and p.card_qi = s.qi then return jsonb_build_object('ok', true); end if;  -- 재전송
    raise exception 'CARD_USED';
  end if;
  if s.phase <> 'q' or q.type = 'poll' or q.is_bet or q.practice then raise exception 'CARD_NOT_NOW'; end if;
  if p_kind = 'fifty' and q.type in ('num', 'stop') then raise exception 'CARD_NOT_NOW'; end if;
  if exists (select 1 from hq_answers where player_id = p_player and qi = s.qi) then raise exception 'CARD_NOT_NOW'; end if;
  if p_kind = 'fifty' then
    if q.type <> 'mc' then raise exception 'CARD_NOT_NOW'; end if;
    select jsonb_agg(i) into hide from (
      select i from generate_series(0, hq_nopts(q) - 1) i where i <> q.answer order by random() limit 2) z;
  elsif p_kind <> 'double' then
    raise exception 'BAD_CARD';
  end if;
  update hq_players set card = p_kind, card_qi = s.qi, card_hide = hide where id = p_player;
  return jsonb_build_object('ok', true);
end $$;

create or replace function hq_bet(p_player uuid, p_pct int)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if (select phase from hq_state where id = 1) <> 'bet' then raise exception 'NOT_BET'; end if;
  insert into hq_bets (player_id, pct) values (p_player, p_pct)
  on conflict (player_id) do update set pct = excluded.pct;            -- 마감 전까지 바꿀 수 있다
  return jsonb_build_object('ok', true);
end $$;

-- 시작 전(대기 단계)에만 스스로 나갈 수 있다 — 닉네임 바꾸기용
create or replace function hq_leave(p_player uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if (select phase from hq_state where id = 1) <> 'lobby' then raise exception 'NOT_LOBBY'; end if;
  delete from hq_players where id = p_player;
  return jsonb_build_object('ok', true);
end $$;

-- 리액션: 정답 공개 화면에서만. 한 번에 1씩, 문제당 종류별로 센다.
create or replace function hq_react(p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state;
begin
  select * into s from hq_state where id = 1;
  if s.phase <> 'answer' then return jsonb_build_object('ok', false); end if;
  insert into hq_reactions (qi, kind, n) values (s.qi, p_kind, 1)
  on conflict (qi, kind) do update set n = hq_reactions.n + 1;
  return jsonb_build_object('ok', true);
end $$;

-- 문항 이미지: 지금 열려 있는 문제의 것만 꺼낼 수 있다(다음 문제 사진을 미리 못 보게).
create or replace function hq_image(p_idx int)
returns text language plpgsql security definer set search_path = public as $$
declare s hq_state;
begin
  select * into s from hq_state where id = 1;
  if s.qi <> p_idx or s.phase not in ('q', 'answer') then return null; end if;
  return (select data from hq_images where idx = p_idx);
end $$;

-- 조회 (모든 화면 공용) ----------------------------------------------------
-- 정답·해설·분포는 phase='answer' 이후에만 실린다. 봇 응답은 at 이 미래일 수 있어 at<=now() 만 센다.
create or replace function hq_view(p_player uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; nq hq_questions; revealed boolean; me jsonb;
begin
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  select * into nq from hq_questions where idx = s.qi + 1;
  revealed := s.phase = 'answer';

  if p_player is not null then
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'score', p.score, 'gain', p.last_gain, 'prev_rank', p.prev_rank,
      'streak', p.streak, 'bonus', p.last_bonus, 'card', p.card,
      'hide', case when p.card = 'fifty' and p.card_qi = s.qi then p.card_hide end,
      'double_now', p.card = 'double' and p.card_qi = s.qi,
      'answer', (select choice from hq_answers a where a.player_id = p.id and a.qi = s.qi and a.at <= now()),
      'bet', (select pct from hq_bets b where b.player_id = p.id),
      'won', p.won, 'max_streak', p.max_streak,
      'correct', (select count(*) from hq_answers a join hq_questions qq on qq.idx = a.qi
                  where a.player_id = p.id and qq.type <> 'poll' and not qq.practice and (a.choice = qq.answer or qq.alt @> to_jsonb(a.choice)) and a.qi < s.qi + (case when s.phase in ('answer','final','draw','end') then 1 else 0 end)),
      'rank', (select count(*) + 1 from hq_players o where o.score > p.score))
    into me from hq_players p where p.id = p_player;
  end if;

  return jsonb_build_object(
    'server_now', now(),
    'phase', s.phase, 'qi', s.qi, 'q_started_at', s.q_started_at,
    'total_q', (select count(*) from hq_questions),
    'next_is_bet', coalesce(nq.is_bet, false),
    'practice_n', (select count(*) from hq_questions where practice),
    -- 지금 단계가 시작된 서버 시각: 정답 뒤 장면 전환을 모든 폰·빔이 같은 순간에 넘기려고
    'phase_at', s.updated_at,
    -- 연습 문제가 끝나고 다음이 본게임이면 true (브릿지 화면)
    'practice_done', coalesce(q.practice, false) and not coalesce(nq.practice, false) and nq.idx is not null,
    'players', (select count(*) from hq_players),
    'humans', (select count(*) from hq_players where not is_bot),
    -- 전체 참가자 명단(순위 포함): 들어온 순서가 아니라 점수 순, 같은 점수는 먼저 들어온 사람이 위
    -- 문제 푸는 중에는 명단을 빼서 응답을 가볍게(70명이면 응답의 절반이 명단). 폰은 직전 명단을 그대로 쓴다
    'roster', case when s.phase = 'q' then null else (select coalesce(jsonb_agg(x order by x.score desc, x.created_at), '[]') from (
        select name, score, is_bot as bot, id = p_player as is_me, created_at,
               rank() over (order by score desc)::int as rank
        from hq_players) x) end,
    'me', me,
    'question', case when q.idx is null then null else jsonb_build_object(
        'idx', q.idx, 'round', q.round, 'type', q.type, 'q', q.q, 'practice', q.practice, 'hints', q.hints, 'opts', q.opts, 'limit_sec', q.limit_sec, 'is_bet', q.is_bet,
        'has_image', exists (select 1 from hq_images where idx = q.idx), 'reveal', q.reveal, 'music', q.media <> '' or exists (select 1 from hq_audio where idx = q.idx),
        'answer', case when revealed then q.answer end,
        'alt', case when revealed then q.alt end,
        'note', case when revealed then q.note end) end,
    'submitted', (select count(*) from hq_answers a where a.qi = s.qi and a.at <= now()),
    -- 숫자 맞히기: 공개 때 가장 가까운 3명과 평균
    'near', case when revealed and q.type in ('num', 'stop') then (select jsonb_build_object(
        'top', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'v', a.choice) order by abs(a.choice - q.answer), a.at), '[]') from (
                 select * from hq_answers a2 where a2.qi = s.qi and a2.at <= now() order by abs(a2.choice - q.answer), a2.at limit 3) a join hq_players p on p.id = a.player_id),
        'avg', (select round(avg(choice)) from hq_answers where qi = s.qi and at <= now()),
        'n', (select count(*) from hq_answers where qi = s.qi and at <= now()))) end,
    'dist', case when revealed then (
        select jsonb_agg(coalesce((select count(*) from hq_answers a where a.qi = s.qi and a.choice = i), 0) order by i)
        from generate_series(0, hq_nopts(q) - 1) i) end,
    'bets', case when s.phase = 'bet' then (
        select jsonb_build_object('0', count(*) filter (where pct = 0), '50', count(*) filter (where pct = 50), '100', count(*) filter (where pct = 100)) from hq_bets) end,
    -- 개인 순위 TOP 10. prev_rank 로 순위 변동 화살표를 그린다.
    -- 이번 문제에서 점수를 가장 많이 얻은 5명(정답 공개 때만)
    'round_top', case when s.phase = 'answer' then (select coalesce(jsonb_agg(x order by x.gain desc, x.created_at), '[]') from (
        select name, last_gain as gain, created_at, id = p_player as is_me from hq_players where last_gain > 0 order by last_gain desc, created_at limit 5) x) end,
    'ranking', (select coalesce(jsonb_agg(x order by x.rank, x.created_at), '[]') from (
        select name, score, last_gain as gain, prev_rank, streak, created_at, id = p_player as is_me,
               rank() over (order by score desc)::int as rank
        from hq_players where active order by score desc, created_at limit 10) x),
    'winners', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'is_me', id = p_player)), '[]') from hq_players where id = any(select unnest(winner_ids) from hq_draw where id = 1)),
    'lucky_all', case when s.phase in ('draw','end') then (select coalesce(jsonb_agg(name order by name), '[]') from hq_players where won) end,
    'end_msg', s.end_msg, 'end_credits', case when s.phase = 'end' then s.end_credits end,
    'reactions', case when revealed then (select coalesce(jsonb_object_agg(kind, n), '{}') from hq_reactions where qi = s.qi) end,
    'end_stats', case when s.phase = 'end' then jsonb_build_object(
        'streak_king', (select jsonb_build_object('name', name, 'n', max_streak) from hq_players where max_streak > 0 order by max_streak desc, score desc limit 1),
        'questions', (select count(*) from hq_questions where type <> 'poll'),
        'answers', (select count(*) from hq_answers)) end,
    'drawn_at', s.drawn_at,
    'drawn', (select count(*) from hq_players where won),
    'spin', case when s.phase = 'draw' then (select coalesce(jsonb_agg(name), '[]') from (select name from hq_players order by random() limit 30) z) end
  );
end $$;

-- 진행자 ----------------------------------------------------------------
create or replace function hq_admin(p_pin text, p_action text, p_arg jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare s hq_state; nq hq_questions; n int; i int; c_cat text; c_round text;
begin
  if exists (select 1 from hq_config where id = 1 and locked_until > now()) then raise exception 'PIN_LOCKED'; end if;
  if not exists (select 1 from hq_config where id = 1 and pin_hash = crypt(p_pin, pin_hash)) then
    -- 10번 틀리면 5분 잠금(무차별 대입 방지). 예외로 끝나면 이 갱신도 되돌려지므로 별도 함수로 커밋한다.
    update hq_config set
      locked_until = case when fails + 1 >= 10 then now() + interval '5 minutes' end,
      fails = case when fails + 1 >= 10 then 0 else fails + 1 end where id = 1;
    return jsonb_build_object('ok', false, 'error', 'BAD_PIN');  -- 예외 대신 반환해야 실패 횟수가 저장된다
  end if;
  update hq_config set fails = 0 where id = 1 and fails > 0;
  select * into s from hq_state where id = 1 for update;

  if p_action = 'check' then
    return jsonb_build_object('ok', true);

  elsif p_action = 'next' then                      -- 진행 버튼 하나로 다음 단계
    -- 재전송·연타 대비: 버튼을 누를 때 보던 단계와 지금 단계가 다르면 이미 처리된 요청이다.
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or (p_arg->>'from_qi')::int <> s.qi) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    select * into nq from hq_questions where idx = s.qi + 1;
    if s.phase in ('lobby', 'answer') then
      if nq.idx is null then
        update hq_state set phase = 'final', updated_at = now() where id = 1;
      elsif nq.is_bet then
        update hq_state set phase = 'bet', updated_at = now() where id = 1;
        insert into hq_bets (player_id, pct)        -- 리허설 봇도 베팅
          select id, (array[0,50,100])[1 + floor(random() * 3)::int] from hq_players where is_bot
          on conflict do nothing;
      else
        perform hq_open_q();
      end if;
    elsif s.phase = 'bet' then
      perform hq_open_q();
    elsif s.phase = 'q' then
      perform hq_reveal();
    elsif s.phase = 'final' then
      update hq_state set phase = 'draw', winner_ids = '{}', drawn_at = null, updated_at = now() where id = 1;
      update hq_draw set winner_ids = '{}' where id = 1;
    elsif s.phase = 'draw' then
      update hq_state set phase = 'end', updated_at = now() where id = 1;
    end if;

  elsif p_action = 'draw' then
    -- 행운상: 1~3등과 이미 뽑힌 사람을 빼고, 서버가 n명을 한 번에 무작위로 뽑는다.
    if s.phase not in ('final', 'draw') then raise exception 'NOT_DRAW'; end if;
    -- 재전송 방지: 화면에서 보던 추첨 시각과 지금 시각이 다르면 이미 처리된 요청
    if p_arg ? 'from_drawn' and coalesce(s.drawn_at::text, '') <> coalesce(p_arg->>'from_drawn', '') then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    n := least(greatest(coalesce((p_arg->>'n')::int, 1), 1), 20);
    update hq_draw set winner_ids = coalesce((select array_agg(id) from (
        select id from (select id, won, row_number() over (order by score desc, created_at) rk from hq_players) r
        where not won and rk > 3 order by random() limit n) z), '{}')  -- 공동 순위여도 위에서 3명만 뺀다
    where id = 1;
    if (select cardinality(winner_ids) from hq_draw where id = 1) = 0 then raise exception 'NO_CANDIDATE'; end if;
    update hq_players set won = true where id = any(select unnest(winner_ids) from hq_draw where id = 1);
    update hq_state set phase = 'draw', drawn_at = now(), updated_at = now() where id = 1;

  elsif p_action = 'set_pin' then                   -- PIN 바꾸기 (4~12자)
    if char_length(coalesce(p_arg->>'pin', '')) not between 4 and 12 then raise exception 'BAD_NEW_PIN'; end if;
    update hq_config set pin_hash = crypt(p_arg->>'pin', gen_salt('bf')) where id = 1;

  elsif p_action = 'back' then                      -- 실수 되돌리기: 한 단계 뒤로
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or (p_arg->>'from_qi')::int <> s.qi) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    if s.phase = 'q' then
      -- 문제 열기 취소: 이 문제 답안을 지우고 직전 단계로(시간은 다시 열 때 새로 시작)
      delete from hq_answers where qi = s.qi;
      update hq_players set card = null, card_qi = null, card_hide = null where card_qi = s.qi;
      update hq_state set qi = qi - 1, q_started_at = null, updated_at = now(),
        phase = case when exists (select 1 from hq_questions where idx = s.qi and is_bet) then 'bet'
                     when s.qi = 0 then 'lobby' else 'answer' end
      where id = 1;
    elsif s.phase = 'answer' then
      -- 정답 공개 취소: 점수·연속 기록을 공개 직전으로 되돌리고 다시 '문제 푸는 중'으로
      update hq_players set score = prev_score, streak = prev_streak, max_streak = prev_max_streak,
        active = prev_active, last_gain = 0, last_bonus = '{}' where true;
      update hq_questions set answer = null, alt = '[]' where idx = s.qi and type in ('survey', 'minority');
      delete from hq_reactions where qi = s.qi;
      update hq_state set phase = 'q', q_started_at = now(), updated_at = now() where id = 1;  -- 다시 풀 수 있게 시간도 새로
    elsif s.phase = 'bet' then
      update hq_state set phase = case when s.qi < 0 then 'lobby' else 'answer' end, updated_at = now() where id = 1;
    elsif s.phase = 'final' then
      update hq_state set phase = 'answer', updated_at = now() where id = 1;
    elsif s.phase = 'draw' then
      update hq_state set phase = 'final', winner_ids = '{}', updated_at = now() where id = 1;
      update hq_draw set winner_ids = '{}' where id = 1;
    elsif s.phase = 'end' then
      update hq_state set phase = 'draw', updated_at = now() where id = 1;
    end if;

  elsif p_action = 'skip' then                      -- 문제 건너뛰기: 이 문제 답안을 지우고 점수 없이 다음 단계로
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or (p_arg->>'from_qi')::int <> s.qi) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    if s.phase <> 'q' then raise exception 'NOT_OPEN'; end if;
    delete from hq_answers where qi = s.qi;
    update hq_players set card = null, card_qi = null, card_hide = null where card_qi = s.qi;
    select * into nq from hq_questions where idx = s.qi + 1;
    if nq.idx is null then
      update hq_state set phase = 'final', updated_at = now() where id = 1;
    elsif nq.is_bet then
      update hq_state set phase = 'bet', updated_at = now() where id = 1;
      insert into hq_bets (player_id, pct)
        select id, (array[0,50,100])[1 + floor(random() * 3)::int] from hq_players where is_bot on conflict do nothing;
    else
      perform hq_open_q();
    end if;

  elsif p_action = 'accept' then                    -- 정답 추가 인정: 공개 후 '이 보기도 정답'으로 인정하고 점수를 다시 매긴다
    if s.phase <> 'answer' then raise exception 'NOT_REVEALED'; end if;
    select * into nq from hq_questions where idx = s.qi;
    if nq.type not in ('ox', 'mc') then raise exception 'NO_ANSWER_TYPE'; end if;
    i := (p_arg->>'choice')::int;
    if i is null or i < 0 or i >= hq_nopts(nq) then raise exception 'BAD_CHOICE'; end if;
    if i = nq.answer or nq.alt @> to_jsonb(i) then return jsonb_build_object('ok', true, 'skipped', true); end if;
    -- 공개 직전 점수로 되돌린 뒤 같은 마감 기준으로 다시 채점한다
    update hq_players set score = prev_score, streak = prev_streak, max_streak = prev_max_streak,
      active = prev_active, last_gain = 0, last_bonus = '{}' where true;
    update hq_questions set alt = alt || to_jsonb(i) where idx = s.qi;
    perform hq_reveal();

  elsif p_action = 'replace' then                   -- 문제 교체: 이 문제를 무효로 하고 같은 영역의 다른 은행 문제를 같은 자리에 넣어 다시 연다
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or (p_arg->>'from_qi')::int <> s.qi) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    if s.phase not in ('q', 'answer') then raise exception 'NOT_OPEN'; end if;
    select * into nq from hq_questions where idx = s.qi;
    if s.phase = 'answer' then                      -- 공개된 점수는 되돌린다
      update hq_players set score = prev_score, streak = prev_streak, max_streak = prev_max_streak,
        active = prev_active, last_gain = 0, last_bonus = '{}' where true;
    end if;
    delete from hq_answers where qi = s.qi;
    delete from hq_reactions where qi = s.qi;
    update hq_players set card = null, card_qi = null, card_hide = null where card_qi = s.qi;
    -- 원래 문제의 영역: 은행에서 온 문제면 그 카테고리, 아니면 회차 이름으로 짐작
    c_cat := (select cat from hq_bank where q = nq.q and media = nq.media limit 1);
    update hq_bank set flagged = true where q = nq.q and media = nq.media;
    if c_cat is null then
      c_cat := case when nq.is_bet then '베팅' else (select v.cat from (values ('추억', '추억 소환'), ('다수결', '100명에게 물었습니다'), ('요즘 말', '요즘 말 테스트'),
        ('가요', '추억의 가요'), ('회사', '회사 생활'), ('소수결', '소수가 이긴다'), ('예능', '예능·드라마 소환'), ('이모지', '이모지 퀴즈'),
        ('노래', '노래 퀴즈'), ('상식', '상식 퀴즈'), ('학창시절', '학창 시절 소환'), ('게임', '게임·인터넷 추억'), ('트렌드', '요즘 트렌드'), ('인물', '요즘 인물 퀴즈'), ('숫자', '숫자 맞히기'), ('우리 부서', '우리 부서 퀴즈'), ('두뇌', '두뇌 게임')) v(cat, r) where v.r = nq.round) end;
    end if;
    -- 같은 영역 → (없으면) 아무 영역. 이미 세트에 있는 문제·주제, 교체된 문제는 뺀다. 사진 없이 돌아가는 문제만.
    select b.id, b.cat into n, c_round from hq_bank b
      where not b.flagged and (b.cat = '베팅') = nq.is_bet
        and b.pack in (s.pack, 'all')
        and not exists (select 1 from hq_questions x where x.q = b.q and x.media = b.media)
      order by (b.cat = coalesce(c_cat, '')) desc, b.used, random() limit 1;
    if n is null then raise exception 'NO_SPARE'; end if;
    delete from hq_images where idx = s.qi;
    delete from hq_audio where idx = s.qi;
    update hq_questions q set type = b.type, q = b.q, opts = b.opts, answer = b.answer, note = b.note, host = b.host, media = b.media, hints = b.hints,
        alt = '[]', reveal = '', pinned = false, limit_sec = case when b.type = 'stop' then b.answer / 1000 + 8 when jsonb_array_length(b.hints) > 0 then 22 when b.media <> '' then 25 else 15 end,
        round = case when b.cat = coalesce(c_cat, '') then q.round else coalesce((select v.r from (values ('추억', '추억 소환'), ('다수결', '100명에게 물었습니다'), ('요즘 말', '요즘 말 테스트'),
          ('가요', '추억의 가요'), ('회사', '회사 생활'), ('소수결', '소수가 이긴다'), ('예능', '예능·드라마 소환'), ('이모지', '이모지 퀴즈'),
          ('노래', '노래 퀴즈'), ('상식', '상식 퀴즈'), ('학창시절', '학창 시절 소환'), ('게임', '게임·인터넷 추억'), ('트렌드', '요즘 트렌드'), ('인물', '요즘 인물 퀴즈'), ('숫자', '숫자 맞히기'), ('우리 부서', '우리 부서 퀴즈'), ('베팅', '올인 베팅')) v(cat, r) where v.cat = b.cat), q.round) end
      from hq_bank b where b.id = n and q.idx = s.qi;
    update hq_bank set used = used + 1 where id = n;
    -- 같은 번호로 새로 연다(시간도 새로)
    update hq_state set qi = qi - 1 where id = 1;
    perform hq_open_q();
    return jsonb_build_object('ok', true, 'same_cat', coalesce(c_round = c_cat, false), 'cat', c_round);

  elsif p_action = 'practice' then                  -- 지금 세트는 그대로 두고 연습 2문제를 맨 앞에 넣기({"on":true}) / 빼기({"on":false})
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    n := (select count(*) from hq_questions where practice);
    if n > 0 then                                   -- 이미 있으면 먼저 뺀다
      delete from hq_questions where practice;
      update hq_questions set idx = idx + 1000 where true;
      update hq_images set idx = idx + 1000 where true;
      update hq_audio set idx = idx + 1000 where true;
      update hq_questions set idx = idx - 1000 - n where true;
      update hq_images set idx = idx - 1000 - n where true;
      update hq_audio set idx = idx - 1000 - n where true;
    end if;
    if coalesce((p_arg->>'on')::boolean, true) then
      update hq_questions set idx = idx + 1000 where true;
      update hq_images set idx = idx + 1000 where true;
      update hq_audio set idx = idx + 1000 where true;
      insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice)
        select (row_number() over (order by k) - 1)::int, '연습 문제', type, q, opts, answer, note, false, 15, host, '', false, '', true from (
          (select 1 k, * from hq_bank where cat = '연습' and type = 'ox' order by random() limit 1)
          union all (select 2, * from hq_bank where cat = '연습' and type = 'mc' order by random() limit 1)
          union all (select 3, * from hq_bank where cat = '연습' and type in ('survey', 'minority') order by random() limit 1)) z;
      n := (select count(*) from hq_questions where practice);
      update hq_questions set idx = idx - 1000 + n where idx >= 1000;
      update hq_images set idx = idx - 1000 + n where true;
      update hq_audio set idx = idx - 1000 + n where true;
    end if;
    return jsonb_build_object('ok', true, 'practice', (select count(*) from hq_questions where practice));

  elsif p_action = 'kick' then                      -- 참가자 내보내기(장난 닉네임 등). 그 사람 답안도 같이 지워진다
    delete from hq_players where name = p_arg->>'name' and true;
    return jsonb_build_object('ok', true, 'players', (select count(*) from hq_players));

  elsif p_action = 'results' then                   -- 결과 저장용: 최종 순위 + 문제별 정답률(연습 문제 제외)
    return jsonb_build_object(
      'players', (select coalesce(jsonb_agg(x order by x.rank, x.name), '[]') from (
        select rank() over (order by p.score desc)::int rank, p.name, p.score, p.max_streak, p.is_bot bot,
               (select count(*) from hq_answers a join hq_questions q on q.idx = a.qi
                 where a.player_id = p.id and not q.practice and q.answer is not null and (a.choice = q.answer or q.alt @> to_jsonb(a.choice)))::int correct
        from hq_players p) x),
      'questions', (select coalesce(jsonb_agg(y order by y.idx), '[]') from (
        select q.idx, q.round, q.q, q.type,
               (select count(*) from hq_answers a where a.qi = q.idx)::int answered,
               (select count(*) from hq_answers a where a.qi = q.idx and q.answer is not null and (a.choice = q.answer or q.alt @> to_jsonb(a.choice)))::int correct
        from hq_questions q where not q.practice and q.idx <= s.qi) y));

  elsif p_action = 'bank_delete' then               -- 은행에서 여러 문제 지우기({"ids":[..]}). 지운 문제는 기억해서 파일을 다시 적용해도 안 살아난다
    insert into hq_bank_deleted (q, media) select q, media from hq_bank where id in (select (jsonb_array_elements_text(p_arg->'ids'))::int) on conflict do nothing;
    delete from hq_bank where id in (select (jsonb_array_elements_text(p_arg->'ids'))::int);
    return jsonb_build_object('ok', true, 'left', (select count(*) from hq_bank));

  elsif p_action = 'bank_new' then                  -- 진행자가 은행에 새 문제 만들기
    if coalesce(trim(p_arg->>'q'), '') = '' then raise exception 'BAD_QUESTION'; end if;
    if p_arg->>'type' not in ('ox', 'mc', 'num', 'survey', 'minority', 'stop') then raise exception 'BAD_QUESTION'; end if;
    delete from hq_bank_deleted where q = trim(p_arg->>'q') and media = '';
    insert into hq_bank (cat, diff, type, q, opts, answer, note, host, topic, media, pack, hints)
    values (coalesce(nullif(p_arg->>'cat', ''), '상식'), least(greatest(coalesce((p_arg->>'diff')::int, 2), 1), 3), p_arg->>'type', trim(p_arg->>'q'),
            coalesce(p_arg->'opts', '[]'), (p_arg->>'answer')::int, coalesce(p_arg->>'note', ''), coalesce(p_arg->>'host', ''), '', '',
            case when p_arg->>'pack' in ('boss', 'peer', 'all') then p_arg->>'pack' else 'all' end, coalesce(p_arg->'hints', '[]'))
    on conflict (q, media) do update set hints = excluded.hints, cat = excluded.cat, diff = excluded.diff, type = excluded.type, opts = excluded.opts, answer = excluded.answer, note = excluded.note, pack = excluded.pack;
    return jsonb_build_object('ok', true);

  elsif p_action = 'bank_update' then               -- 은행 문제 고치기(난이도만 바꿔도 됨). 주어진 칸만 바꾼다
    update hq_bank set
      cat = coalesce(nullif(p_arg->>'cat', ''), cat), diff = coalesce(least(greatest((p_arg->>'diff')::int, 1), 3), diff),
      type = coalesce(nullif(p_arg->>'type', ''), type), q = coalesce(nullif(trim(p_arg->>'q'), ''), q),
      opts = coalesce(p_arg->'opts', opts), answer = case when p_arg ? 'answer' then (p_arg->>'answer')::int else answer end,
      note = coalesce(p_arg->>'note', note), hints = coalesce(p_arg->'hints', hints), pack = case when p_arg->>'pack' in ('boss', 'peer', 'all') then p_arg->>'pack' else pack end
    where id = (p_arg->>'id')::int;
    return jsonb_build_object('ok', true);

  elsif p_action = 'goto' then                      -- 연습용: 원하는 문제로 바로 이동(그 문제부터 답안·카드를 지우고 새로 연다)
    n := least(greatest((p_arg->>'qi')::int, 0), (select count(*) from hq_questions) - 1);
    delete from hq_answers where qi >= n;
    update hq_players set card = null, card_qi = null, card_hide = null where card_qi >= n;
    update hq_state set qi = n - 1, winner_ids = '{}', drawn_at = null, updated_at = now() where id = 1;
    update hq_draw set winner_ids = '{}' where id = 1;
    if (select is_bet from hq_questions where idx = n) then
      update hq_state set phase = 'bet', q_started_at = null where id = 1;
    else
      perform hq_open_q();
    end if;

  elsif p_action = 'end_msg' then
    update hq_state set end_msg = left(coalesce(p_arg->>'msg', ''), 120), updated_at = now() where id = 1;

  elsif p_action = 'bots' then                      -- 리허설용 가상 참가자
    n := (p_arg->>'n')::int - (select count(*) from hq_players);
    for i in 1..greatest(n, 0) loop
      insert into hq_players (name, table_no, is_bot)
      values ((array['찍기의 신','검토해보겠습니다','PC방 고인물','도토리 부자','월요병 말기','막차 사수대','오늘 안 취함','일단 킵하시죠','퇴근 5분 전','법카의 수호자','연차 장인','읽씹 장인'])[1 + (i % 12)] || ' ' || (select count(*) + 1 from hq_players),
              0, true);
    end loop;

  elsif p_action = 'questions' then                 -- 문항 통째로 교체
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    delete from hq_questions where true;
    insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice, hints)
    select (ord - 1)::int, coalesce(e->>'round', ''), e->>'type', e->>'q', coalesce(e->'opts', '[]'), (e->>'answer')::int,
           coalesce(e->>'note', ''), coalesce((e->>'is_bet')::boolean, false), coalesce((e->>'limit_sec')::int, 15), coalesce(e->>'host', ''), coalesce(e->>'reveal', ''), coalesce((e->>'pinned')::boolean, false), coalesce(e->>'media', ''), coalesce((e->>'practice')::boolean, false), coalesce(e->'hints', '[]')
    from jsonb_array_elements(p_arg->'list') with ordinality as t(e, ord);
    delete from hq_images where idx >= (select count(*) from hq_questions);
    delete from hq_audio where idx >= (select count(*) from hq_questions);

  elsif p_action = 'image' then                     -- 문항 이미지 올리기 / 지우기(data 없으면 삭제)
    if p_arg->>'data' is null then
      delete from hq_images where idx = (p_arg->>'idx')::int;
    else
      if length(p_arg->>'data') > 800000 then raise exception 'IMAGE_TOO_BIG'; end if;
      insert into hq_images (idx, data) values ((p_arg->>'idx')::int, p_arg->>'data')
      on conflict (idx) do update set data = excluded.data;
    end if;

  elsif p_action = 'image_get' then                 -- 진행자 미리보기용: 아무 문제의 사진이나 꺼낸다(PIN 필요)
    return to_jsonb((select data from hq_images where idx = (p_arg->>'idx')::int));

  elsif p_action = 'audio' then                     -- 노래 음원 조각 올리기/지우기. 올리면 그 문제는 고정(랜덤 다시 뽑아도 남게)
    if p_arg->>'data' is null then
      delete from hq_audio where idx = (p_arg->>'idx')::int;
    else
      if length(p_arg->>'data') > 3000000 then raise exception 'AUDIO_TOO_BIG'; end if;
      insert into hq_audio (idx, data) values ((p_arg->>'idx')::int, p_arg->>'data')
      on conflict (idx) do update set data = excluded.data;
      update hq_questions set pinned = true where idx = (p_arg->>'idx')::int;
    end if;

  elsif p_action = 'set_media' then                 -- 노래 시작 지점 저장 등: 한 문제의 노래 링크만 바꾼다(게임 중에도 가능)
    update hq_questions set media = coalesce(p_arg->>'media', '') where idx = (p_arg->>'idx')::int;

  elsif p_action = 'audio_get' then
    return to_jsonb((select data from hq_audio where idx = (p_arg->>'idx')::int));

  elsif p_action = 'audio_list' then
    return (select coalesce(jsonb_agg(idx order by idx), '[]') from hq_audio);

  elsif p_action = 'images_list' then
    return (select coalesce(jsonb_agg(idx order by idx), '[]') from hq_images);

  elsif p_action = 'restart' then                   -- 한 판 더: 참가자는 그대로, 점수·답안·베팅·카드·추첨만 비운다. 가상 참가자는 뺀다.
    delete from hq_answers where true; delete from hq_bets where true; delete from hq_reactions where true; delete from hq_players where is_bot;
    update hq_players set score = 0, active = false, won = false, prev_score = 0, prev_rank = null, last_gain = 0,
      streak = 0, max_streak = 0, last_bonus = '{}', card = null, card_qi = null, card_hide = null where true;
    update hq_state set phase = 'lobby', qi = -1, q_started_at = null, winner_ids = '{}', drawn_at = null, updated_at = now() where id = 1;
    update hq_draw set winner_ids = '{}' where id = 1;
    update hq_questions set answer = null, alt = '[]' where type in ('survey', 'minority');  -- 지난 판에 정해진 다수결·소수결 정답 지우기
    delete from hq_reactions where true;

  elsif p_action = 'reset' then                     -- 새 게임 / 행사 후 개인정보 삭제
    delete from hq_answers where true; delete from hq_bets where true; delete from hq_reactions where true; delete from hq_players where true;
    update hq_state set phase = 'lobby', qi = -1, q_started_at = null, winner_ids = '{}', drawn_at = null, updated_at = now() where id = 1;
    update hq_draw set winner_ids = '{}' where id = 1;
    update hq_questions set answer = null, alt = '[]' where type in ('survey', 'minority');  -- 지난 판에 정해진 다수결·소수결 정답 지우기
    delete from hq_reactions where true;

  elsif p_action = 'current' then                   -- 진행자 전용: 지금 문제와 다음 문제의 정답·해설·멘트 (참가자에겐 공개 전까지 안 내려간다)
    return jsonb_build_object(
      'now', (select jsonb_build_object('idx', idx, 'answer', answer, 'alt', alt, 'note', note, 'host', host, 'media', media) from hq_questions where idx = s.qi),
      'next', (select jsonb_build_object('idx', idx, 'q', q, 'type', type, 'opts', opts, 'answer', answer, 'host', host, 'is_bet', is_bet,
               'round', round, 'note', note, 'limit_sec', limit_sec, 'media', media,
               'reveal', reveal, 'has_image', exists (select 1 from hq_images i where i.idx = hq_questions.idx))
               from hq_questions where idx = s.qi + 1),
      'correct', (select count(*) from hq_answers a join hq_questions q on q.idx = a.qi where a.qi = s.qi and (a.choice = q.answer or q.alt @> to_jsonb(a.choice)) and a.at <= now()));

  elsif p_action = 'bank_stats' then                -- 문제 은행 현황: 카테고리 × 난이도 개수
    return (select coalesce(jsonb_object_agg(cat, x), '{}') from (
      select cat, jsonb_build_object('1', count(*) filter (where diff = 1), '2', count(*) filter (where diff = 2),
                                     '3', count(*) filter (where diff = 3)) x from hq_bank where (coalesce(p_arg->>'pack', '') = '' or pack in (p_arg->>'pack', 'all')) group by cat) z);

  elsif p_action = 'bank_list' then                 -- 문제 은행 둘러보기: 카테고리별 전체 문제
    return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'cat', cat, 'diff', diff, 'type', type, 'q', q, 'opts', opts,
              'answer', answer, 'note', note, 'host', host, 'media', media, 'used', used, 'pack', pack, 'hints', hints) order by cat, diff, id), '[]')
            from hq_bank where (coalesce(p_arg->>'cat', '') in ('', '전체') or cat = p_arg->>'cat') and (coalesce(p_arg->>'pack', '') = '' or pack in (p_arg->>'pack', 'all')));

  elsif p_action = 'bank_add' then                  -- 은행 문제를 지금 세트에 넣기(베팅 문제 앞, 고정). 대기 단계에서만
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    if exists (select 1 from hq_questions q join hq_bank b on b.q = q.q and b.media = q.media where b.id = (p_arg->>'id')::int) then raise exception 'ALREADY_IN_SET'; end if;
    n := coalesce((select min(idx) from hq_questions where is_bet), (select count(*) from hq_questions));
    update hq_questions set idx = idx + 1000 where idx >= n;
    update hq_images set idx = idx + 1000 where idx >= n;
    update hq_audio set idx = idx + 1000 where idx >= n;
    insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, hints)
      select n, (case cat when '추억' then '추억 소환' when '가요' then '추억의 가요' when '노래' then '노래 퀴즈' when '요즘 말' then '요즘 말 테스트'
                 when '예능' then '예능·드라마 소환' when '회사' then '회사 생활' when '상식' then '상식 퀴즈' when '다수결' then '100명에게 물었습니다'
                 when '소수결' then '소수가 이긴다' when '이모지' then '이모지 퀴즈' when '학창시절' then '학창 시절 소환' when '게임' then '게임·인터넷 추억' when '트렌드' then '요즘 트렌드' when '인물' then '요즘 인물 퀴즈' when '숫자' then '숫자 맞히기' when '우리 부서' then '우리 부서 퀴즈' when '두뇌' then '두뇌 게임' else '올인 베팅' end),
             type, q, opts, answer, note, false, case when type = 'stop' then answer / 1000 + 8 when jsonb_array_length(hints) > 0 then 22 when media <> '' then 25 else 15 end, host, '', true, media, hints
      from hq_bank where id = (p_arg->>'id')::int;
    update hq_questions set idx = idx - 999 where idx >= 1000;
    update hq_images set idx = idx - 999 where idx >= 1000;
    update hq_audio set idx = idx - 999 where idx >= 1000;
    update hq_bank set used = used + 1 where id = (p_arg->>'id')::int;

  elsif p_action = 'compose' then
    -- 랜덤 세트 만들기. 순서: 은행 카테고리(추억→요즘 말→예능→상식) → 고정 문항(원래 순서) → 베팅 1문제.
    -- p_arg: {"counts": {"추억": 3, ...}, "min_diff": 2, "bet": true}
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    create temp table _pick (ord serial, round text, type text, q text, opts jsonb, answer int, note text, host text,
      is_bet boolean, limit_sec int, reveal text, pinned boolean, old_idx int, bank_id int, topic text, media text default '', hints jsonb not null default '[]') on commit drop;
    -- 카테고리를 순서대로 하나씩 뽑는다. 같은 주제(topic)는 세트 전체에서 한 문제만(앞 카테고리에서 나온 주제는 제외).
    -- 순서도 흐름을 고려: 몸풀기(추억) → 다수결 → 요즘 말 → 가요 → 회사 → 소수결 → 예능 → 상식
    for c_cat, c_round in select * from (values ('추억', '추억 소환'), ('다수결', '100명에게 물었습니다'), ('요즘 말', '요즘 말 테스트'),
                                                ('가요', '추억의 가요'), ('회사', '회사 생활'), ('소수결', '소수가 이긴다'),
                                                ('학창시절', '학창 시절 소환'), ('게임', '게임·인터넷 추억'), ('트렌드', '요즘 트렌드'), ('인물', '요즘 인물 퀴즈'), ('숫자', '숫자 맞히기'), ('우리 부서', '우리 부서 퀴즈'), ('두뇌', '두뇌 게임'), ('예능', '예능·드라마 소환'), ('이모지', '이모지 퀴즈'), ('노래', '노래 퀴즈'), ('상식', '상식 퀴즈')) v(cat, r) loop
      insert into _pick (round, type, q, opts, answer, note, host, is_bet, limit_sec, reveal, pinned, bank_id, topic, media, hints)
      select c_round, u.type, u.q, u.opts, u.answer, u.note, u.host, false, case when u.type = 'stop' then u.answer / 1000 + 8 when jsonb_array_length(u.hints) > 0 then 22 when u.media <> '' then 25 else 15 end, '', false, u.id, nullif(u.topic, ''), u.media, u.hints
      from (select distinct on (case when b0.topic = '' then b0.id::text else b0.topic end) b0.*
            from hq_bank b0
            where b0.cat = c_cat and not b0.flagged and (coalesce(p_arg->>'pack', '') = '' or b0.pack in (p_arg->>'pack', 'all')) and b0.diff >= coalesce((p_arg->>'min_diff')::int, 1)
              and (b0.topic = '' or b0.topic not in (select topic from _pick where topic is not null))
            order by case when b0.topic = '' then b0.id::text else b0.topic end, b0.used, random()) u
      order by u.used, random()
      limit greatest(coalesce((p_arg->'counts'->>c_cat)::int, 0), 0);
    end loop;
    insert into _pick (round, type, q, opts, answer, note, host, is_bet, limit_sec, reveal, pinned, old_idx, media, hints)
      select round, type, q, opts, answer, note, host, false, limit_sec, reveal, true, idx, media, hints
      from hq_questions where pinned and not is_bet and not practice order by idx;
    if coalesce((p_arg->>'bet')::boolean, true) then
      insert into _pick (round, type, q, opts, answer, note, host, is_bet, limit_sec, reveal, pinned, bank_id)
        select '올인 베팅', type, q, opts, answer, note, host, true, 15, '', false, id
        from hq_bank where cat = '베팅' and not flagged and (coalesce(p_arg->>'pack', '') = '' or pack in (p_arg->>'pack', 'all')) and (topic = '' or topic not in (select topic from _pick where topic is not null))
        order by used, random() limit 1;
    end if;
    if not exists (select 1 from _pick) then raise exception 'EMPTY_SET'; end if;
    -- 시작 전 연습 3문제(O/X 1, 4지선다 1, 다수결·소수결 1): 맨 앞, 점수 없음
    alter table _pick add column practice boolean not null default false;
    if coalesce((p_arg->>'practice')::boolean, false) then
      insert into _pick (round, type, q, opts, answer, note, host, is_bet, limit_sec, reveal, pinned, bank_id, practice)
        select '연습 문제', type, q, opts, answer, note, host, false, 15, '', false, id, true from (
          (select * from hq_bank where cat = '연습' and type = 'ox' order by random() limit 1)
          union all (select * from hq_bank where cat = '연습' and type = 'mc' order by random() limit 1)
          union all (select * from hq_bank where cat = '연습' and type in ('survey', 'minority') order by random() limit 1)) z;
    end if;
    -- 고정 문항의 사진은 새 번호로 옮기고 나머지 사진은 정리
    -- 최종 순서: 사진 문제는 은행 문제 사이에 고르게 흩고(첫 문제는 사진으로 시작), 그 밖의 고정 문제는 뒤로, 베팅은 맨 끝.
    alter table _pick add column sk numeric;
    n := (select count(*) from _pick where bank_id is not null and not is_bet and not practice);
    i := (select count(*) from _pick where pinned and reveal <> '');
    update _pick p set sk = case
      when p.practice then -1e9 + p.ord
      when p.is_bet then 1e9
      when p.bank_id is not null then (select count(*) from _pick x where x.bank_id is not null and not x.is_bet and not x.practice and x.ord < p.ord) * 10 + 5
      when p.reveal <> '' then round((select count(*) from _pick x where x.pinned and x.reveal <> '' and x.ord < p.ord) * n::numeric / greatest(i, 1)) * 10
      else 1e8 + p.ord end
    where true;  -- Supabase 는 WHERE 없는 UPDATE 를 막는다
    create temp table _ord on commit drop as select ord, row_number() over (order by sk, ord) - 1 as idx from _pick;
    create temp table _img on commit drop as
      select o.idx, i.data from _pick p join _ord o on o.ord = p.ord join hq_images i on i.idx = p.old_idx;
    delete from hq_images where true;
    insert into hq_images (idx, data) select idx, data from _img;
    create temp table _aud on commit drop as
      select o.idx, a.data from _pick p join _ord o on o.ord = p.ord join hq_audio a on a.idx = p.old_idx;
    delete from hq_audio where true;
    insert into hq_audio (idx, data) select idx, data from _aud;
    delete from hq_questions where true;
    insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice, hints)
      select o.idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice, hints from _pick p join _ord o on o.ord = p.ord;
    update hq_bank set used = used + 1 where id in (select bank_id from _pick where bank_id is not null);
    update hq_state set pack = coalesce(nullif(p_arg->>'pack', ''), pack) where id = 1;
    return jsonb_build_object('ok', true, 'total', (select count(*) from _pick));

  elsif p_action = 'questions_get' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by idx), '[]') from hq_questions x);

  else
    raise exception 'BAD_ACTION';
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function hq_open_q()
returns void language plpgsql security definer set search_path = public as $$
declare q hq_questions; n int;
begin
  update hq_state set qi = qi + 1, phase = 'q', q_started_at = now(), updated_at = now() where id = 1;
  select hq_questions.* into q from hq_questions, hq_state where idx = hq_state.qi;
  n := hq_nopts(q);
  -- 봇은 1.5~12초 사이 미래 시각으로 미리 답을 넣는다(65% 정답). 조회는 at<=now() 만 센다.
  insert into hq_answers (player_id, qi, choice, at)
  select id, q.idx,
         case when q.type in ('num', 'stop') then q.answer + round((random() - 0.5) * greatest(abs(q.answer), 10) * 0.6)::int
              when q.answer is not null and random() < 0.65 then q.answer else floor(random() * n)::int end,
         now() + make_interval(secs => case when q.q like '초성%' then 5.5 else 1.5 end + random() * 10)
  from hq_players where is_bot
  on conflict do nothing;
end $$;

-- 채점 -------------------------------------------------------------------
--   기본     : 정답 500 + 빠르기 최대 500
--   2배 카드 : 이번 문제 기본 점수 한 번 더
--   콤보     : 3연속 정답부터 맞힐 때마다 +200
--   역전     : 문제 직전 순위가 하위 30%인 사람이 맞히면 기본 점수의 50% 추가
--   베팅     : 건 점수만큼 맞히면 더하고 틀리면(안 풀어도) 뺀다
--   투표     : 정답이 없어 점수·콤보에 영향 없음
create or replace function hq_reveal()
returns void language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; total int; cut int; mind int;
begin
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  -- 마감 후 들어온(또는 아직 미래인 봇) 응답은 무효
  delete from hq_answers where qi = s.qi and at > least(now(), s.q_started_at + make_interval(secs => q.limit_sec + 2));
  -- 순위 변동·이번 문제 득점 표시용 스냅샷
  update hq_players p set prev_score = p.score, prev_rank = r.rk, last_bonus = '{}',
    prev_streak = p.streak, prev_max_streak = p.max_streak, prev_active = p.active
  from (select id, rank() over (order by score desc)::int rk from hq_players) r where r.id = p.id;

  -- 다수결: 가장 많이 고른 보기가 정답 / 소수결: (한 명 이상 고른 보기 중) 가장 적게 고른 보기가 정답
  if q.type in ('survey', 'minority') then
    -- 동률이면 같은 수를 받은 보기를 전부 정답으로 인정한다(하나를 무작위로 고르면 억울한 사람이 생긴다)
    with c as (select choice, count(*) n from hq_answers where qi = s.qi and at <= now() group by choice),
         best as (select case when q.type = 'survey' then max(n) else min(n) end m from c)
    select min(choice), coalesce(jsonb_agg(choice order by choice) filter (where choice > (select min(choice) from c, best where c.n = best.m)), '[]')
      into q.answer, q.alt from c, best where c.n = best.m;
    update hq_questions set answer = q.answer, alt = coalesce(q.alt, '[]') where idx = s.qi;
    if q.answer is null then  -- 아무도 안 냈으면 채점(연속 정답·베팅 포함)을 건너뛴다
      update hq_players set last_gain = 0 where true;
      update hq_state set phase = 'answer', updated_at = now() where id = 1;
      return;
    end if;
  end if;

  if q.practice then  -- 연습 문제: 정답만 보여 주고 점수·연속 기록은 그대로
    update hq_players set last_gain = 0, last_bonus = '{}' where true;
    update hq_state set phase = 'answer', updated_at = now() where id = 1;
    return;
  end if;

  if q.type = 'poll' then
    update hq_players p set active = true from hq_answers a where a.player_id = p.id and a.qi = s.qi;
  else
    select count(*) into total from hq_players;
    -- 숫자 맞히기: 가장 가까운 차이(이 차이로 맞힌 사람이 정답)
    if q.type in ('num', 'stop') then select min(abs(choice - q.answer)) into mind from hq_answers where qi = s.qi; end if;
    cut := ceil(total * 0.7);
    update hq_players p set
      score = p.score + c.base + c.dbl + c.under + c.combo + c.bet,
      streak = case when c.correct then p.streak + 1 else 0 end,
      max_streak = greatest(p.max_streak, case when c.correct then p.streak + 1 else 0 end),
      active = p.active or c.answered,
      last_bonus = jsonb_strip_nulls(jsonb_build_object(
        'double', nullif(c.dbl, 0), 'underdog', nullif(c.under, 0), 'combo', nullif(c.combo, 0),
        'bet', case when c.stake > 0 then c.bet end, 'streak', case when c.correct then p.streak + 1 end))
    from (
      select x.*,
             case when x.correct and x.card = 'double' and x.card_qi = s.qi then x.base else 0 end as dbl,
             case when x.correct and x.prev_rank > cut and total >= 4 then round(x.base * 0.5)::int else 0 end as under,
             case when x.correct and x.streak + 1 >= 3 then 200 else 0 end as combo,
             case when x.stake = 0 then 0 when x.correct then x.stake else -x.stake end as bet
      from (
        select p2.id, p2.card, p2.card_qi, p2.prev_rank, p2.streak,
               a.player_id is not null as answered,
               case when q.type in ('num', 'stop') then coalesce(abs(a.choice - q.answer) = mind, false)
                    else coalesce(a.choice = q.answer or q.alt @> to_jsonb(a.choice), false) end as correct,
               -- 숫자 맞히기는 빠르기 대신 가까움: 정확히 맞히면 1000, 정답의 ±50% 밖이면 0 (가장 가까운 사람은 최소 500)
               case when q.type in ('num', 'stop') then case when a.choice is null then 0 else greatest(
                      round(1000 * greatest(0, 1 - abs(a.choice - q.answer)::numeric / greatest(abs(q.answer) * 0.5, 5)))::int,
                      case when abs(a.choice - q.answer) = mind then 500 else 0 end) end
                    else hq_points(a.choice = q.answer or q.alt @> to_jsonb(a.choice), s.q_started_at, a.at, q.limit_sec) end as base,
               case when q.is_bet then round(greatest(p2.score, 0) * coalesce(b.pct, 0) / 100.0)::int else 0 end as stake
        from hq_players p2
        left join hq_answers a on a.player_id = p2.id and a.qi = s.qi
        left join hq_bets b on b.player_id = p2.id
      ) x
    ) c
    where p.id = c.id;
  end if;
  update hq_players set last_gain = score - prev_score where true;
  update hq_state set phase = 'answer', updated_at = now() where id = 1;
end $$;

-- 권한: 내부 함수는 직접 못 부르게, 공개 RPC 만 열어 둔다
revoke all on function hq_open_q() from public;
revoke all on function hq_reveal() from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on function hq_open_q() from anon, authenticated;
    revoke all on function hq_reveal() from anon, authenticated;
    grant execute on function hq_join(text, uuid), hq_leave(uuid), hq_answer(uuid,int), hq_card(uuid,text), hq_bet(uuid,int),
      hq_image(int), hq_react(text), hq_view(uuid), hq_admin(text,text,jsonb) to anon, authenticated;
  end if;
end $$;
-- 예시 문항 15개. 진행자 화면 [문항 편집]에서 바꾼다. R4 사진 퀴즈 2문제는 사진과 보기를 진행자가 채워야 한다.
delete from hq_questions where true;
delete from hq_images where true;
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (0,'추억 소환','ox','2002 월드컵에서 한국은 4강에 올랐다.','[]'::jsonb,0,'4강 신화! 그날 어디서 보셨어요?',false,15,'몸풀기 갑니다! 2002년 그 여름, 다들 기억나시죠? 빨리 누를수록 점수가 높아요!','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (1,'추억 소환','mc','1988 서울 올림픽의 마스코트는?','["호돌이", "수호랑", "꿈돌이", "반다비"]'::jsonb,0,'꿈돌이는 93 대전 엑스포, 수호랑·반다비는 2018 평창이에요',false,15,'88 올림픽 때 초등학생이셨던 분 손! 마스코트 이름 기억하세요?','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (2,'추억 소환','mc','삐삐 숫자 "8282"의 뜻은?','["사랑해", "빨리빨리", "잘 자", "보고 싶어"]'::jsonb,1,'"1004"는 천사, "486"은 사랑해',false,15,'삐삐 세대 나와 주세요. 이건 손이 먼저 기억할 거예요!','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (5,'요즘 말 테스트','ox','"킹받네"는 "기분이 아주 좋다"는 뜻이다.','[]'::jsonb,1,'"열받네"를 더 세게 말한 거예요. 기분 나쁠 때 써요',false,10,'O일까요, X일까요? 단어만 보면 좋아 보이는데요…','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (6,'예능 소환','mc','"1박 2일" 복불복의 대표 벌칙 음료는?','["까나리 액젓", "홍초", "매실 원액", "사과 식초"]'::jsonb,0,'한 모금이면 바로 표정 관리 실패',false,15,'이제 예능 소환입니다. 일요일 저녁 생각나시죠?','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (7,'예능 소환','mc','"런닝맨"에서 상대를 탈락시키려면 등에 붙은 무엇을 떼야 할까?','["이름표", "번호표", "스티커", "손목 밴드"]'::jsonb,0,'이름표 뜯기, 해 본 분 계세요?',false,15,'이름표 뜯기! 오늘 회식 끝나고 해 볼까요?','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (8,'예능 소환','mc','초성 퀴즈! "ㄱㄴㅅㅌㅇ" — 2012년 전 세계가 말춤을 춘 이 노래는?','["강남스타일", "젠틀맨", "챔피언", "새"]'::jsonb,0,'유튜브 조회수 10억을 처음 넘긴 뮤직비디오예요',false,15,'신서유기 초성 퀴즈 스타일로 갑니다!','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (9,'예능 소환','mc','드라마 "응답하라 1988"의 배경이 된 동네는?','["쌍문동", "신촌", "성수동", "봉천동"]'::jsonb,0,'덕선이네 골목, 쌍문동이었죠',false,15,'응팔 정주행하신 분들은 바로 아실 거예요.','',false);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (10,'사진 퀴즈','mc','확대 사진! 이 연예인은 누구일까요?','["(이름 1)", "(이름 2)", "(이름 3)", "(이름 4)"]'::jsonb,0,'사진이 점점 작아질수록 쉬워지지만 점수는 줄어요',false,20,'화면이 점점 작아집니다. 빨리 알아볼수록 점수가 높아요!','zoom',true);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (11,'사진 퀴즈','mc','어린 시절 사진! 이 아이는 커서 어떤 연예인이 됐을까요?','["(이름 1)", "(이름 2)", "(이름 3)", "(이름 4)"]'::jsonb,0,'떡잎부터 달랐네요',false,20,'이 귀여운 아이가 누구로 자랐을까요? 사진이 점점 선명해집니다!','blur',true);
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (14,'올인 베팅','mc','1997년 IMF 때 "금 모으기 운동"으로 모인 금은 약 몇 톤?','["약 50톤", "약 120톤", "약 227톤", "약 500톤"]'::jsonb,2,'약 350만 명이 참여했어요',true,15,'마지막 문제! 지금까지 모은 점수를 걸고 역전을 노려 보세요.','',false);
-- 문제 은행. 다시 실행해도 같은 문제는 중복으로 들어가지 않고 내용만 갱신된다(문제 글 기준).
delete from hq_bank where q in ('1997년 IMF 구제금융을 신청할 당시 대통령은?','MBTI에서 "E"가 뜻하는 것은?','엑셀에서 합계를 구하는 함수는?','초성 퀴즈! "ㄱㄴㅅㅌㅇ", 2012년 전 세계가 말춤을 춘 노래는?','듀스의 멤버는 김성재와 누구?','"잘못된 만남"을 부른 가수는?','함흥냉면은 원래 비빔냉면으로 유명하다.','2018 평창 동계올림픽의 마스코트는?','"포기하면 그 순간이 바로 시합 종료예요." 슬램덩크에서 이 말을 한 사람은?','골프에서 파(Par)보다 2타 적게 치면?','100명에게 물었습니다! 회식 2차로 가장 가고 싶은 곳은?');
delete from hq_bank where cat = '노래' and media not like 'https://%';
-- 보기 순서는 여기서 한 번 섞어서 넣는다(정답이 늘 1번이 되지 않게).
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','2002 월드컵 4강전, 한국의 상대 팀은?','["터키", "스페인", "독일", "이탈리아"]'::jsonb,2,'0:1 패배. 16강 이탈리아, 8강 스페인, 3·4위전은 터키였어요','4강까지는 다 아시죠? 그럼 4강 상대는요?','2002','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','2002 월드컵 16강 이탈리아전, 연장 골든골의 주인공은?','["박지성", "설기현", "황선홍", "안정환"]'::jsonb,3,'설기현 동점골, 안정환 헤딩 골든골!','반지 키스 기억나시는 분?','2002','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','2002 월드컵 한국 대표팀 히딩크 감독의 국적은?','["독일", "네덜란드", "덴마크", "벨기에"]'::jsonb,1,'거스 히딩크, 4강 신화 뒤 명예 국민이 됐어요','히딩크 감독, 어느 나라 사람이었을까요?','2002','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','1988 서울 올림픽의 마스코트는?','["반다비", "꿈돌이", "호돌이", "수호랑"]'::jsonb,2,'꿈돌이는 93 대전 엑스포, 수호랑·반다비는 2018 평창이에요','88 올림픽 마스코트, 기억하세요?','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1993 대전 엑스포의 마스코트는?','["수호랑", "꿈돌이", "호돌이", "반다비"]'::jsonb,1,'외계에서 온 아기 요정 콘셉트였어요','수학여행으로 엑스포 다녀오신 분 손!','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','삐삐 숫자 "8282"의 뜻은?','["잘 자", "보고 싶어", "사랑해", "빨리빨리"]'::jsonb,3,'"1004"는 천사, "486"은 사랑해','삐삐 세대 나와 주세요. 손이 먼저 기억할 거예요!','pager','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','서태지와 아이들의 데뷔곡은?','["하여가", "교실 이데아", "컴백홈", "난 알아요"]'::jsonb,3,'1992년, 회오리 춤의 시작','회오리 춤 추실 수 있는 분?','seotaiji','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1995년 "귀가시계"라 불린 드라마 "모래시계"의 방송사는?','["EBS", "SBS", "MBC", "KBS"]'::jsonb,1,'방송 시간엔 거리가 텅 빌 정도였어요','이 드라마 할 땐 다들 집에 일찍 들어갔다죠?','sandglass','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"응답하라 1994"의 주무대는?','["쌍문동 골목", "대학로 극장", "신촌 하숙집", "건대 자취방"]'::jsonb,2,'신촌 하숙집, 쓰레기와 나정이','응사 보신 분들은 바로 아실 거예요.','reply','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','"응답하라 1988"의 배경이 된 동네는?','["신촌", "봉천동", "성수동", "쌍문동"]'::jsonb,3,'덕선이네 골목, 쌍문동이었죠','응팔 정주행하신 분들 손!','reply','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1994년 드라마 "마지막 승부"의 소재가 된 스포츠는?','["축구", "농구", "배구", "야구"]'::jsonb,1,'장동건·손지창, 그리고 농구 붐','"마지막 승부" 주제곡 흥얼거리실 수 있는 분?','lastgame','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','만화 "슬램덩크" 강백호의 등번호는?','["7번", "4번", "11번", "10번"]'::jsonb,3,'서태웅이 11번, 채치수가 4번이에요','농구 좀 하셨던 분들, 등번호 기억나세요?','slamdunk','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','슬램덩크 명대사 "포기하면 그 순간이 시합 종료예요"의 주인공은?','["채치수", "서태웅", "안 선생님", "강백호"]'::jsonb,2,'북산고 안 선생님의 명대사','인생 명언 하나 갑니다.','slamdunk','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'ox','싸이월드 화폐 이름은 "도토리"였다.','[]'::jsonb,0,'미니홈피 BGM 사려고 충전하셨죠?','도토리 충전해 보신 분?','cyworld','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','스타크래프트에서 "show me the money"를 입력하면?','["유닛이 무적이 된다", "건설이 바로 끝난다", "자원이 생긴다", "맵이 다 보인다"]'::jsonb,2,'PC방 시간당 1,000원이던 시절','PC방 좀 다니신 분들은 바로 아실 겁니다.','starcraft','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',3,'mc','스타크래프트 치트키 "power overwhelming"의 효과는?','["자원 획득", "빠른 건설", "맵 전체 보기", "유닛 무적"]'::jsonb,3,'"black sheep wall"은 맵 보기, "operation cwal"은 빠른 건설','이건 진짜 고수만 압니다.','starcraft','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"중꺾마"의 뜻은?','["중요한 건 꺾이지 않는 마음", "중간에 꺾으면 마이너스", "중식은 꺾어 먹어야 제맛", "중년은 꺾여도 마음은 청춘"]'::jsonb,0,'2022년 롤드컵 데프트 선수 인터뷰에서 퍼진 말이에요','요즘 말 테스트입니다. 30대는 쉽겠죠?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"스불재"의 뜻은?','["스스로 불러온 재앙", "스페셜 불금 재미", "스트레스 불태우는 재택", "스타일 불타는 재력가"]'::jsonb,0,'야근 자청했다가 후회할 때 딱이에요','야근하다 한 번쯤 써 본 말입니다.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'ox','"킹받네"는 "기분이 아주 좋다"는 뜻이다.','[]'::jsonb,1,'"열받네"를 더 세게 말한 거예요','단어만 보면 좋아 보이는데요…','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','"점메추"의 뜻은?','["점잖게 메모 추가", "점심 메뉴 추천", "점점 메말라 가는 추억", "점수 메기기 추가"]'::jsonb,1,'점심 고민될 때 단톡방에 "점메추!"','이건 우리 매일 하는 거예요.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"갓생"의 뜻은?','["갓 쓰고 사는 선비의 삶", "부지런하고 알차게 사는 삶", "신을 믿는 생활", "갓 태어난 신입의 삶"]'::jsonb,1,'"갓생 산다" = 아침 운동하고 책 읽는 그런 삶','오늘 회식은 갓생일까요?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"알잘딱깔센"의 뜻은?','["알람 잘 딱 깔고 센스 있게 기상", "알바 잘하면 딱 깔끔한 센터", "알고 보면 잘생긴 딱 깔끔한 센스남", "알아서 잘 딱 깔끔하고 센스 있게"]'::jsonb,3,'일 잘하는 사람의 정석','일 잘하는 사람의 정석!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"삼귀다"의 뜻은?','["사귀기 전 썸 타는 단계", "셋이 함께 어울림", "세 번째 사귄 사람", "삼겹살 먹으며 친해짐"]'::jsonb,0,'"사귀다"의 "사(4)"보다 하나 모자란 "삼(3)"','숫자 말장난입니다.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"뇌절"의 뜻은?','["머리가 너무 좋아 끊김", "같은 말이나 행동을 질리게 반복함", "갑자기 아이디어가 떠오름", "회의 중 졸음"]'::jsonb,1,'아재 개그 세 번째부터가 뇌절이에요','회식 자리에서 특히 조심해야 할 것!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"추구미"의 뜻은?','["추천받은 구내식당 메뉴", "추가로 구매한 미용품", "추억 속 구미호", "내가 추구하는 이미지"]'::jsonb,3,'"내 추구미는 꾸안꾸"처럼 써요','이건 MZ 고수용입니다.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"어쩔티비"의 뜻은?','["어쩌다 TV 출연", "어쩌라고, 가서 TV나 봐", "어쩔 수 없이 TV 시청", "어쩐지 TV가 재밌더라"]'::jsonb,1,'"저쩔티비"로 받아치면 고수','이 말 들으면 킹받는 분들 계시죠?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"무지성"의 뜻은?','["무지개처럼 다양함", "깊이 생각하지 않고 그냥 함", "지성이 넘쳐흐름", "성실하게 무조건 함"]'::jsonb,1,'"무지성 결제" 같은 데 써요','이 문제는 무지성으로 찍지 마세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','MBTI에서 "T"가 뜻하는 것은?','["직관형", "감정형", "판단형", "사고형"]'::jsonb,3,'"너 T야?" = 공감보다 해결책부터 말하는 사람','"너 T야?" 들어 보신 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','"1박 2일" 복불복의 대표 벌칙 음료는?','["까나리 액젓", "홍초", "사과 식초", "매실 원액"]'::jsonb,0,'한 모금이면 바로 표정 관리 실패','일요일 저녁 생각나시죠?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','"런닝맨"에서 상대를 탈락시키려면 등에 붙은 무엇을 떼야 할까?','["이름표", "번호표", "스티커", "손목 밴드"]'::jsonb,0,'이름표 뜯기, 해 본 분?','오늘 회식 끝나고 해 볼까요?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㄱㄴㅅㅌㅇ", 2012년 전 세계를 휩쓴 이 노래는?','["챔피언", "젠틀맨", "새", "강남스타일"]'::jsonb,3,'유튜브 조회수 10억을 처음 넘긴 뮤직비디오','신서유기 초성 퀴즈 스타일로 갑니다!','chosung','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㅁㅎㄷㅈ", 토요일 저녁을 책임졌던 이 예능은?','["무릎팍도사", "무한도전", "미운 우리 새끼", "무엇이든 물어보살"]'::jsonb,1,'"무모한 도전"에서 시작했어요','초성만 보고 맞혀 보세요!','chosung','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㄴㅁㅎㄴ", 유재석의 부캐들이 탄생한 이 예능은?','["냉장고를 부탁해", "나 혼자 산다", "놀라운 토요일", "놀면 뭐하니?"]'::jsonb,3,'유산슬, 유두래곤, 지미유의 고향','부캐 부자 유재석!','chosung','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"무한도전" 마지막 회가 방송된 해는?','["2018년", "2017년", "2016년", "2019년"]'::jsonb,0,'2018년 3월, 13년 만의 마무리','무도 마지막 회, 보면서 우신 분?','muhan','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"무한도전" 무한상사에서 유재석의 직급은?','["사장", "과장", "부장", "대리"]'::jsonb,2,'유 부장, 박 차장, 정 과장…','우리 회사 얘기 같은 그 콩트!','muhan','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"놀면 뭐하니?"에서 유재석의 트로트 가수 이름은?','["유고스타", "지미유", "유산슬", "유두래곤"]'::jsonb,2,'유고스타는 드러머, 유두래곤은 싹쓰리, 지미유는 제작자','"합정역 5번 출구" 아시는 분?','yoo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',3,'mc','다음 중 "싹쓰리" 멤버가 아닌 사람은?','["유재석", "이효리", "엄정화", "비"]'::jsonb,2,'엄정화는 환불원정대 멤버예요','2020년 여름을 쓸어 담은 그 그룹!','yoo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',3,'mc','다음 중 "환불원정대" 멤버가 아닌 사람은?','["엄정화", "화사", "선미", "제시"]'::jsonb,2,'엄정화·이효리·제시·화사, 제작자는 지미유','언니들의 그 그룹!','yoo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','"전국노래자랑"을 34년 동안 진행한 국민 MC는?','["송해", "이상벽", "허참", "임성훈"]'::jsonb,0,'"전국~ 노래자랑!"','일요일 낮 12시 10분의 그분!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"가족오락관"을 오래 진행한 MC는?','["이덕화", "송해", "주병진", "허참"]'::jsonb,3,'"몇 대 몇!" 하던 그분','고요 속의 외침, 기억나세요?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"오징어 게임" 첫 번째 게임은?','["무궁화 꽃이 피었습니다", "딱지치기", "줄다리기", "구슬치기"]'::jsonb,0,'딱지치기는 게임 전 모집할 때 나왔어요','영희 인형 기억나시죠?','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"오징어 게임" 주인공 성기훈의 참가 번호는?','["456번", "067번", "218번", "001번"]'::jsonb,0,'1번은 오일남, 67번 강새벽, 218번 조상우','마지막 번호였죠!','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','드라마 "더 글로리"에서 복수를 준비하는 주인공 이름은?','["문동은", "전재준", "박연진", "하도영"]'::jsonb,0,'"연진아~"','"멋지다, 연진아!" 아시는 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','10원짜리 동전에 새겨진 탑은?','["미륵사지 석탑", "첨성대", "다보탑", "석가탑"]'::jsonb,2,'불국사 다보탑이에요','지갑에 10원짜리 있는 분, 보지 마세요!','money','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','1만 원권 뒷면에 그려진 것은?','["매화", "다보탑", "혼천의", "거북선"]'::jsonb,2,'조선의 천체 관측기구, 혼천의','지금 지갑 꺼내면 반칙입니다!','money','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','우리나라 최초의 고속도로는?','["영동고속도로", "호남고속도로", "경인고속도로", "경부고속도로"]'::jsonb,2,'1968년 12월, 서울~인천 구간 개통','드라이브 좋아하시는 분들!','highway','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','골프에서 파(Par)보다 1타 적게 치면?','["버디", "이글", "알바트로스", "보기"]'::jsonb,0,'1타 많으면 보기예요','주말 골퍼분들 나오세요!','golf','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','바둑판의 가로·세로 줄 수는?','["21줄", "17줄", "15줄", "19줄"]'::jsonb,3,'19×19 = 361개의 교차점','"응답하라 1988" 택이를 떠올려 보세요.','baduk','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','한국 프로야구가 출범한 해는?','["1982년", "1979년", "1988년", "1985년"]'::jsonb,0,'"어린이에게 꿈을, 젊은이에게 낭만을"','야구팬들 준비되셨나요?','baseball','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','야구에서 "사이클링 히트"란?','["한 경기 무안타", "한 경기 단타·2루타·3루타·홈런", "3연타석 홈런", "한 이닝 타자 일순"]'::jsonb,1,'KBO에서도 손에 꼽을 만큼 드문 기록','야구 고수만 아는 용어!','baseball','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',1,'mc','마라톤 풀코스의 거리는?','["42.195km", "40km", "45km", "42km"]'::jsonb,0,'1908년 런던 올림픽에서 처음 쓰인 거리예요','회식 다음 날 아침 조깅 하실 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','월드컵 최다 우승국은?','["브라질", "이탈리아", "독일", "아르헨티나"]'::jsonb,0,'브라질 5회 우승','축구 좋아하시는 분들 나오세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','올림픽 오륜기에 없는 색은?','["초록", "노랑", "파랑", "보라"]'::jsonb,3,'파랑·노랑·검정·초록·빨강, 그리고 흰 바탕','오륜기 떠올려 보세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'ox','라거 맥주는 비교적 낮은 온도에서 하면발효로 만든다.','[]'::jsonb,0,'에일은 상면발효, 라거는 하면발효','맥주 한 잔 드시면서 풀어 보세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'ox','"샴페인"은 프랑스 상파뉴 지역의 이름에서 왔다.','[]'::jsonb,0,'원칙적으로 상파뉴산만 샴페인이라 불러요','건배 전에 한 문제!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','국보 1호로 불렸던 문화재는?','["흥인지문", "석굴암", "훈민정음", "숭례문"]'::jsonb,3,'2021년부터 지정 번호는 없어졌어요','남대문 하면 떠오르는 그것!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"너에게로 또다시"를 부른 가수는?','["이승환", "변진섭", "윤종신", "신승훈"]'::jsonb,1,'"발라드의 황태자" 변진섭의 대표곡','노래방 단골곡 하나 갑니다!','byun','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','신승훈의 데뷔곡은?','["I Believe", "처음 그 느낌처럼", "보이지 않는 사랑", "미소 속에 비친 그대"]'::jsonb,3,'1990년, 발라드 황제의 시작','발라드 황제의 첫 곡은?','shinseunghun','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','H.O.T.의 데뷔곡은?','["캔디", "행복", "빛", "전사의 후예"]'::jsonb,3,'1996년 데뷔. "캔디"는 그다음 히트곡','1세대 아이돌 갑니다!','idol1','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','god의 데뷔곡은?','["촛불하나", "길", "거짓말", "어머님께"]'::jsonb,3,'"어머님은 짜장면이 싫다고 하셨어"','짜장면 하면 떠오르는 그 노래!','idol1','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','S.E.S.의 데뷔곡은?','["꿈을 모아서", "Dreams Come True", "Just A Feeling", "I''m Your Girl"]'::jsonb,3,'1997년 데뷔','1세대 걸그룹입니다!','idol2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','핑클의 데뷔곡은?','["블루레인", "Now", "영원한 사랑", "내 남자친구에게"]'::jsonb,0,'1998년 데뷔, 효리·주현·유리·진','핑클 팬클럽 출신 계세요?','idol2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"해변의 여인"을 부른 그룹은?','["쿨", "터보", "룰라", "클론"]'::jsonb,0,'여름 하면 쿨!','여름 노래의 정석!','summer','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"꿍따리 샤바라"를 부른 그룹은?','["쿨", "듀스", "클론", "룰라"]'::jsonb,2,'구준엽·강원래','다 같이 꿍따리 샤바라~','clon','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"날개 잃은 천사"를 부른 그룹은?','["룰라", "터보", "쿨", "R.ef"]'::jsonb,0,'1995년 대히트, 룰라 전성기!','룰라 춤 기억나세요?','roo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"나를 돌아봐", "여름 안에서"를 부른 2인조는?','["지누션", "듀스", "클론", "쿨"]'::jsonb,1,'이현도·김성재의 힙합 듀오','힙합 1세대!','deux','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',3,'mc','다음 중 서태지와 아이들 멤버가 아닌 사람은?','["이주노", "서태지", "이현도", "양현석"]'::jsonb,2,'이현도는 듀스 멤버예요','이건 헷갈리실걸요?','deux','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','015B의 대표곡은?','["슬픈 언약식", "아주 오래된 연인들", "미소 속에 비친 그대", "너에게로 또다시"]'::jsonb,1,'정석원·장호일의 프로젝트 그룹, 1990년 데뷔','공일오비 하면 이 노래!','015b','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','김광석의 노래가 아닌 것은?','["이등병의 편지", "서른 즈음에", "사랑했지만", "너에게로 또다시"]'::jsonb,3,'"너에게로 또다시"는 변진섭 노래예요','노래방 단골곡 후보!','kks','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',3,'mc','이문세의 "광화문 연가"를 작곡한 사람은?','["윤상", "이영훈", "김현철", "유재하"]'::jsonb,1,'이문세 명곡 대부분을 만든 작곡가','진짜 음악 애호가만 아는 문제!','lms','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','"ASAP"의 뜻은?','["As Simple As Possible", "As Soon As Possible", "After Sales After Purchase", "All Staff All Present"]'::jsonb,1,'"가능한 한 빨리"인데, 보통은 "지금 당장"','업무 메일 단골 단어!','asap','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','이메일의 "CC"는 무엇의 줄임말?','["Carbon Copy", "Common Contact", "Central Copy", "Copy Check"]'::jsonb,0,'먹지(카본지)로 복사하던 시절에서 온 말. BCC는 숨은 참조','매일 쓰는 참조, 원래 뜻은요?','email','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','이메일에서 다른 수신자에게 보이지 않게 넣는 것은?','["전달(FW)", "숨은 참조(BCC)", "회신(RE)", "참조(CC)"]'::jsonb,1,'BCC = Blind Carbon Copy','실수하면 큰일 나는 그것!','email','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','근로기준법상 1주 최대 근로시간(연장근로 포함)은?','["40시간", "52시간", "60시간", "48시간"]'::jsonb,1,'기본 40시간 + 연장 12시간','칼퇴 요정들 주목!','worklaw','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','입사 1년 미만 직원이 한 달 개근하면 생기는 연차는?','["2일", "없음", "1일", "0.5일"]'::jsonb,2,'1년 미만은 한 달 개근마다 1일씩 생겨요','막내들 이거 꼭 아세요!','worklaw','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','엑셀에서 조건에 맞는 값만 더하는 함수는?','["COUNTIF", "VLOOKUP", "SUMIF", "SUM"]'::jsonb,2,'=SUMIF(범위, 조건, 합계범위)','엑셀 장인 나와 주세요!','excel','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','엑셀 함수 VLOOKUP의 "V"가 뜻하는 것은?','["Value", "Vertical", "Variable", "Visual"]'::jsonb,1,'세로 방향으로 찾는다는 뜻. 가로는 HLOOKUP','엑셀 고수 판별 문제!','excel','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','파워포인트 슬라이드 쇼를 처음부터 시작하는 단축키는?','["Ctrl+P", "F12", "F1", "F5"]'::jsonb,3,'Shift+F5는 현재 슬라이드부터','발표 직전에 꼭 필요한 그 키!','ppt','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','윈도우에서 자리 비울 때 화면을 잠그는 단축키는?','["윈도우 키 + D", "Ctrl + L", "윈도우 키 + L", "Alt + F4"]'::jsonb,2,'보안 점검 때 단골 지적 사항!','자리 비울 때 꼭 누르세요!','winkey','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','"KPI"의 "K"는?','["Key", "Knowledge", "Korea", "Keep"]'::jsonb,0,'Key Performance Indicator, 핵심 성과 지표','평가 시즌 생각나시죠?','kpi','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','회사에서 말하는 "R&R"의 뜻은?','["보상과 승진", "규칙과 규정", "역할과 책임", "보고와 결재"]'::jsonb,2,'Roles and Responsibilities','"R&R 정리해서 주세요"의 그 R&R!','rnr','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','"OKR"의 "O"가 뜻하는 것은?','["Output", "Operations", "Overtime", "Objectives"]'::jsonb,3,'Objectives and Key Results','요즘 많이 쓰는 목표 관리 방식!','kpi','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','소주 "참이슬"을 만드는 회사는?','["무학", "하이트진로", "보해양조", "롯데칠성"]'::jsonb,1,'"처음처럼"은 롯데칠성','잔 비우기 전에 한 문제!','soju','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','부대찌개로 유명한 도시는?','["춘천", "의정부", "전주", "안동"]'::jsonb,1,'의정부 부대찌개 거리','술안주로도 최고!','foodcity','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',1,'mc','닭갈비로 유명한 도시는?','["춘천", "안동", "전주", "통영"]'::jsonb,0,'춘천 닭갈비, 막국수까지 한 세트','쉬운 문제 하나 드립니다!','foodcity','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'ox','함흥냉면은 보통 비빔(회)냉면으로 즐긴다.','[]'::jsonb,0,'함흥은 비빔(회)냉면, 평양은 물냉면','냉면파 손!','naengmyeon','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','손흥민이 프리미어리그 득점왕에 오른 시즌은?','["2019-20", "2022-23", "2020-21", "2021-22"]'::jsonb,3,'23골로 공동 득점왕, 아시아 선수 최초','축구 좋아하시는 분들 나오세요!','son','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','박찬호가 메이저리그에 처음 입단한 팀은?','["뉴욕 양키스", "LA 다저스", "텍사스 레인저스", "샌디에이고 파드리스"]'::jsonb,1,'1994년 다저스로 데뷔','새벽에 박찬호 경기 보신 분?','mlb','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',1,'mc','김연아가 밴쿠버 올림픽에서 금메달을 딴 해는?','["2014년", "2006년", "2010년", "2008년"]'::jsonb,2,'당시 세계 기록 228.56점','그날 다 같이 울었던 그 경기!','yuna','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','박세리가 연못에 맨발로 들어가 샷을 한 US여자오픈 우승은 몇 년?','["2002년", "1996년", "1998년", "2000년"]'::jsonb,2,'IMF 시절 온 국민에게 힘을 준 장면','맨발 투혼, 기억하시죠?','golf','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','차범근이 활약한 독일 프로축구 리그는?','["라리가", "분데스리가", "세리에 A", "프리미어리그"]'::jsonb,1,'"차붐", 프랑크푸르트와 레버쿠젠','레전드 중의 레전드!','bundes','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','2002 월드컵 응원 "대~한민국!" 뒤에 치는 박수는 몇 번?','["6번", "4번", "5번", "3번"]'::jsonb,2,'짝짝 짝 짝짝!','다 같이 한번 해 볼까요?','2002','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','국내에 처음 정식 출시된 아이폰은?','["아이폰 4", "아이폰 3G", "1세대 아이폰", "아이폰 3GS"]'::jsonb,3,'2009년 11월 KT로 출시','스마트폰 처음 산 날 기억나세요?','iphone','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','카카오톡이 처음 출시된 해는?','["2010년", "2014년", "2012년", "2008년"]'::jsonb,0,'문자 요금 아끼던 그 시절','단톡방의 시작!','kakao','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"포켓몬 GO" 열풍으로 사람들이 속초로 몰려간 해는?','["2014년", "2020년", "2016년", "2018년"]'::jsonb,2,'출시 초기 국내에선 속초 일대만 됐어요','속초 가 보신 분 손!','pokemon','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','2018 평창 동계올림픽(패럴림픽 제외)의 마스코트는?','["호돌이", "꿈돌이", "반다비", "수호랑"]'::jsonb,3,'반다비는 패럴림픽 마스코트','평창 하면 떠오르는 하얀 호랑이!','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','BTS가 데뷔한 해는?','["2015년", "2013년", "2017년", "2011년"]'::jsonb,1,'"No More Dream"으로 데뷔','아미 계세요?','bts','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','BTS가 미국 빌보드 핫100에서 처음 1위를 한 곡은?','["Fake Love", "DNA", "Dynamite", "Butter"]'::jsonb,2,'2020년, 한국 가수 최초','빌보드 1위의 그 곡!','bts','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','영화 "기생충"이 아카데미 작품상을 받은 해는?','["2019년", "2020년", "2021년", "2018년"]'::jsonb,1,'비영어 영화 최초의 작품상','"오스카는 로컬 영화제" 명언!','parasite','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',3,'mc','국내 개봉 영화 역대 관객 수 1위는?','["명량", "국제시장", "극한직업", "신과함께-죄와 벌"]'::jsonb,0,'2014년 개봉, 약 1,761만 명','영화 좋아하시는 분들!','boxoffice','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"애기야, 가자!"라는 명대사가 나온 드라마는?','["풀하우스", "미안하다 사랑한다", "파리의 연인", "내 이름은 김삼순"]'::jsonb,2,'2004년 박신양·김정은','이 대사 따라 해 보신 분?','drama2000','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"오징어 게임" 시즌 1이 공개된 해는?','["2021년", "2019년", "2020년", "2022년"]'::jsonb,0,'넷플릭스 전 세계 1위','달고나 뽑기 해 보신 분?','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 점심 메뉴로 가장 무난한 것은?','["김치찌개", "돈가스", "국밥", "샐러드"]'::jsonb,null,'점메추는 이걸로!','남들이 뭘 고를지 맞히세요!','s2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 월요일 아침 출근하면 가장 먼저 하는 일은?','["커피 사기", "메일 확인", "한숨 쉬기", "주말 얘기하기"]'::jsonb,null,'다들 비슷하죠?','가장 많은 사람이 고른 답이 정답!','s3','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 회사에서 가장 듣기 싫은 말은?','["잠깐 얘기 좀 할까?", "이거 급한데…", "내일까지 될까?", "다시 해 볼까?"]'::jsonb,null,'공감 백 배','오늘만큼은 솔직하게!','s4','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 로또 1등에 당첨되면 회사는?','["바로 퇴사", "조용히 계속 다닌다", "1년 뒤 퇴사", "부서 회식부터 쏜다"]'::jsonb,null,'다들 솔직하게!','정답은 여러분 손에!','s5','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 치킨 하면?','["후라이드", "양념", "간장", "반반"]'::jsonb,null,'치킨은 진리','국민 투표 갑니다!','s6','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 탕수육은?','["부먹", "찍먹", "아무거나", "탕수육 안 먹음"]'::jsonb,null,'영원한 논쟁','부먹 찍먹, 오늘 결판!','s7','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 여름휴가로 가장 가고 싶은 곳은?','["바다", "산", "해외", "집"]'::jsonb,null,'휴가 계획 세우셨어요?','다수결로 맞혀 보세요!','s8','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 숫자 하나를 고르세요. 가장 적게 고른 숫자가 정답!','["1", "2", "3", "4"]'::jsonb,null,'남들과 반대로 가야 이깁니다','일본 예능에서 온 심리 게임! 남들이 안 고를 걸 고르세요.','m1','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 과일이 정답!','["사과", "바나나", "딸기", "두리안"]'::jsonb,null,'뻔한 선택은 위험해요!','다들 두리안 고를 것 같죠? 그럼 반대로!','m2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 색이 정답!','["빨강", "파랑", "노랑", "초록"]'::jsonb,null,'심리전의 승자는?','눈치 싸움 시작합니다!','m3','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 술이 정답!','["소주", "맥주", "막걸리", "와인"]'::jsonb,null,'오늘 소수파는 누구?','술자리에서 하는 눈치 게임!','m4','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 요일이 정답!','["월요일", "수요일", "금요일", "일요일"]'::jsonb,null,'남들이 피할 요일을 골랐어야죠!','눈치 싸움 2라운드!','m5','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','2009년 "Gee"를 부른 그룹은?','["2NE1", "소녀시대", "카라", "원더걸스"]'::jsonb,1,'"Gee Gee Gee Gee baby baby"','2000년대 걸그룹 갑니다!','snsd','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','2007년 "Tell Me"로 전국에 춤 열풍을 일으킨 그룹은?','["카라", "티아라", "소녀시대", "원더걸스"]'::jsonb,3,'"텔미 텔미 테테테테테 텔미"','이 춤 추실 수 있는 분?','wondergirls','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','동방신기의 데뷔곡은?','["주문 (MIROTIC)", "풍선", "Rising Sun", "HUG"]'::jsonb,3,'2004년 데뷔','2000년대 아이돌 대표 주자!','tvxq','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"가시"(2005)를 부른 밴드는?','["부활", "버즈", "YB", "넬"]'::jsonb,1,'노래방 고음 도전곡의 단골','노래방에서 목 나가던 그 노래!','buzz','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"돌아와요 부산항에"를 부른 가수는?','["송대관", "남진", "나훈아", "조용필"]'::jsonb,3,'가왕 조용필의 대표곡','세대 불문 명곡!','choyongpil','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"슈퍼스타K2"(2010)의 우승자는?','["존박", "강승윤", "장재인", "허각"]'::jsonb,3,'오디션 열풍의 시작','오디션 프로그램 좋아하셨던 분?','superstark','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','드라마 "대장금"(2003)에서 장금 역을 맡은 배우는?','["고현정", "전도연", "이영애", "김혜수"]'::jsonb,2,'한류 초기의 대표작','"홍시 맛이 나서 홍시라 생각했사온데"','janggeum','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','"나 혼자 산다"를 방송하는 방송사는?','["SBS", "KBS", "tvN", "MBC"]'::jsonb,3,'금요일 밤의 그 프로','쉬운 문제 하나!','nahonja','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','드라마 "꽃보다 남자"(2009)에서 구준표 역을 맡은 배우는?','["김범", "김현중", "김준", "이민호"]'::jsonb,3,'F4 신드롬','F4 기억하세요?','boysoverflowers','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','드라마 "사랑이 뭐길래"(1991)에서 "대발이" 역을 맡은 배우는?','["최수종", "최민수", "차인표", "이덕화"]'::jsonb,1,'시청률 60%를 넘긴 국민 드라마','50대 선배님들의 국민 드라마!','daebal','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1986년 아시안게임이 열린 도시는?','["서울", "베이징", "부산", "도쿄"]'::jsonb,0,'88 올림픽 2년 전','88 올림픽 직전의 큰 대회!','asiangames','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 회식 1차 메뉴로 최고는?','["삼겹살", "회", "소고기", "치킨"]'::jsonb,null,'다음 회식 메뉴는 이걸로!','오늘 메뉴 만족하셨나요?','s9','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 출근길에 가장 많이 하는 것은?','["음악 듣기", "유튜브 보기", "잠", "뉴스 보기"]'::jsonb,null,'출근길 풍경 그대로','다들 비슷하겠죠?','s10','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 주말에 가장 많이 하는 것은?','["낮잠", "운동", "외출", "집안일·육아"]'::jsonb,null,'주말은 짧다','주말 얘기 나오면 다들 웃죠?','s11','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 가장 받고 싶은 회사 복지는?','["재택근무", "보너스", "휴가 추가", "점심 지원"]'::jsonb,null,'인사팀 보고 있나요?','인사팀에 전달하겠습니다!','s12','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 커피가 정답!','["아메리카노", "라떼", "바닐라라떼", "아이스티"]'::jsonb,null,'카페 주문도 심리전','눈치 싸움 갑니다!','m6','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 계절이 정답!','["봄", "여름", "가을", "겨울"]'::jsonb,null,'심리전의 승자는?','남들이 안 고를 계절은?','m7','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 동물이 정답!','["강아지", "고양이", "토끼", "햄스터"]'::jsonb,null,'반려동물 심리전','눈치껏 골라 보세요!','m8','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 숫자가 정답!','["5", "6", "7", "8"]'::jsonb,null,'숫자 심리전 2탄','이번엔 5부터 8까지!','m9','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 편의점이 정답!','["GS25", "CU", "세븐일레븐", "이마트24"]'::jsonb,null,'퇴근길 편의점 심리전','남들이 안 갈 편의점은?','m10','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','카카오톡이 처음 출시된 해는?','["2010년", "2014년", "2012년", "2008년"]'::jsonb,0,'2010년 3월 출시','마지막 문제! 30대에게 유리한 역전 찬스!','kakao','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','영화 "기생충"이 아카데미 작품상을 받은 해는?','["2019년", "2020년", "2021년", "2018년"]'::jsonb,1,'비영어 영화 최초','마지막 문제! 점수를 걸고 갑니다.','parasite','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','인천국제공항이 문을 연 해는?','["2003년", "1998년", "2001년", "2005년"]'::jsonb,2,'2001년 3월 개항','마지막 문제! 걸 만큼 걸어 보세요.','airport','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','청계천 복원 공사가 끝나 개통된 해는?','["2007년", "2005년", "2002년", "2010년"]'::jsonb,1,'2005년 10월 개통','마지막 문제! 올인하실 분?','cheonggye','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','2018 평창 동계올림픽이 열린 달은?','["3월", "2월", "12월", "1월"]'::jsonb,1,'2018년 2월 9~25일','마지막 문제! 역전의 기회!','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["해변의 여인", "바다의 왕자", "운명", "애상"]'::jsonb,0,'쿨 「해변의 여인」(1997)','노래 틀게요! 앞부분만 듣고 맞혀 보세요.','m_cool','https://youtu.be/x28aE-d2chY','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["행복", "전사의 후예", "빛", "캔디"]'::jsonb,3,'H.O.T. 「캔디」(1996)','1세대 아이돌 노래!','idol1','https://youtu.be/BaQDN_Ex9L4','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["길", "어머님께", "촛불하나", "거짓말"]'::jsonb,1,'god 「어머님께」(1999)','짜장면이 싫다고 하셨어~','idol2','https://youtu.be/6H_IilsR6Fo','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["Nobody", "So Hot", "Tell Me", "Irony"]'::jsonb,2,'원더걸스 「Tell Me」(2007)','이 노래 나오면 다들 손 흔드시죠?','wondergirls','https://youtu.be/0wX6er00xrE','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["다시 만난 세계", "Gee", "소원을 말해봐", "Oh!"]'::jsonb,1,'소녀시대 「Gee」(2009)','2000년대 걸그룹 대표곡!','snsd','https://youtu.be/qizghQs4K6E','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["우리는", "굴레를 벗어나", "여름 안에서", "나를 돌아봐"]'::jsonb,2,'듀스 「여름 안에서」(1994)','여름 노래 하나 더!','m_deux','https://youtu.be/_HsRbUaVw5c','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',1,'mc','🎵 지금 나오는 노래의 제목은?','["강남스타일", "챔피언", "젠틀맨", "새"]'::jsonb,0,'싸이 「강남스타일」(2012)','이건 다들 아시죠?','chosung','https://youtu.be/9bZkp7q19f0','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["Dynamite", "DNA", "Fake Love", "Butter"]'::jsonb,0,'BTS 「Dynamite」(2020)','30대 막내들 차례!','bts','https://youtu.be/OiMWFojB9Ok','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["나에게로 떠나는 여행", "겁쟁이", "남자를 몰라", "가시"]'::jsonb,3,'버즈 「가시」(2005)','노래방 고음 도전곡!','buzz','https://youtu.be/KlIzxf3ViLY','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["머피의 법칙", "미녀와 야수", "런 투 유", "DOC와 춤을"]'::jsonb,3,'DJ DOC 「DOC와 춤을」(1997)','젓가락 행진곡 춤 준비!','m_doc','https://youtu.be/tV4PQOGJo3U','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["도시의 법칙", "꿍따리 샤바라", "초련", "난"]'::jsonb,1,'클론 「꿍따리 샤바라」(1996)','다 같이 꿍따리 샤바라!','clon','https://youtu.be/lJqqvP4lUb8','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🧟 🚆 💨 이 영화는?','["부산행", "반도", "킹덤", "지금 우리 학교는"]'::jsonb,0,'공유 주연, 2016년 천만 영화','이모지만 보고 맞혀 보세요!','e_busan','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🦑 🎮 💰 이 드라마는?','["머니게임", "더 글로리", "D.P.", "오징어 게임"]'::jsonb,3,'456억을 건 생존 게임','이건 쉽죠?','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🍗 🚔 🕵️ 이 영화는?','["범죄도시", "베테랑", "투캅스", "극한직업"]'::jsonb,3,'"지금까지 이런 맛은 없었다"','치킨 냄새 나는 영화!','e_chicken','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🐋 ⚖️ 👩‍💼 이 드라마는?','["슬기로운 의사생활", "빈센조", "이상한 변호사 우영우", "비밀의 숲"]'::jsonb,2,'"우영우, 거꾸로 해도 우영우"','고래 좋아하는 그 변호사!','e_woo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🪂 🇰🇵 ❤️ 이 드라마는?','["미스터 션샤인", "태양의 후예", "사랑의 불시착", "도깨비"]'::jsonb,2,'패러글라이딩 사고로 북한에 불시착','현빈·손예진의 그 드라마!','e_crash','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🗡️ 👰 🍂 이 드라마는?','["킹덤", "도깨비", "호텔 델루나", "구미호뎐"]'::jsonb,1,'"날이 좋아서, 날이 좋지 않아서…"','공유·김고은의 그 드라마!','e_goblin','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 👻 🏨 🌙 이 드라마는?','["호텔 델루나", "도깨비", "오 나의 귀신님", "주군의 태양"]'::jsonb,0,'아이유·여진구, 귀신 전용 호텔','이번엔 귀신 호텔!','e_delluna','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🏚️ ⬇️ 🪨 💸 이 영화는?','["올드보이", "살인의 추억", "버닝", "기생충"]'::jsonb,3,'반지하, 그리고 수석','아카데미 그 영화!','parasite','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',3,'mc','이모지 퀴즈! 🍲 👑 👩‍🍳 이 드라마는?','["동이", "대장금", "상도", "허준"]'::jsonb,1,'"홍시 맛이 나서 홍시라 생각한 것이온데"','50대 선배님들 유리!','janggeum','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㄴ ㅎㅈ ㅅㄷ" 금요일 밤 이 예능은?','["놀면 뭐하니?", "남자의 자격", "나 혼자 산다", "냉장고를 부탁해"]'::jsonb,2,'무지개 회원들','초성만 보고 맞혀 보세요!','chosung2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㅅㄹㅇ ㅂㅅㅊ" 이 드라마는?','["시를 잊은 그대에게", "쌈, 마이웨이", "사랑의 불시착", "사랑의 온도"]'::jsonb,2,'현빈·손예진','드라마 초성 갑니다!','e_crash','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㅇㄷㅎㄹ 1988" 쌍문동 골목 드라마는?','["우리들의 블루스", "응급남녀", "은밀하게 위대하게", "응답하라 1988"]'::jsonb,3,'덕선이, 택이, 정환이','이건 너무 쉬운가요?','reply','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 짜장면 vs 짬뽕?','["짜장면", "짬뽕", "볶음밥", "짬짜면"]'::jsonb,null,'평생의 고민','중국집 영원한 논쟁!','s13','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 민트초코, 어떻게 생각하세요?','["최고의 맛", "치약 맛", "가끔은 괜찮다", "먹어 본 적 없다"]'::jsonb,null,'민초단 vs 반민초단','민초단 손 들어 보세요!','s14','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 술 마신 다음 날 해장 메뉴는?','["국밥", "라면", "콩나물국", "커피 한 잔"]'::jsonb,null,'내일 아침 메뉴는 정해졌네요','내일을 위한 질문!','s15','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 하나만 고른다면 갖고 싶은 초능력은?','["순간이동", "투명인간", "시간 멈추기", "마음 읽기"]'::jsonb,null,'출퇴근엔 순간이동이죠','상상만 해도 즐거운 질문!','s16','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 노래방 첫 곡으로 고르는 장르는?','["발라드", "댄스", "트로트", "안 부르고 탬버린"]'::jsonb,null,'탬버린 담당 꼭 있죠','노래방 가면 다들 뭐부터?','s17','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 무인도에 딱 하나만 가져간다면?','["스마트폰", "라면 한 박스", "맥가이버 칼", "친한 친구"]'::jsonb,null,'배터리는 어쩌시려고요','생존 본능 테스트!','s18','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 라면이 정답!','["신라면", "진라면", "너구리", "짜파게티"]'::jsonb,null,'라면 심리전','다들 신라면 고를까요?','m11','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 나라가 정답!','["일본", "미국", "프랑스", "몽골"]'::jsonb,null,'여행지 심리전','몽골이 정답일 것 같죠?','m12','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 알파벳이 정답!','["A", "B", "C", "D"]'::jsonb,null,'완전 운? 아니면 심리전?','눈치 싸움 끝판왕!','m13','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 표정이 정답!','["😀", "😭", "😡", "😴"]'::jsonb,null,'오늘 기분 심리전','지금 내 기분 말고, 남들이 안 고를 표정!','m14','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["현명한 선택", "헤어지는 중입니다", "Tears", "보낼 수밖에 없는 난"]'::jsonb,2,'소찬휘 「Tears」(2000), 전설의 고음','노래방 고음 끝판왕!','m_tears','https://youtu.be/jhy-MexJiuA','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["빙고", "버스 안에서", "도시 탈출", "슬픈 언약식"]'::jsonb,1,'자자 「버스 안에서」(1996)','다 같이 박수!','m_zaza','https://youtu.be/sZ0e2k-AuxA','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["실연", "파란", "비몽", "순정"]'::jsonb,3,'코요태 「순정」(1999)','코요태 하면 이 노래!','m_koyote','https://youtu.be/CHiizjoys1Q','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["자옥아", "황진이", "빈 잔", "무조건"]'::jsonb,3,'박상철 「무조건」(2005)','트로트 한 곡 갑니다!','m_trot','https://youtu.be/G_KNxk_q8PU','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["하루하루", "마지막 인사", "붉은 노을", "거짓말"]'::jsonb,3,'빅뱅 「거짓말」(2007)','2000년대 길거리 BGM!','m_bigbang','https://youtu.be/Y4RmVcKav9Q','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["Hype Boy", "Ditto", "Attention", "OMG"]'::jsonb,0,'뉴진스 「Hype Boy」(2022)','30대 막내들 차례!','m_newjeans','https://youtu.be/ghrlZIMDzbM','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','1997년 IMF 때 "금 모으기 운동"으로 모인 금은 약 몇 톤?','["약 227톤", "약 120톤", "약 500톤", "약 50톤"]'::jsonb,0,'약 350만 명이 참여했어요','마지막 문제! 지금까지 모은 점수를 걸고 역전을 노려 보세요.','imf','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','경부고속도로가 개통된 해는?','["1970년", "1973년", "1977년", "1968년"]'::jsonb,0,'1968년 착공, 1970년 7월 개통','마지막 문제! 점수를 걸고 갑니다.','highway','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','여의도 63빌딩이 완공된 해는?','["1988년", "1992년", "1981년", "1985년"]'::jsonb,3,'당시 국내 최고층(높이 약 249m)','마지막 문제! 올인하실 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','KTX가 처음 개통한 해는?','["2000년", "2002년", "2007년", "2004년"]'::jsonb,3,'2004년 4월 경부선·호남선 개통','마지막 문제! 걸 만큼 걸어 보세요.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','한국 프로야구 원년(1982년) 우승팀은?','["MBC 청룡", "삼성 라이온즈", "OB 베어스", "해태 타이거즈"]'::jsonb,2,'한국시리즈에서 삼성을 꺾었어요','마지막 문제! 야구팬의 역전 찬스!','baseball','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','2011년쯤 "등골 브레이커"라 불린 패딩 브랜드는?','["디스커버리", "몽클레어", "캐나다구스", "노스페이스"]'::jsonb,3,'부모님 등골을 휘게 한다고 붙은 별명','이거 입으면 반에서 서열이 정해졌죠','padding','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','학교 앞 문방구 과자 "아폴로"는 어떤 모양?','["빨대", "동전", "반지", "막대 사탕"]'::jsonb,0,'빨대 속 젤리를 쭉 빨아 먹었죠','50원이면 행복했던 시절','apollo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',1,'mc','학교 컴퓨터실의 대표 타자 연습 프로그램은?','["알타자", "한컴타자연습", "키보드 마스터", "타자왕"]'::jsonb,1,'"산성비" 게임으로 단어 받아치기!','산성비 최고 단계 가 본 사람?','typing','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','셀카 "얼짱 각도"는 어디서 찍는 각도?','["정면에서", "위에서 내려다보며", "옆에서", "아래에서 올려다보며"]'::jsonb,1,'위에서 45도, 턱은 살짝 당기기','지금 바로 얼짱 각도 한 번!','ulzzang','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','"텔레토비"에서 보라색 캐릭터 이름은?','["보라돌이", "나나", "뽀", "뚜비"]'::jsonb,0,'뚜비는 초록, 나나는 노랑, 뽀는 빨강','"안녀엉~" 따라 해 보세요','teletubbies','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','"짱구는 못말려"에서 짱구 여동생 이름은?','["유리", "수지", "맹구", "짱아"]'::jsonb,3,'흰둥이는 강아지예요','부리부리~','zzanggu','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','2018 평창 올림픽에서 "영미~!"로 유명해진 종목은?','["봅슬레이", "스키점프", "쇼트트랙", "컬링"]'::jsonb,3,'"팀 킴" 은메달!','다 같이 "영미~!"','curling','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','김연아가 밴쿠버 동계올림픽에서 금메달을 딴 해는?','["2008년", "2012년", "2010년", "2014년"]'::jsonb,2,'당시 세계 신기록','그 경기 생방송으로 본 사람?','yuna','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','싸이월드에서 "일촌"을 맺으면 남길 수 있던 것은?','["쪽지 금지", "방명록 금지", "도토리 선물만", "일촌평"]'::jsonb,3,'메인에 떠서 신경 엄청 썼죠','일촌명 기억나는 분?','cyworld_ilchon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',1,'mc','"카트라이더" 대표 캐릭터, 머리띠 한 소년은?','["배찌", "다오", "마리드", "우니"]'::jsonb,1,'배찌는 친구, 우니는 고양이 모자','드리프트 실력 자랑 타임','kart','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',1,'mc','2012년 "애니팡" 열풍은 어디서 시작됐을까?','["네이트온", "싸이월드 앱", "카카오톡 게임하기", "라인 게임"]'::jsonb,2,'하트 보내기 알림 폭탄!','하트 좀 보내 주세요~','anipang','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',1,'mc','"쿠키런" 주인공 쿠키의 이름은?','["버터 쿠키", "초코 쿠키", "용감한 쿠키", "딸기맛 쿠키"]'::jsonb,2,'마녀의 오븐에서 탈출!','점프 연타 기억나죠?','cookierun','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',1,'mc','MP3 플레이어 "아이리버"는 어느 나라 브랜드?','["미국", "일본", "한국", "대만"]'::jsonb,2,'"레인콤"이 만든 국산 브랜드','목에 걸고 다녔죠','iriver','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','소녀시대의 데뷔곡은?','["다시 만난 세계", "Genie", "Gee", "소원을 말해봐"]'::jsonb,0,'2007년 데뷔','지금도 시위에서 부르는 노래','snsd','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','카라의 "엉덩이 춤"으로 유명한 노래는?','["점핑", "맘마미아", "미스터", "루팡"]'::jsonb,2,'2009년 대히트','엉덩이 춤 가능하신 분?','kara','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','고양이 손 춤으로 유명한 티아라 노래는?','["Day by Day", "보핍보핍", "왜 이러니", "롤리폴리"]'::jsonb,1,'2009년 노래','냥냥 펀치~','tara','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"쏘리 쏘리 쏘리 쏘리~"로 유명한 그룹은?','["2PM", "동방신기", "빅뱅", "슈퍼주니어"]'::jsonb,3,'2009년 "쏘리 쏘리"','다 같이 손 비비기!','suju','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"TT 포즈"를 유행시킨 그룹은?','["아이오아이", "여자친구", "레드벨벳", "트와이스"]'::jsonb,3,'2016년 "TT"','다 같이 TT 포즈!','twice','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"아이오아이(I.O.I)"를 만든 오디션 프로그램은?','["쇼미더머니", "K팝스타", "프로듀스 101", "슈퍼스타K"]'::jsonb,2,'2016년, 국민 프로듀서님!','"픽미 픽미 픽미 업~"','produce','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"슈퍼스타K2" 우승자는?','["장재인", "강승윤", "존박", "허각"]'::jsonb,3,'2010년, 환풍기 수리공 출신','오디션 프로 전성기!','superstark','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','무한도전 "무한상사"에서 유재석의 직급은?','["차장", "부장", "사장", "과장"]'::jsonb,1,'"유 부장님!"','우리 회사에도 계시죠?','muhan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','런닝맨에서 "기린"이라 불린 멤버는?','["하하", "김종국", "이광수", "지석진"]'::jsonb,2,'배신의 아이콘이기도','이름표 떼기 해 볼까요?','runningman','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','"1박 2일" 복불복 벌칙으로 유명한 것은?','["식초 원샷", "까나리 액젓", "소금물", "고추냉이"]'::jsonb,1,'"나만 아니면 돼!"','오늘 벌칙은 뭘로 할까요?','1n2d','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"응답하라 1988"에서 덕선의 남편은?','["정환", "동룡", "선우", "택이"]'::jsonb,3,'"어남택" 확정','어남류파 손 드세요','reply88','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','드라마 "도깨비"에서 도깨비 김신 역 배우는?','["공유", "육성재", "이동욱", "이민호"]'::jsonb,0,'2016년 tvN','"첫사랑이었다…"','goblin','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"태양의 후예" 송중기(유시진)의 직업은?','["경찰", "군인", "소방관", "의사"]'::jsonb,1,'"그 어려운 걸 자꾸 해냅니다"','"요"로 끝나는 말투 해 보세요','dots','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','"오징어 게임" 첫 번째 게임은?','["구슬치기", "달고나 뽑기", "줄다리기", "무궁화 꽃이 피었습니다"]'::jsonb,3,'영희 인형!','움직이면 탈락!','squidgame','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',3,'mc','"개그콘서트"가 마지막으로 방송된 해는?','["2022년", "2020년", "2018년", "2016년"]'::jsonb,1,'2020년 6월 휴방(2023년 부활)','"따따따~" 엔딩 음악 기억나죠?','gagcon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"MZ오피스"로 유명한 코미디 프로그램은?','["웃찾사", "코미디 빅리그", "SNL 코리아", "개그콘서트"]'::jsonb,2,'쿠팡플레이 SNL','우리 얘기 아니죠?','mzoffice','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','"럭키비키"의 뜻은?','["복권 당첨", "운이 정말 나쁨", "친구와 내기", "안 좋은 일도 긍정적으로 받아들임"]'::jsonb,3,'"원영적 사고"','오늘 회식도 완전 럭키비키잖아!','lucky','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','"알잘딱깔센"의 뜻은?','["알람 잘 맞춰 딱 깨기", "알고 보니 잘생김", "알바 잘하는 딱 깔끔한 센터", "알아서 잘 딱 깔끔하고 센스 있게"]'::jsonb,3,'일 잘하는 동기 특징','우리 동기들 다 알잘딱깔센!','aljal','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"꾸안꾸"의 뜻은?','["꾸준히 안 꾸밈", "꾸미고 안 나감", "꾸중 안 들음", "꾸민 듯 안 꾸민 듯"]'::jsonb,3,'제일 어려운 스타일','오늘 꾸안꾸 하고 오신 분?','kkuankku','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','"저메추"의 뜻은?','["저녁 메뉴 추천", "저번 메뉴 추가", "저축 메이트 추천", "저 메일 추가"]'::jsonb,0,'점메추의 저녁 버전','오늘 저메추는 여기!','jeomechu','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"분좋카"의 뜻은?','["분명 좋은 카드", "분노 좋게 카운트", "분식 좋아하는 카톡방", "분위기 좋은 카페"]'::jsonb,3,'주말 데이트 필수 코스','분좋카 추천 받아요','bunjoka','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"군싹"의 뜻은?','["군대 가기 싫어", "군고구마 싹쓸이", "군것질 싹 끊음", "군침이 싹 도네"]'::jsonb,3,'"군침이 싹 도노~"','안주 나오면 군싹!','gunssak','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"머선129"의 뜻은?','["먹을 선물 129", "무슨 일이고", "머리 선 129개", "머리끈 129원"]'::jsonb,1,'경상도 사투리 "머선 일이고"','이 문제 정답률 머선129','meoseon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"쩝쩝박사"의 뜻은?','["많이 먹는 사람", "요리 자격증 소지자", "맛있는 조합을 잘 아는 사람", "편식하는 사람"]'::jsonb,2,'편의점 꿀조합 장인','우리 중 쩝쩝박사는?','jjeopjjeop','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','초성 "ㄱㅂㅈㄱ"의 뜻은?','["가보자고", "기분 좋게", "고백 좀 가자", "가방 줘 그냥"]'::jsonb,0,'"가보자고~!"','2차 ㄱㅂㅈㄱ?','gabojago','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','"반차"는 연차 며칠을 쓰는 걸까?','["0.25일", "0.5일", "1일", "2일"]'::jsonb,1,'반반차(0.25일)를 쓰는 회사도 있어요','반차의 행복 아시죠','halfday','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','1년 동안 80% 이상 출근하면 생기는 기본 연차는?','["15일", "10일", "12일", "20일"]'::jsonb,0,'근로기준법 기준, 이후 2년마다 1일씩 늘어요','연차 다 쓰셨어요?','annual','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','다음 중 4대 보험이 아닌 것은?','["국민연금", "고용보험", "건강보험", "자동차보험"]'::jsonb,3,'나머지 하나는 산재보험','월급 명세서 다시 보기','4insurance','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','연말정산이 "13월의 월급"이라 불리는 이유는?','["13월에 월급이 나와서", "연봉이 13등분돼서", "보너스가 13번 나와서", "낸 세금을 돌려받아서"]'::jsonb,3,'반대로 토해 내면 "13월의 세금폭탄"','올해 환급 받으셨어요?','yearend','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','주휴수당을 받으려면 일주일에 최소 몇 시간 일해야 할까?','["15시간", "40시간", "10시간", "20시간"]'::jsonb,0,'소정 근로 주 15시간 이상','알바 시절 기억나시죠?','juhyu','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','회사에 그만두겠다고 낼 때 쓰는 서류는?','["경위서", "품의서", "사직서", "시말서"]'::jsonb,2,'시말서는 잘못을 해명하는 서류','다들 서랍에 하나씩?','resign','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🧙‍♂️⚡🏰 이 영화는?','["신비한 동물사전", "나니아 연대기", "반지의 제왕", "해리 포터"]'::jsonb,3,'호그와트 입학 통지서 기다린 사람?','"윙가르디움 레비오우사!"','e_harry','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🧊👸⛄ 이 영화는?','["라푼젤", "엘리멘탈", "모아나", "겨울왕국"]'::jsonb,3,'"Let it go~"','다 같이 렛잇고!','e_frozen','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🦑🎲💰 이 드라마는?','["오징어 게임", "더 글로리", "머니 게임", "킹덤"]'::jsonb,0,'456억!','무궁화 꽃이~','e_squid','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🚂🧟‍♂️ 이 영화는?','["부산행", "#살아있다", "킹덤", "반도"]'::jsonb,0,'2016년 공유 주연','KTX 탈 때마다 생각남','e_busan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 👻🗡️💍 이 드라마는?','["호텔 델루나", "아랑사또전", "구미호뎐", "도깨비"]'::jsonb,3,'"메밀꽃 필 무렵"','첫눈 오는 날 소환!','e_goblin','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🦁👑🌅 이 영화는?','["주토피아", "정글북", "라이온 킹", "마다가스카르"]'::jsonb,2,'"하쿠나 마타타!"','다 같이 하쿠나 마타타','e_lion','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 학창 시절 최고의 급식 메뉴는?','["돈가스", "카레", "스파게티", "떡볶이"]'::jsonb,null,'','여러분 생각이 정답이에요!','s_lunch','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 송년회 2차로 가장 가고 싶은 곳은?','["노래방", "포차", "볼링·당구", "집"]'::jsonb,null,'','오늘 2차는 이걸로!','s_2nd','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 월급날 가장 먼저 하는 일은?','["카드값 확인", "적금 넣기", "배달 음식", "쇼핑"]'::jsonb,null,'','월급은 스쳐 지나갈 뿐','s_payday','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 내 첫 휴대폰 브랜드는?','["애니콜", "싸이언", "스카이", "아이폰"]'::jsonb,null,'','폴더폰 열던 손맛!','s_phone','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 학창 시절 메신저 하면?','["네이트온", "버디버디", "MSN", "카카오톡"]'::jsonb,null,'','상태 메시지 감성 기억나죠?','s_messenger','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 동기 회식 메뉴 1위는?','["삼겹살", "곱창", "치킨", "회"]'::jsonb,null,'','다음 회식 메뉴 정해집니다','s_dinner','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 퇴근하고 가장 많이 하는 것은?','["유튜브·OTT", "운동", "게임", "바로 잠"]'::jsonb,null,'','솔직하게 골라 주세요','s_afterwork','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 연차 쓰면 가장 가고 싶은 곳은?','["일본", "동남아", "국내 여행", "집콕"]'::jsonb,null,'','연차 계획 세우신 분?','s_vacation','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 치킨은?','["교촌", "BBQ", "BHC", "굽네"]'::jsonb,null,'','남들과 반대로 가세요!','m_chicken','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 라면은?','["신라면", "진라면", "너구리", "짜파게티"]'::jsonb,null,'','눈치 싸움 시작!','m_ramen','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 스타팅 포켓몬은?','["이상해씨", "파이리", "꼬부기", "피카츄"]'::jsonb,null,'','파이리 파는 많을까요?','m_pokemon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 카트라이더 캐릭터는?','["다오", "배찌", "디지니", "마리드"]'::jsonb,null,'','최애 말고 소수를 노리세요','m_kart','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 학창 시절 최애 걸그룹, 남들이 덜 고를 것 같은 팀은?','["소녀시대", "원더걸스", "카라", "2NE1"]'::jsonb,null,'','팬심 vs 눈치','m_girlgroup','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 편의점은?','["CU", "GS25", "세븐일레븐", "이마트24"]'::jsonb,null,'','눈치 게임 갑니다!','m_cvs','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','카카오톡이 처음 출시된 해는?','["2014년", "2012년", "2008년", "2010년"]'::jsonb,3,'2010년 3월 아이폰 앱으로 시작','마지막 문제! 점수를 걸고 역전을 노려 보세요.','b_kakao','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','싸이월드 서비스가 시작된 해는?','["1996년", "2002년", "2004년", "1999년"]'::jsonb,3,'미니홈피는 2001년부터','마지막 문제! 올인하실 분?','b_cyworld','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','"강남스타일"이 유튜브 최초로 10억 뷰를 넘은 해는?','["2011년", "2012년", "2013년", "2014년"]'::jsonb,1,'2012년 12월, 유튜브 역사상 처음','마지막 문제! 걸 만큼 걸어 보세요.','b_gangnam','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','넷플릭스가 한국에 정식 서비스를 시작한 해는?','["2019년", "2018년", "2016년", "2014년"]'::jsonb,2,'2016년 1월 한국 진출','마지막 문제! 역전의 기회!','b_netflix','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','"응답하라 1994" 속 주인공들이 지내던 곳은?','["신촌 하숙집", "대학 기숙사", "강남 오피스텔", "홍대 원룸"]'::jsonb,0,'"신촌 하숙"이 무대','마지막 문제! 응답하라 점수!','b_reply94','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"치이카와"의 한국 별명은?','["먼귀작", "작귀먼", "먼작귀", "귀작먼"]'::jsonb,2,'"먼가 작고 귀여운 녀석"의 줄임말','오늘 굿즈 들고 오신 분?','t_chiikawa','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"두쫀쿠"는 무엇의 줄임말?','["두 번 쫀득한 쿠키", "두부 쫀득 쿠키", "두툼한 쫀디 쿠키", "두바이 쫀득 쿠키"]'::jsonb,3,'피스타치오 크림 + 카다이프','오픈런 해 본 사람?','t_dubai','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"요아정"은 무엇의 줄임말?','["요거트 아이스크림의 정석", "요리 아저씨 정식", "요가 아침 정리", "요즘 아이들의 정석"]'::jsonb,0,'토핑 무한 추가가 국룰','요아정 최애 토핑은?','t_yoajeong','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','넷플릭스 "케이팝 데몬 헌터스" 주인공 걸그룹 이름은?','["사자 보이즈", "데몬 걸즈", "헌트릭스", "골든 걸스"]'::jsonb,2,'사자 보이즈는 악령 보이그룹','"골든" 들으면 따라 부르죠?','t_kdh','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"케이팝 데몬 헌터스"에서 빌보드 1위까지 한 노래는?','["How It''s Done", "Takedown", "Soda Pop", "Golden"]'::jsonb,3,'헌트릭스의 대표곡','다 같이 고음 도전!','t_kdh','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','로제와 브루노 마스가 함께 부른, 술 게임 이름의 노래는?','["Hot", "APT.", "Bomb", "Soju"]'::jsonb,1,'"아파트 아파트~"','다 같이 아파트 게임 한 판?','t_apt','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"흑백요리사" 시즌 1 우승자의 별명은?','["나폴리 맛피아", "요리하는 돌아이", "트리플 스타", "철가방 요리사"]'::jsonb,0,'권성준 셰프','"이븐하게" 익었나요?','t_blackwhite','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"흑백요리사" 안성재 셰프의 명대사, "OO하게 익지 않았어요"?','["웰던", "미디엄", "이븐", "레어"]'::jsonb,2,'"채소의 익힘 정도가 이븐하지 않아요"','고기 익힘 정도 이븐한가요?','t_blackwhite','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"폭싹 속았수다"의 뜻은?','["너무 맛있어요", "폭삭 망했어요", "완전히 속았네요", "수고 많으셨습니다"]'::jsonb,3,'제주어 인사말','눈물 버튼 드라마!','t_poksak','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"폭싹 속았수다" 부상길의 추임새로 유행한 말은?','["헐랭", "어쩔", "학씨", "킹받"]'::jsonb,2,'최대훈 배우의 명연기','오늘 학씨 나올 일 없길','t_poksak','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"퉁퉁퉁 사후르"는 어떤 밈?','["드라마 대사", "아이돌 춤 챌린지", "디저트 이름", "AI로 만든 이상한 캐릭터 밈"]'::jsonb,3,'이탈리아풍 이름의 "AI 브레인롯" 밈','다 같이 "퉁퉁퉁~"','t_sahur','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"아보하"는 무엇의 줄임말?','["아이 보는 하루", "아주 보통의 하루", "아침 보고 하루", "아무튼 보람찬 하루"]'::jsonb,1,'평범한 하루의 소중함, 트렌드 키워드로 뽑혔어요','오늘은 아보하 말고 특별한 하루!','t_aboha','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','요즘 "밤티"의 뜻은?','["밤새 노는 사람", "못생기거나 촌스러움", "밤에 마시는 차", "밤 티라미수"]'::jsonb,1,'게임 아바타 짤에서 시작된 말','오늘 우리 옷차림은 밤티 아니죠?','w_bamti','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"밤티"의 반대말로 유행한 사람 이름은?','["장원영", "윈터", "카리나", "아이유"]'::jsonb,0,'방송에서 비비가 "밤티 반대말은 장원영"이라고 해서 유행','완전 장원영이잖아!','w_bamti','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"테토남"의 "테토"는 무엇에서 왔을까?','["테토라(새 이름)", "테이크아웃", "테트리스", "테스토스테론"]'::jsonb,3,'반대로 "에겐남"은 에스트로겐','우리 중 테토남은?','w_teto','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"감다살"의 뜻은?','["감정 다 살림", "감자 다 샀어", "감기 다 나았어", "감 다 살았네(센스 최고)"]'::jsonb,3,'반대말은 "감다뒤"','오늘 진행 감다살?','w_gamdasal','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"T발 C야?"는 어떤 상황에서 쓰는 말?','["시험 점수가 C일 때", "티셔츠를 고를 때", "공감 없이 너무 이성적으로 말할 때", "택시를 잡을 때"]'::jsonb,2,'MBTI의 T(사고형)에서 나온 밈','혹시 T세요?','w_tbal','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"원영적 사고"란?','["나쁜 일도 긍정적으로 바꿔 생각하기", "원래대로 돌아가기", "원하는 것만 하기", "영원히 생각하기"]'::jsonb,0,'"럭키비키잖아~"','오늘 문제 틀려도 럭키비키!','w_wonyoung','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 나는 테토? 에겐?','["테토", "에겐", "반반", "모르겠음"]'::jsonb,null,'','솔직하게 골라 주세요!','s_teto','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 유행 디저트는?','["두쫀쿠", "탕후루", "요아정", "버터떡"]'::jsonb,null,'','눈치 싸움 시작!','m_dessert','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 치이카와 캐릭터는?','["치이카와", "하치와레", "우사기", "모몽가"]'::jsonb,null,'','최애 말고 소수를!','m_chiikawa','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',1,'mc','2026년 "러브 어택" 역주행으로 멜론 1위에 오른 걸그룹은?','["리센느", "키스오브라이프", "트리플에스", "아일릿"]'::jsonb,0,'2024년 8월 발표곡이 2년 만에 1위!','"러브 어택" 따라 불러 볼까요?','p_rescene','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','리센느 역주행의 시작이 된 유튜브 채널의 주인공 멤버는?','["제나", "리브", "미나미", "원이"]'::jsonb,3,'채널명 "안녕하세요원이입니다잘부탁드립니다"','채널명 한 번에 말해 보기!','p_rescene','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','리센느가 리메이크한 "Pretty Girl"의 원곡 가수는?','["티아라", "카라", "원더걸스", "소녀시대"]'::jsonb,1,'2008년 카라의 노래','"프리티 걸~"','p_prettygirl','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',1,'mc','기안84가 2023년 대상을 받은 시상식은?','["백상예술대상", "KBS 연예대상", "SBS 연예대상", "MBC 연예대상"]'::jsonb,3,'"나 혼자 산다"로 비연예인 출신 첫 대상','다 같이 박수!','p_kian','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','기안84의 마라톤 도전 예능 이름은?','["달려84", "극한84", "인생84", "러닝84"]'::jsonb,1,'"인생84"는 그의 유튜브 채널','오늘 회식 끝나고 뛰실 분?','p_kian','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','"태계일주"에 기안84와 함께 나온 멤버가 아닌 사람은?','["이시언", "곽튜브", "빠니보틀", "덱스"]'::jsonb,1,'곽튜브는 "지구마불 세계여행" 등으로 유명','여행 유튜버 전성시대!','p_taegye','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',1,'mc','UDT 출신으로 "가짜사나이"를 거쳐 예능 대세가 된 사람은?','["추성훈", "김종국", "덱스", "기안84"]'::jsonb,2,'"솔로지옥"에서도 화제','"덱스 형!"','p_dex','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','유튜브 2025년 결산 인기 크리에이터 1위로 꼽힌 사람은?','["추성훈", "풍자", "침착맨", "빠니보틀"]'::jsonb,0,'유튜브 연말 결산 보도 기준','"아조씨" 채널 보시는 분?','p_choo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',1,'mc','웹툰 작가 이말년이 유튜버로 활동하는 이름은?','["침착맨", "빠니보틀", "주호민", "기안84"]'::jsonb,0,'"말년이" 시절부터 팬이었다면 고인물','인생은 침착하게','p_chim','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',1,'mc','맛집 유튜브 "또간집"의 진행자는?','["곽튜브", "풍자", "쯔양", "성시경"]'::jsonb,1,'"동네 사람이 또 간 집"','오늘 가게도 또간집 될까요?','p_pungja','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','"한사랑산악회"로 유명한 유튜브 채널은?','["피식대학", "빠더너스", "숏박스", "너덜트"]'::jsonb,0,'"이택조 회장님!"','부장님 성대모사 가능하신 분?','p_psick','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','흑백요리사 심사위원 안성재 셰프의 미쉐린 3스타 레스토랑은?','["밍글스", "라연", "정식당", "모수"]'::jsonb,3,'국내 유일 3스타였던 곳','"이븐"하게 정답!','p_ahn','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',1,'mc','아이브 장원영의 "원영적 사고"를 대표하는 말은?','["오히려 좋아", "완전 럭키", "갓생", "럭키비키"]'::jsonb,3,'"완전 럭키비키잖아~"','틀려도 럭키비키!','p_wonyoung','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','"쯔양"은 어떤 콘텐츠로 유명한 유튜버?','["먹방", "게임", "뷰티", "여행"]'::jsonb,0,'한 번에 라면 10봉 이상','오늘 쯔양처럼 드실 분?','p_tzuyang','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','수학여행 단골 "경주"에서 볼 수 없는 곳은?','["첨성대", "경복궁", "불국사", "석굴암"]'::jsonb,1,'경복궁은 서울!','수학여행 숙소 베개 싸움 기억나죠?','trip','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','"국민학교"가 "초등학교"로 이름을 바꾼 해는?','["2002년", "2000년", "1996년", "1988년"]'::jsonb,2,'우리가 입학할 땐 이미 초등학교!','부장님들은 국민학교 출신','school_name','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','고등학생 때 PMP로 가장 많이 본 것은?','["뮤직비디오", "인터넷 강의", "게임 영상", "드라마"]'::jsonb,1,'…라고 부모님께 말했죠','진짜 인강만 본 사람?','pmp','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',1,'mc','"모두의 마블"의 원조 격인 보드게임은?','["루미큐브", "젠가", "부루마불", "할리갈리"]'::jsonb,2,'무인도에 갇히면 3턴 쉬기','황금 열쇠!','marble','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',1,'mc','"크레이지 아케이드"에서 상대를 가두는 무기는?','["폭탄", "물풍선", "눈덩이", "레이저"]'::jsonb,1,'바늘로 탈출!','PC방 단골 게임','crazy','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','카카오프렌즈 "무지"는 무엇을 입은 토끼?','["바나나 옷", "양파 옷", "감자 옷", "단무지 옷"]'::jsonb,3,'사실 토끼라는 걸 아셨나요?','이모티콘 뭐 쓰세요?','muzi','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','카카오프렌즈 "라이언"의 특징은?','["귀가 없는 강아지", "갈기가 없는 수사자", "꼬리가 없는 곰", "줄무늬 없는 호랑이"]'::jsonb,1,'그래서 늘 모자를 쓰는(?) 느낌','라이언 굿즈 하나쯤은 있죠?','ryan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"빵꾸똥꾸"를 유행시킨 시트콤은?','["지붕 뚫고 하이킥", "순풍산부인과", "거침없이 하이킥", "논스톱"]'::jsonb,0,'2009년, 해리의 명대사','"빵꾸똥꾸!" 한 번 해 주세요','highkick2','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','드라마 "꽃보다 남자" 구준표 역 배우는?','["김준", "김현중", "김범", "이민호"]'::jsonb,3,'2009년 F4 열풍','F4 브로마이드 있던 사람?','f4','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','개그콘서트 "달인" 코너의 주인공은?','["유세윤", "정종철", "김병만", "박성광"]'::jsonb,2,'"16년 동안 ○○만 하신 달인"','달인 정신으로 다음 문제!','dalin','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"나 혼자 산다" 무지개 회원 회장으로 오래 활약한 사람은?','["박나래", "이시언", "기안84", "전현무"]'::jsonb,3,'"무지개 회장님"','혼자 사시는 분 손!','nahonsan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"3단 고음"으로 유명한 아이유의 노래는?','["좋은 날", "잔소리", "너랑 나", "분홍신"]'::jsonb,0,'2010년, 마지막 "오빠가 좋은 걸~"','3단 고음 도전하실 분?','iu_peer','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','방탄소년단이 처음으로 빌보드 핫100 1위를 한 노래는?','["Fake Love", "Dynamite", "Butter", "Boy With Luv"]'::jsonb,1,'2020년, 전곡 영어 가사','다 같이 "다이나다이나~"','bts_debut','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','교복 퍼포먼스로 유명한 "으르렁"을 부른 그룹은?','["빅뱅", "방탄소년단", "엑소", "샤이니"]'::jsonb,2,'2013년 대히트','으르렁 으르렁 대~','exo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"올영세일"은 어느 매장의 세일?','["올리브영", "다이소", "이마트", "무신사"]'::jsonb,0,'세일 기간엔 장바구니가 터지죠','이번 올영세일에 뭐 사셨어요?','t_oliveyoung','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"나는 솔로" 남자 출연자 가명이 아닌 것은?','["상철", "영수", "광수", "민수"]'::jsonb,3,'영수·영호·영식·영철·광수·상철 등','오늘 여기 영수 계세요?','solo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',1,'mc','헤어진 연인과 함께 출연하는 연애 예능은?','["솔로지옥", "환승연애", "하트시그널", "나는 솔로"]'::jsonb,1,'X와 다시 한 집에…','과몰입 주의!','exchange','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'ox','연습 문제! 이 퀴즈는 빨리 누를수록 점수가 높다','[]'::jsonb,0,'맞아요! 정답 + 빠르기 점수','이건 연습이에요. 빨리 눌러 보세요!','pr_speed','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'ox','연습 문제! 한 번 낸 답은 바꿀 수 없다','[]'::jsonb,0,'신중하게, 하지만 빠르게!','연습이니까 편하게!','pr_once','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'mc','연습 문제! 1 + 1 × 2 = ?','["4", "2", "6", "3"]'::jsonb,3,'곱셈 먼저! 함정 문제도 나와요','몸풀기 산수!','pr_math','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'mc','연습 문제! 오늘 우리가 하는 퀴즈 이름은?','["막잔 퀴즈", "한잔 퀴즈", "석잔 퀴즈", "두잔 퀴즈"]'::jsonb,1,'한잔 하면서 즐겨요','다 같이 짠!','pr_name','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'survey','연습 문제(다수결)! 지금 내 기분은?','["최고", "좋음", "배고픔", "집에 가고 싶음"]'::jsonb,null,'가장 많이 고른 답이 정답인 문제도 있어요','솔직하게!','pr_mood','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'minority','연습 문제(소수결)! 남들이 덜 고를 것 같은 숫자는?','["1", "2", "3", "4"]'::jsonb,null,'가장 적게 고른 답이 정답인 문제도 있어요','눈치 싸움 연습!','pr_num','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 2026년 최저시급은 얼마일까요?','["원"]'::jsonb,10320,'2025년 10,030원에서 2.9% 올랐어요','내 시급 아니고 최저시급!','n_minwage','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 잠실 롯데월드타워는 몇 층일까요?','["층"]'::jsonb,123,'높이 555m, 국내 최고층','층수 감 잡아 보세요!','n_lotte','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! "무한도전" 마지막 방송은 몇 회였을까요?','["회"]'::jsonb,563,'2018년 3월 31일 종영','13년의 역사!','n_muhan','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 여의도 63빌딩은 지상 몇 층일까요?','["층"]'::jsonb,60,'이름은 63이지만 지상은 60층, 지하 3층','이름에 속지 마세요!','n_63','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 아이유가 데뷔한 해는?','["년"]'::jsonb,2008,'"미아"로 데뷔, 15살이었어요','국민 여동생의 시작!','n_iu','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 한국 프로야구가 출범한 해는?','["년"]'::jsonb,1982,'원년 우승은 OB 베어스','야구팬 실력 발휘!','n_kbo','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 서울 지하철은 1호선부터 몇 호선까지 있을까요?','["호선"]'::jsonb,9,'번호 노선 기준(신분당선 등 제외)','출근길 생각해 보세요!','n_subway','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','"주 52시간"에서 52시간은 법정 근로 40시간 + 연장 근로 몇 시간?','["10시간", "8시간", "12시간", "16시간"]'::jsonb,2,'연장 근로는 주 12시간까지','야근 계산 들어갑니다','w_52','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','퇴직금을 받으려면 최소 얼마나 일해야 할까?','["6개월 이상", "2년 이상", "3년 이상", "1년 이상"]'::jsonb,3,'주 15시간 이상, 1년 이상 근무','다들 1년은 넘으셨죠?','w_severance','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','결재 서류에서 "전결"의 뜻은?','["결재를 취소함", "전원이 함께 결재", "결재를 미룸", "위임받은 사람이 대신 최종 결재"]'::jsonb,3,'팀장 전결, 본부장 전결 등','결재 라인 아시는 분?','w_jeongyeol','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','업무 메일의 "FYI"는 무슨 뜻?','["참고하세요", "검토 요청", "긴급", "회신 바랍니다"]'::jsonb,0,'For Your Information','메일함에 FYI 많으신 분?','w_fyi','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','엑셀에서 오늘 날짜를 바로 넣는 단축키는?','["Ctrl + D", "Ctrl + ;", "Ctrl + T", "Alt + ="]'::jsonb,1,'Ctrl + Shift + ; 는 현재 시각','엑셀 고수 나와 주세요','w_excel','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',1,'mc','파워포인트에서 슬라이드 쇼를 처음부터 시작하는 키는?','["F11", "F2", "F12", "F5"]'::jsonb,3,'Shift + F5 는 현재 슬라이드부터','발표 전 필수 키!','w_ppt','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','국민연금 보험료율은 2026년부터 매년 얼마씩 오를까?','["0.5%p", "0.3%p", "2%p", "1%p"]'::jsonb,0,'9%에서 13%까지 8년에 걸쳐 인상','월급 명세서 확인해 보세요','w_pension','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','직장인 100명에게 물었습니다! 월요병 극복 방법 1위는?','["커피", "점심 메뉴 기대", "주말 계획 세우기", "그냥 버티기"]'::jsonb,null,'','솔직하게 골라 주세요!','s_monday','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','직장인 100명에게 물었습니다! 연말 보너스가 나오면 제일 먼저?','["저축·투자", "여행", "가족 선물", "대출 상환"]'::jsonb,null,'','보너스 기원!','s_bonus','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'stop','10초 스톱워치! 숫자는 3초 뒤 사라져요. 정확히 10초에 STOP!','[]'::jsonb,10000,'감으로 10초 세기, 쉬워 보이지만 어렵죠?','다 같이 속으로 세 보세요!','b_stop10','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'stop','7초 스톱워치! 숫자는 3초 뒤 사라져요. 정확히 7초에 STOP!','[]'::jsonb,7000,'짧을수록 더 어려워요','7초! 집중!','b_stop7','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','연상 퀴즈! 힌트가 가리키는 과일은?','["체리", "사과", "토마토", "딸기"]'::jsonb,1,'뉴턴의 사과, 백설공주의 독사과','힌트가 하나씩 열려요. 빨리 맞힐수록 고득점!','b_apple','','all','["빨간색", "뉴턴", "백설공주", "아이폰 로고"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','연상 퀴즈! 힌트가 가리키는 인물은?','["요정", "눈사람", "루돌프", "산타클로스"]'::jsonb,3,'루돌프는 썰매 끄는 사슴이죠','크리스마스 느낌 오나요?','b_santa','','all','["12월", "빨간 옷", "굴뚝", "선물"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','연상 퀴즈! 힌트가 가리키는 축구인은?','["히딩크", "안정환", "박지성", "홍명보"]'::jsonb,0,'2002 월드컵 4강 신화의 감독','축구팬 실력 발휘!','b_hiddink','','all','["네덜란드", "2002년", "4강", "\"나는 여전히 배고프다\""]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','연상 퀴즈! 힌트가 가리키는 직장인의 그것은?','["퇴근길", "월요병", "점심시간", "불금"]'::jsonb,1,'일요일 밤부터 시작되죠','직장인이라면 다 알죠','b_monday','','all','["일요일 밤", "알람", "출근", "커피 두 잔"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','연상 퀴즈! 힌트가 가리키는 여름 과일은?','["멜론", "복숭아", "수박", "참외"]'::jsonb,2,'여름 과일의 왕','시원한 거 하나!','b_watermelon','','all','["초록색", "줄무늬", "씨 뱉기", "여름"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','연상 퀴즈! 힌트가 가리키는 캐릭터는?','["라이언", "마리오", "피카츄", "도라에몽"]'::jsonb,2,'"피카피카!"','추억의 캐릭터!','b_pikachu','','all','["노란색", "전기", "포켓몬", "지우"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 연례 행사는?','["연말정산", "성과급", "퇴직금", "월급날"]'::jsonb,0,'13월의 월급 또는 세금 폭탄','직장인 필수 행사!','b_yearend','','all','["1월", "홈택스", "영수증", "13월의 월급"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
-- 진행자가 앱에서 지운 문제는 다시 넣지 않는다
delete from hq_bank b using hq_bank_deleted d where b.q = d.q and b.media = d.media;
insert into hq_config (id, pin_hash) values (1, extensions.crypt('1234', extensions.gen_salt('bf'))) on conflict (id) do nothing;
