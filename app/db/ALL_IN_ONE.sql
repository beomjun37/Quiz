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
alter table hq_state add column if not exists end_msg text not null default '2026년, 우리 모두가 정답이었습니다!';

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
alter table hq_bank add constraint hq_bank_type_check check (type in ('ox','mc','survey','minority','num','stop','unique','caption'));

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
alter table hq_questions add constraint hq_questions_type_check check (type in ('ox','mc','poll','survey','minority','num','stop','unique','caption'));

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
alter table hq_questions add constraint hq_questions_type_check check (type in ('ox','mc','poll','survey','minority','num','stop','unique','caption'));
alter table hq_bank drop constraint if exists hq_bank_type_check;
alter table hq_bank add constraint hq_bank_type_check check (type in ('ox','mc','survey','minority','num','stop','unique','caption'));

-- 진행자가 은행에서 지운 문제: 문제 은행 파일(04_bank.sql)을 다시 적용해도 되살아나지 않게 기억해 둔다
create table if not exists hq_bank_deleted (q text not null, media text not null default '', primary key (q, media));
alter table hq_bank_deleted enable row level security;

-- 연상 퀴즈 힌트(시간이 지나며 하나씩 공개) · 스톱워치(stop: answer = 목표 ms, 응답 = 내가 잰 ms)
alter table hq_questions add column if not exists hints jsonb not null default '[]';
alter table hq_bank add column if not exists hints jsonb not null default '[]';

-- 경품 추첨(로또식 연출): 퀴즈 시상·행운상과 별개. 진행자가 경품을 등록하고 하나씩 추첨
create table if not exists hq_prizes (id serial primary key, ord int not null default 0, name text not null, cnt int not null default 1 check (cnt between 1 and 20),
  winners uuid[] not null default '{}', drawn_at timestamptz);
alter table hq_prizes enable row level security;
alter table hq_state add column if not exists prize_id int;
-- 선물·경품 사진: key 'p:<경품 id>' 또는 'a:<등수>'. ver 로 화면 캐시를 갈아 끼운다
create table if not exists hq_gift_img (key text primary key, data text not null, ver bigint not null default 0);
alter table hq_gift_img enable row level security;
-- 진행자 멘트·애드립 직접 고친 것(원래 멘트는 그대로 두고 덮어쓰기만 한다 → '원래대로'는 이 줄만 지우면 된다)
create table if not exists hq_script (key text primary key, say text, adlib jsonb, updated_at timestamptz not null default now());
alter table hq_script enable row level security;
-- 룰렛(아무 때나 한 명 뽑기: 건배사·벌칙·즉석 선물). 게임 진행과 별개로 화면 위에 겹쳐 뜬다
alter table hq_state add column if not exists roulette jsonb;
-- 퀴즈 시상: 1등부터 순서대로 선물 이름. 비어 있으면 기존 1~3등 시상대만
alter table hq_state add column if not exists awards jsonb not null default '[]';
-- 노래 문제: 올린 음원을 각자 폰에서 틀지(true) 빔에서만 틀지(false)
alter table hq_state add column if not exists song_phone boolean not null default true;
alter table hq_state alter column song_phone set default false;   -- 기본은 빔 스피커에서만
-- 게임 끝나고 할 것: 퀴즈 시상(선물 공개), 랜덤 경품 추첨
alter table hq_state add column if not exists use_awards boolean not null default true;
alter table hq_state add column if not exists use_prize boolean not null default true;
alter table hq_state add column if not exists roulette_done uuid[] not null default '{}';   -- 지금 무대에 올린 경품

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

-- 사진 문제도 은행에 둔다('고정 문제' 개념 없앰). 사진은 따로 보관해 은행 목록이 무거워지지 않게.
alter table hq_bank add column if not exists reveal text not null default '';
create table if not exists hq_bank_img (bank_id int primary key references hq_bank(id) on delete cascade, data text not null, credit text not null default '');
alter table hq_bank_img enable row level security;

-- 노래 문제 음원도 은행에 둔다(세트를 다시 뽑아도 음원이 따라오게). 20초 WAV 조각.
create table if not exists hq_bank_audio (bank_id int primary key references hq_bank(id) on delete cascade, data text not null);
alter table hq_bank_audio enable row level security;

-- 저장한 세트(고정 프리셋): 지금 세트를 문항·사진·음원째로 저장해 두고 언제든 그대로 불러온다
create table if not exists hq_saved_sets (name text primary key, qs jsonb not null, imgs jsonb not null default '[]', auds jsonb not null default '[]',
  credits text not null default '', created_at timestamptz not null default now());
alter table hq_saved_sets enable row level security;
-- 세트에 퀴즈 시상(등수별 선물)·럭키드로우 경품도 같이 저장. null 이면 불러올 때 지금 값 그대로 둔다
alter table hq_saved_sets add column if not exists awards jsonb;
alter table hq_saved_sets add column if not exists prizes jsonb;

-- 노래 문제: 진행자가 '노래 재생'을 누르기 전(타이머 멈춤)
alter table hq_state add column if not exists song_wait boolean not null default false;

-- 점수 2배 문제(찬스 카드 대신). 저장 세트 불러오기 때 빠진 값은 null → false 로 본다
alter table hq_questions add column if not exists x2 boolean default false;

-- 단계가 실제로 바뀐 시각(정답 공개 장면·시상 연출의 기준). 설정만 바꿀 땐 그대로라 연출이 처음부터 다시 돌지 않는다
alter table hq_state add column if not exists phase_at timestamptz not null default now();
-- 소리 테스트: 대기 화면에서 진행자가 누르면 잠깐 동안 참가자 폰도 이 노래를 받을 수 있다
alter table hq_state add column if not exists sound_test_idx int;
alter table hq_state add column if not exists sound_test_at timestamptz;

-- 퀴즈 시상을 진행자 버튼으로 한 등수씩: award_step 0=시상 시작 화면, 1..N=N등부터 차례로 클로즈업, N+1=전체 목록
alter table hq_state add column if not exists award_step int not null default 0;
alter table hq_state add column if not exists award_at timestamptz;

-- 문제별 애드립: {"q": [문제 낼 때], "a": [정답 공개 때]}
alter table hq_questions add column if not exists adlib jsonb not null default '{}';

-- 시간 장표: 진행자가 버튼으로 넘기는 오늘의 시간표 화면(빔·폰). slides=[{s,e,t,d,emoji}], slide=지금 띄운 번호(null=끔)
alter table hq_state add column if not exists slides jsonb not null default '[]';
alter table hq_state add column if not exists slide int;

-- 제목학원(caption): 사진을 보고 각자 폰으로 제목(30자 이내)을 써서 내고, 진행자가 '투표 열기'를 누르면
-- 이름 없이 섞인 제목 중 가장 웃긴 하나(자기 것 제외)에 투표한다. 공개 때 득표순 TOP 3 와 지은 사람.
-- 단계는 그대로 q → answer. q 안을 쓰기(cap_vote_at 없음) → 투표(cap_vote_at = 투표 시작 시각) 두 구간으로 나눈다.
alter table hq_state add column if not exists cap_vote_at timestamptz;
create table if not exists hq_captions (
  id serial primary key,
  qi int not null,
  player_id uuid not null references hq_players(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 30),
  hidden boolean not null default false,          -- 진행자가 숨긴 제목(투표·결과에서 빠짐)
  at timestamptz not null default now(),          -- 봇 제목은 미래 시각으로 넣어 두고 at<=now() 만 보인다
  unique (qi, player_id)
);
alter table hq_captions enable row level security;
-- 한잔 퀴즈 — RPC. 전부 create or replace 라 여러 번 실행해도 안전하다.
-- 채점·마감·추첨은 전부 서버에서 한다. 클라이언트는 보여주기만 한다.
-- 주의: Supabase API 경로는 WHERE 없는 UPDATE/DELETE 를 막는다(pg-safeupdate). 전체 대상이면 `where true`.

-- 점수: 정답이면 500 + 남은시간 비율 × 500 (빨리 맞힐수록 최대 1000)
create or replace function hq_points(p_correct boolean, p_started timestamptz, p_at timestamptz, p_limit int)
returns int language sql immutable set search_path = public as $$
  select case when not coalesce(p_correct, false) then 0
    else round(500 + 500 * least(p_limit, greatest(0, p_limit - extract(epoch from (p_at - p_started)))) / p_limit)::int end
$$;

create or replace function hq_nopts(q hq_questions)
returns int language sql immutable set search_path = public as $$
  select case when q.type = 'ox' then 2 when q.type in ('num', 'stop', 'unique', 'caption') then 0 else jsonb_array_length(q.opts) end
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
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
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

-- 이어서 하기: 다른 브라우저로 열었거나 기록이 지워진 폰에서 같은 닉네임으로 다시 들어온다(점수·순위 그대로)
create or replace function hq_resume(p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  -- 같은 닉네임으로 남의 기록에 들어가는 걸 막으려고 닫아 둔다(닉네임 중복 입장 방지)
  raise exception 'NAME_TAKEN';
end $$;

-- 노래 문제 음원을 참가자 폰으로: 그 문제가 열려 있는 동안만 받을 수 있다(미리 듣기 방지)
-- 노래 조각: 문제 중이면 그 문제 것, 정답 공개 중이면 바로 다음 노래 문제 것을 미리(100대가 한꺼번에 받지 않게)
drop function if exists hq_song();
create or replace function hq_song(p_idx int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; k int;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  if not s.song_phone then return null; end if;
  k := coalesce(p_idx, s.qi);
  if not ((s.phase = 'q' and k = s.qi) or (s.phase = 'answer' and k = s.qi + 1)
          or (s.phase = 'lobby' and k = s.sound_test_idx and s.sound_test_at > now() - interval '30 seconds')) then return null; end if;
  -- 폰은 문제 시간 동안만 튼다: 긴 음원(정답 공개 중 후렴까지 빔에서 트는 곡)은 앞부분만 보낸다.
  -- mp3 는 앞에서부터 잘라도 그대로 재생된다. base64 4글자 단위로 자른다(26만 자 ≈ 190KB, 32kbps 기준 약 48초).
  return to_jsonb((select case when length(data) <= 260000 then data
                               else left(data, position(',' in data) + ((260000 - position(',' in data)) / 4) * 4) end
                   from hq_audio where idx = k));
end $$;

create or replace function hq_answer(p_player uuid, p_choice int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; p hq_players;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  if s.phase <> 'q' then raise exception 'NOT_OPEN'; end if;
  if s.song_wait then raise exception 'SONG_WAIT'; end if;   -- 노래 문제: 진행자가 노래를 틀기 전엔 못 누른다
  select * into q from hq_questions where idx = s.qi;
  select * into p from hq_players where id = p_player;
  if p.id is null then raise exception 'NO_PLAYER'; end if;
  -- 제목학원: 투표 구간에만, 숨기지 않은 남의 제목 하나에 투표(choice = 제목 id). 투표 시간은 30초
  if q.type = 'caption' then
    if s.cap_vote_at is null then raise exception 'NOT_VOTE'; end if;
    if now() > s.cap_vote_at + interval '32 seconds' then raise exception 'TOO_LATE'; end if;
    if not exists (select 1 from hq_captions c where c.id = p_choice and c.qi = s.qi and not c.hidden and c.at <= now()) then raise exception 'BAD_CHOICE'; end if;
    if exists (select 1 from hq_captions c where c.id = p_choice and c.player_id = p_player) then raise exception 'OWN_CAPTION'; end if;
    insert into hq_answers (player_id, qi, choice) values (p_player, s.qi, p_choice) on conflict do nothing;
    return jsonb_build_object('ok', true);
  end if;
  if q.type = 'unique' then
    if p_choice < 1 or p_choice > 100 then raise exception 'BAD_CHOICE'; end if;
  elsif q.type in ('num', 'stop') then
    if p_choice < -1000000000 or p_choice > 1000000000 then raise exception 'BAD_CHOICE'; end if;
  elsif p_choice < 0 or p_choice >= hq_nopts(q) then raise exception 'BAD_CHOICE'; end if;
  if p.card = 'fifty' and p.card_qi = s.qi and p.card_hide ? p_choice::text then raise exception 'BAD_CHOICE'; end if;
  if now() > s.q_started_at + make_interval(secs => q.limit_sec + 2) then raise exception 'TOO_LATE'; end if;
  -- 초성 퀴즈는 보기를 5초 늦게 보여 준다(보기가 바로 보이면 너무 쉽다)
  if q.q like '초성%' and now() < s.q_started_at + interval '4.5 seconds' then raise exception 'TOO_EARLY'; end if;
  insert into hq_answers (player_id, qi, choice) values (p_player, s.qi, p_choice) on conflict do nothing;  -- 한 번 내면 못 바꾼다
  return jsonb_build_object('ok', true);
end $$;

-- 제목학원: 사진 제목 내기(30자 이내). 투표를 열기 전까진 고쳐 쓸 수 있다
create or replace function hq_caption(p_player uuid, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  if s.phase <> 'q' or q.type is distinct from 'caption' then raise exception 'NOT_OPEN'; end if;
  if s.cap_vote_at is not null then raise exception 'VOTE_OPEN'; end if;
  if not exists (select 1 from hq_players where id = p_player) then raise exception 'NO_PLAYER'; end if;
  if now() > s.q_started_at + make_interval(secs => q.limit_sec + 2) then raise exception 'TOO_LATE'; end if;
  p_text := regexp_replace(btrim(coalesce(p_text, '')), '\s+', ' ', 'g');
  if char_length(p_text) < 1 or char_length(p_text) > 30 then raise exception 'BAD_TEXT'; end if;
  insert into hq_captions (qi, player_id, text) values (s.qi, p_player, p_text)
  on conflict (qi, player_id) do update set text = excluded.text, at = now(), hidden = false;   -- 진행자가 숨긴 제목도 새로 쓰면 다시 보인다(또 이상하면 또 숨기면 된다)
  return jsonb_build_object('ok', true);
end $$;

-- 찬스 카드: 게임 전체에서 딱 한 장. 문제가 열려 있고 아직 답을 안 냈을 때만.
--   fifty  : 4지선다에서 오답 2개를 지운다
--   double : 이번 문제를 맞히면 문제 점수 2배 (틀려도 감점 없음)
create or replace function hq_card(p_player uuid, p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; p hq_players; hide jsonb;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  select * into p from hq_players where id = p_player for update;
  if p.id is null then raise exception 'NO_PLAYER'; end if;
  if p.card is not null then
    if p.card = p_kind and p.card_qi = s.qi then return jsonb_build_object('ok', true); end if;  -- 재전송
    raise exception 'CARD_USED';
  end if;
  if s.phase <> 'q' or q.type in ('poll', 'caption') or q.is_bet or q.practice then raise exception 'CARD_NOT_NOW'; end if;
  if p_kind = 'fifty' and q.type in ('num', 'stop', 'unique') then raise exception 'CARD_NOT_NOW'; end if;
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
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  if (select phase from hq_state where id = 1) <> 'bet' then raise exception 'NOT_BET'; end if;
  insert into hq_bets (player_id, pct) values (p_player, p_pct)
  on conflict (player_id) do update set pct = excluded.pct;            -- 마감 전까지 바꿀 수 있다
  return jsonb_build_object('ok', true);
end $$;

-- 시작 전(대기 단계)에만 스스로 나갈 수 있다 — 닉네임 바꾸기용
create or replace function hq_leave(p_player uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  if (select phase from hq_state where id = 1) <> 'lobby' then raise exception 'NOT_LOBBY'; end if;
  delete from hq_players where id = p_player;
  return jsonb_build_object('ok', true);
end $$;

-- 닉네임 바꾸기: 기록(점수·답·채점)은 그대로 두고 이름만 바꾼다. 문제 푸는 중(q)만 막는다(팀이 바뀌면 채점 제외가 꼬이므로)
create or replace function hq_rename(p_player uuid, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  p_name := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  if char_length(p_name) < 1 or char_length(p_name) > 12 then raise exception 'BAD_NAME'; end if;
  if (select phase from hq_state where id = 1) = 'q' then raise exception 'IN_QUESTION'; end if;
  if exists (select 1 from hq_players where id <> p_player and lower(replace(name, ' ', '')) = lower(replace(p_name, ' ', ''))) then
    raise exception 'NAME_TAKEN';
  end if;
  update hq_players set name = p_name where id = p_player;
  if not found then raise exception 'NO_PLAYER'; end if;
  return jsonb_build_object('ok', true, 'name', p_name);
end $$;

-- 리액션: 정답 공개 화면에서만. 한 번에 1씩, 문제당 종류별로 센다.
create or replace function hq_react(p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  if s.phase <> 'answer' then return jsonb_build_object('ok', false); end if;
  insert into hq_reactions (qi, kind, n) values (s.qi, p_kind, 1)
  on conflict (qi, kind) do update set n = hq_reactions.n + 1;
  return jsonb_build_object('ok', true);
end $$;

-- 문항 이미지: 지금 열려 있는 문제의 것만 꺼낼 수 있다(다음 문제 사진을 미리 못 보게).
-- 선물·경품 사진(시상·추첨 화면에서 보여 준다)
create or replace function hq_gift(p_key text)
returns text language plpgsql security definer set search_path = public as $$
begin
  perform hq_enter();
  return (select data from hq_gift_img where key = p_key);
end $$;

create or replace function hq_image(p_idx int)
returns text language plpgsql security definer set search_path = public as $$
declare s hq_state;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  if s.qi <> p_idx or s.phase not in ('q', 'answer') then return null; end if;
  return (select data from hq_images where idx = p_idx);
end $$;

-- 명장면 갤러리 사진·영상: 문항 사진과 같은 표(hq_images)에 음수 번호(-1, -2 …)로 둔다(문항 번호 옮기기와 안 겹치게)
create or replace function hq_gallery_img(p_k int)
returns text language plpgsql security definer set search_path = public as $$
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  if p_k is null or p_k < 1 then return null; end if;
  return (select data from hq_images where idx = -p_k);
end $$;

-- 조회 (모든 화면 공용) ----------------------------------------------------
-- 정답·해설·분포는 phase='answer' 이후에만 실린다. 봇 응답은 at 이 미래일 수 있어 at<=now() 만 센다.
-- 룰렛 기능은 뺐다(심플하게)
drop function if exists hq_roulette(text, boolean);

-- 참가자 명단 + 순위(큰 방의 폰이 명단을 열 때만 부른다)
create or replace function hq_roster(p_player uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform hq_enter();
  return (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', x.name, 'score', x.score, 'rank', x.rank,
          'bot', nullif(x.is_bot, false), 'is_me', nullif(x.id = p_player, false))) order by x.score desc, x.created_at), '[]') from (
        select name, score, is_bot, id, created_at, rank() over (order by score desc)::int as rank from hq_players) x);
end $$;

create or replace function hq_view(p_player uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s hq_state; q hq_questions; nq hq_questions; revealed boolean; me jsonb;
  v_ref int; v_secret boolean := false; v_win int; v_alt jsonb; v_cap boolean; v_vote boolean;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  select * into nq from hq_questions where idx = s.qi + 1;
  revealed := s.phase = 'answer';
  -- 제목학원: 쓰기 구간 → 투표 구간(cap_vote_at). 투표 중엔 타이머를 투표 시작 시각·30초로 내려보낸다
  v_cap := coalesce(q.type = 'caption', false);
  v_vote := v_cap and s.phase = 'q' and s.cap_vote_at is not null;
  -- 비밀 투표 → 시상: 같은 질문의 투표가 뒤에 또 있으면 앞의 것은 결과를 숨기고(비밀 투표),
  -- 뒤의 것(시상)은 앞에서 받은 표를 보여 준다. 시상 때 1등 보기를 정답 자리에 넣어 강조(채점 투표 제외)
  if q.type = 'poll' then
    v_ref := (select min(z.idx) from hq_questions z where z.type = 'poll' and z.q = q.q and z.idx < q.idx);
    v_secret := exists (select 1 from hq_questions z where z.type = 'poll' and z.q = q.q and z.idx > q.idx);
    if revealed and v_ref is not null and exists (select 1 from jsonb_array_elements_text(q.opts) o where o !~ '^[0-9]+점$') then
      with c as (select i, (select count(*) from hq_answers a where a.qi = v_ref and a.choice = i) n from generate_series(0, hq_nopts(q) - 1) i),
           m as (select max(n) mx from c)
      select (select min(i) from c, m where n = mx and mx > 0),
             (select coalesce(jsonb_agg(i order by i), '[]') from c, m where n = mx and mx > 0 and i > (select min(i) from c, m where n = mx))
        into v_win, v_alt;
    end if;
  end if;

  if p_player is not null then
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'score', p.score, 'gain', p.last_gain, 'prev_rank', p.prev_rank,
      'streak', p.streak, 'bonus', p.last_bonus, 'card', p.card,
      'hide', case when p.card = 'fifty' and p.card_qi = s.qi then p.card_hide end,
      'double_now', p.card = 'double' and p.card_qi = s.qi,
      'answer', (select choice from hq_answers a where a.player_id = p.id and a.qi = s.qi and a.at <= now()),
      'bet', (select pct from hq_bets b where b.player_id = p.id),
      'won', p.won, 'max_streak', p.max_streak,
      'caption', case when v_cap then (select c.text from hq_captions c where c.player_id = p.id and c.qi = s.qi and c.at <= now()) end,
      'cap_hidden', case when v_cap then (select c.hidden from hq_captions c where c.player_id = p.id and c.qi = s.qi and c.at <= now()) end,
      'correct', (select count(*) from hq_answers a join hq_questions qq on qq.idx = a.qi
                  where a.player_id = p.id and qq.type not in ('poll', 'caption') and not qq.practice and (a.choice = qq.answer or qq.alt @> to_jsonb(a.choice)) and a.qi < s.qi + (case when s.phase in ('answer','final','draw','end') then 1 else 0 end)),
      'rank', (select count(*) + 1 from hq_players o where o.score > p.score),
      'above', (select min(o.score) from hq_players o where o.score > p.score) - p.score)
    into me from hq_players p where p.id = p_player;
  end if;

  return jsonb_build_object(
    'server_now', now(),
    'phase', s.phase, 'qi', s.qi, 'q_started_at', case when v_vote then s.cap_vote_at else s.q_started_at end, 'song_wait', s.phase = 'q' and s.song_wait,
    'total_q', (select count(*) from hq_questions),
    'next_is_bet', coalesce(nq.is_bet, false),
    -- 다음 문제가 점수 2배 문제면 정답 공개 뒤 예고 화면
    'next_x2', revealed and coalesce(nq.x2, false) and not coalesce(nq.is_bet, false) and not coalesce(nq.practice, false),
    'practice_n', (select count(*) from hq_questions where practice),
    -- 지금 단계가 시작된 서버 시각: 정답 뒤 장면 전환을 모든 폰·빔이 같은 순간에 넘기려고
    'phase_at', s.phase_at,
    -- 연습 문제가 끝나고 다음이 본게임이면 true (브릿지 화면)
    'practice_done', coalesce(q.practice, false) and not coalesce(nq.practice, false) and nq.idx is not null,
    -- 다음 문제가 새 코너(라운드 이름이 바뀜)면 코너 소개 장면용 정보. 연습 끝(첫 코너 소개)도 포함, 베팅 문제 앞은 베팅 화면이 대신한다
    'next_corner', case when revealed and q.idx is not null and nq.idx is not null
        and coalesce(nq.round, '') <> '' and (nq.round is distinct from q.round or (q.practice and not nq.practice)) then jsonb_build_object(
        'round', nq.round, 'type', nq.type, 'music', coalesce(nq.media, '') <> '' or exists (select 1 from hq_audio a where a.idx = nq.idx),
        'photo', coalesce(nq.reveal, '') <> '' or exists (select 1 from hq_images i where i.idx = nq.idx),
        'n', (select count(*) from hq_questions z where z.round = nq.round and z.idx >= nq.idx
              and z.idx < coalesce((select min(y.idx) from hq_questions y where y.idx > nq.idx and y.round is distinct from nq.round), 2147483647))) end,
    -- 본게임 절반 지점 문제의 정답 공개 뒤: 중간 순위 발표 (본 문제 6개 이상일 때, 베팅 문제 제외)
    'mid_rank', revealed and q.idx is not null and not q.practice and not q.is_bet and (select count(*) from hq_questions where not practice and not is_bet) >= 6
        and q.idx = (select (count(*) filter (where practice))::int + (count(*) filter (where not practice and not is_bet))::int / 2 - 1 from hq_questions),
    'left_q', (select count(*) from hq_questions where not practice and idx > s.qi),
    'players', (select count(*) from hq_players),
    'humans', (select count(*) from hq_players where not is_bot),
    -- 전체 참가자 명단(순위 포함): 들어온 순서가 아니라 점수 순, 같은 점수는 먼저 들어온 사람이 위
    -- 문제 푸는 중에는 명단을 빼서 응답을 가볍게(70명이면 응답의 절반이 명단). 폰은 직전 명단을 그대로 쓴다
    -- 참가자 명단(100명이면 수 KB): 꼭 필요한 값만, 가상·나 표시는 해당될 때만 넣어 가볍게
    -- 큰 방(150명 넘음)에선 폰에 명단을 안 보낸다: 1000명이면 응답마다 60KB × 1000명. 폰은 명단을 열 때 hq_roster 로 받는다
    'roster', case when s.phase = 'q' or (p_player is not null and (select count(*) from hq_players) > 150) then null else (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', x.name, 'score', x.score, 'rank', x.rank,
          'bot', nullif(x.is_bot, false), 'is_me', nullif(x.id = p_player, false))) order by x.score desc, x.created_at), '[]') from (
        select name, score, is_bot, id, created_at, rank() over (order by score desc)::int as rank from hq_players) x) end,
    'me', me,
    'question', case when q.idx is null then null else jsonb_build_object(
        'idx', q.idx, 'round', q.round, 'type', q.type, 'q', q.q, 'practice', q.practice, 'hints', q.hints, 'opts', q.opts, 'limit_sec', case when v_vote then 30 else q.limit_sec end, 'cap_vote', v_vote, 'is_bet', q.is_bet, 'x2', coalesce(q.x2, false) and not q.practice,
        'has_image', exists (select 1 from hq_images where idx = q.idx), 'reveal', q.reveal, 'music', q.media <> '' or exists (select 1 from hq_audio where idx = q.idx),
        'answer', case when revealed then case when v_ref is not null then v_win else q.answer end end,
        'alt', case when revealed then case when v_ref is not null then coalesce(v_alt, '[]') else q.alt end end,
        'ref', v_ref is not null, 'secret', v_secret,
        'note', case when revealed and not v_secret then q.note end) end,
    'submitted', case when v_cap and s.phase = 'q' and not v_vote then (select count(*) from hq_captions c where c.qi = s.qi and c.at <= now() and not c.hidden)
                      else (select count(*) from hq_answers a where a.qi = s.qi and a.at <= now()) end,
    -- 숫자 맞히기: 공개 때 가장 가까운 3명과 평균
    'near', case when revealed and q.type = 'unique' then (select jsonb_build_object(
        'top', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'v', a.choice) order by a.choice), '[]') from (
                 select player_id, choice from hq_answers a2 where a2.qi = s.qi and a2.at <= now()
                   and (select count(*) from hq_answers a3 where a3.qi = s.qi and a3.at <= now() and a3.choice = a2.choice) = 1 order by choice limit 3) a join hq_players p on p.id = a.player_id),
        'dup', (select coalesce(jsonb_agg(jsonb_build_object('v', choice, 'n', n) order by choice), '[]') from (select choice, count(*) n from hq_answers where qi = s.qi and at <= now() group by choice having count(*) > 1 and choice < coalesce(q.answer, 1000) order by choice limit 6) d),
        'n', (select count(*) from hq_answers where qi = s.qi and at <= now())))
      when revealed and q.type in ('num', 'stop') then (select jsonb_build_object(
        'top', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'v', a.choice) order by abs(a.choice - q.answer), a.at), '[]') from (
                 select * from hq_answers a2 where a2.qi = s.qi and a2.at <= now() order by abs(a2.choice - q.answer), a2.at limit 3) a join hq_players p on p.id = a.player_id),
        'avg', (select round(avg(choice)) from hq_answers where qi = s.qi and at <= now()),
        'n', (select count(*) from hq_answers where qi = s.qi and at <= now()))) end,
    'dist', case when revealed and not v_secret then (
        select jsonb_agg(coalesce((select count(*) from hq_answers a where a.qi = coalesce(v_ref, s.qi) and a.choice = i), 0) order by i)
        from generate_series(0, hq_nopts(q) - 1) i) end,
    'bets_humans', case when s.phase = 'bet' then (select count(*) from hq_bets b join hq_players pl on pl.id = b.player_id where not pl.is_bot) end,
    'bets', case when s.phase = 'bet' then (
        select jsonb_build_object('0', count(*) filter (where pct = 0), '50', count(*) filter (where pct = 50), '100', count(*) filter (where pct = 100)) from hq_bets) end,
    -- 개인 순위 TOP 10. prev_rank 로 순위 변동 화살표를 그린다.
    -- 이번 문제에서 점수를 가장 많이 얻은 5명(정답 공개 때만)
    'round_top', case when s.phase = 'answer' then (select coalesce(jsonb_agg(x order by x.gain desc, x.created_at), '[]') from (
        select name, last_gain as gain, last_bonus as bonus, created_at, id = p_player as is_me,
               case when coalesce(q.is_bet, false) then (select pct from hq_bets b where b.player_id = hq_players.id) end as bet
          from hq_players where last_gain > 0 order by last_gain desc, created_at limit 5) x) end,
    'ranking', (select coalesce(jsonb_agg(x order by x.rank, x.created_at), '[]') from (
        select name, score, last_gain as gain, prev_rank, streak, created_at, id = p_player as is_me,
               case when s.phase = 'answer' then last_bonus end as bonus,
               rank() over (order by score desc)::int as rank,
               -- 올인 베팅 문제 동안: 이 사람이 건 비율(100 올인 / 50 반만 / 0 안 걸기)
               case when s.phase = 'bet' or (s.phase in ('q', 'answer') and coalesce(q.is_bet, false))
                    then (select pct from hq_bets b where b.player_id = hq_players.id) end as bet
        from hq_players where active order by score desc, created_at limit 10) x),
    'winners', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'is_me', id = p_player)), '[]') from hq_players where id = any(select unnest(winner_ids) from hq_draw where id = 1)),
    'lucky_all', case when s.phase in ('draw','end') then (select coalesce(jsonb_agg(name order by name), '[]') from hq_players where won) end,
    'prize', case when s.phase = 'prize' then (select jsonb_build_object('id', pz.id, 'name', pz.name, 'cnt', pz.cnt, 'drawn_at', pz.drawn_at,
        'img', (select ver from hq_gift_img where key = 'p:' || pz.id),
        'idx', (select count(*) from hq_prizes x where (x.ord, x.id) <= (pz.ord, pz.id)), 'total', (select count(*) from hq_prizes),
        'next_name', (select name from hq_prizes x where x.drawn_at is null and x.id <> pz.id order by ord, id limit 1),
        'winners', (select coalesce(jsonb_agg(jsonb_build_object('name', pl.name, 'is_me', pl.id = p_player) order by array_position(pz.winners, pl.id)), '[]') from hq_players pl where pl.id = any(pz.winners)),
        'pool', (select coalesce(jsonb_agg(name), '[]') from (select name from hq_players where not won order by md5(id::text || pz.id::text) limit 40) z))
      from hq_prizes pz where pz.id = s.prize_id) end,
    'awards', case when s.use_awards then s.awards else '[]'::jsonb end,
    'awards_list', s.awards,
    'awards_img', (select coalesce(jsonb_agg((select ver from hq_gift_img where key = 'a:' || n) order by n), '[]') from generate_series(1, greatest(jsonb_array_length(s.awards), 1)) n),
    'use_awards', s.use_awards,
    'award_step', s.award_step, 'award_at', s.award_at,
    'use_prize', s.use_prize,
    'prize_n', (select count(*) from hq_prizes),
    'prize_people', (select coalesce(sum(cnt), 0) from hq_prizes),
    'song_phone_on', s.song_phone,
    'song_phone', s.song_phone and exists (select 1 from hq_audio where idx = s.qi),
    'next_song', revealed and s.song_phone and exists (select 1 from hq_audio where idx = s.qi + 1),
    'slide', s.slide, 'slides', s.slides,
    'end_msg', s.end_msg, 'end_credits', case when s.phase = 'end' then s.end_credits end,
    'reactions', case when revealed then (select coalesce(jsonb_object_agg(kind, n), '{}') from hq_reactions where qi = s.qi) end,
    'end_stats', case when s.phase = 'end' then jsonb_build_object(
        'streak_king', (select jsonb_build_object('name', name, 'n', max_streak) from hq_players where max_streak > 0 order by max_streak desc, score desc limit 1),
        'questions', (select count(*) from hq_questions where type <> 'poll' and not practice),
        'answers', (select count(*) from hq_answers)) end,
    'drawn_at', s.drawn_at,
    'drawn', (select count(*) from hq_players where won),
    'spin', case when s.phase = 'draw' then (select coalesce(jsonb_agg(name), '[]') from (select name from hq_players order by random() limit 30) z) end
  ) || jsonb_build_object(   -- jsonb_build_object 인자는 100개까지라 따로 붙인다
    -- 퀴즈 번호: 연습·투표를 뺀 몇 번째 문제인지 / 전체 몇 문제인지(투표가 앞에 끼어도 Q1부터), 연습 번호
    'qno', (select count(*) from hq_questions where not practice and type <> 'poll' and idx <= s.qi),
    'qn', (select count(*) from hq_questions where not practice and type <> 'poll'),
    'pno', (select count(*) from hq_questions where practice and idx <= s.qi),
    -- 제목학원: 투표·공개 때 제목 목록(모두 같은 순서로 섞음). 이름은 공개 때 TOP 3 만
    'captions', case when v_cap and (v_vote or revealed) then (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 't', x.text,
          'mine', nullif(x.player_id = p_player, false), 'n', case when revealed then x.n end,
          'rank', case when revealed and x.n > 0 and x.rk <= 3 then x.rk end,
          'name', case when revealed and x.n > 0 and x.rk <= 3 then x.name end)) order by md5(x.id::text || s.qi)), '[]')
        from (select c.id, c.text, c.player_id, pl.name, v.n, dense_rank() over (order by v.n desc)::int rk
                from hq_captions c join hq_players pl on pl.id = c.player_id
                cross join lateral (select count(*)::int n from hq_answers a where a.qi = s.qi and a.choice = c.id and a.at <= now()) v
               where c.qi = s.qi and not c.hidden and c.at <= now()) x) end
  );
end $$;

-- 진행자 ----------------------------------------------------------------
create or replace function hq_admin(p_pin text, p_action text, p_arg jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare s hq_state; nq hq_questions; n int; i int; c_cat text; c_round text;
begin
  perform hq_enter();   -- 방 코드(요청 헤더 x-hq-room)가 있으면 그 방의 테이블을 쓴다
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
      -- 제목학원: 첫 번째 누름은 '투표 열기', 두 번째가 결과 공개
      if s.cap_vote_at is null and exists (select 1 from hq_questions where idx = s.qi and type = 'caption') then
        perform hq_cap_vote();
      else
        perform hq_reveal();
      end if;
    elsif s.phase = 'final' then
      -- 퀴즈 시상: 버튼 한 번에 한 등수씩(N등 → 1등), 그다음 전체 목록
      if s.use_awards and jsonb_array_length(s.awards) > 0 and s.award_step <= jsonb_array_length(s.awards) then
        update hq_state set award_step = award_step + 1, award_at = now(), updated_at = now() where id = 1;
      -- 랜덤 경품 추첨을 켰고 경품이 있으면 첫 경품을 무대에 올린다. 아니면 바로 마무리
      elsif s.use_prize and exists (select 1 from hq_prizes) then
        update hq_state set phase = 'prize', prize_id = (select id from hq_prizes order by drawn_at is not null, ord, id limit 1), updated_at = now() where id = 1;
      else
        update hq_state set phase = 'end', updated_at = now() where id = 1;
      end if;
    elsif s.phase = 'prize' then
      -- 버튼 한 번에 한 단계씩: 지금 경품이 아직이면 추첨 → 다 뽑혔으면 다음 경품을 무대에 → 남은 게 없으면 마무리
      if exists (select 1 from hq_prizes where id = s.prize_id and drawn_at is null) then
        perform hq_admin(p_pin, 'prize_draw', jsonb_build_object('id', s.prize_id));
      elsif exists (select 1 from hq_prizes where drawn_at is null) then
        update hq_state set prize_id = (select id from hq_prizes where drawn_at is null order by ord, id limit 1), updated_at = now() where id = 1;
      else
        update hq_state set phase = 'end', updated_at = now() where id = 1;
      end if;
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
    if s.phase = 'q' and s.cap_vote_at is not null then
      -- 제목학원 투표 열기 취소: 표를 지우고 다시 쓰기 구간으로(20초 더 쓸 수 있게)
      delete from hq_answers where qi = s.qi;
      update hq_state set cap_vote_at = null, updated_at = now(),
        q_started_at = now() - make_interval(secs => greatest(coalesce((select limit_sec from hq_questions where idx = s.qi), 60) - 20, 0))
      where id = 1;
    elsif s.phase = 'q' then
      -- 문제 열기 취소: 이 문제 답안을 지우고 직전 단계로(시간은 다시 열 때 새로 시작)
      delete from hq_answers where qi = s.qi;
      delete from hq_captions where qi = s.qi;
      update hq_players set card = null, card_qi = null, card_hide = null where card_qi = s.qi;
      update hq_state set qi = qi - 1, q_started_at = null, updated_at = now(),
        phase = case when exists (select 1 from hq_questions where idx = s.qi and is_bet) then 'bet'
                     when s.qi = 0 then 'lobby' else 'answer' end
      where id = 1;
      update hq_state set phase_at = now() - interval '120 seconds' where id = 1 and phase = 'answer';   -- 직전 정답 화면의 마지막 장면으로
    elsif s.phase = 'answer' then
      -- 정답 공개 취소: 점수·연속 기록을 공개 직전으로 되돌리고 다시 '문제 푸는 중'으로
      update hq_players set score = prev_score, streak = prev_streak, max_streak = prev_max_streak,
        active = prev_active, last_gain = 0, last_bonus = '{}' where true;
      update hq_questions set answer = null, alt = '[]' where idx = s.qi and type in ('survey', 'minority', 'unique');
      delete from hq_reactions where qi = s.qi;
      -- 남은 시간부터 이어서 푼다(최소 10초 보장). '이전'을 두 번 눌러 시작 시각이 비어 있으면(음수 경과) 처음부터 → 제한 시간보다 길어지지 않게 0초 아래로 안 내려간다. 이미 낸 답은 그 시각을 같이 옮겨 점수가 그대로 유지된다
      i := coalesce((select limit_sec from hq_questions where idx = s.qi), 15);
      update hq_answers set at = least(now(), at + ((now() - greatest(interval '0', least(coalesce(s.phase_at, now()) - coalesce(s.q_started_at, now()), make_interval(secs => greatest(i - 10, 0))))) - coalesce(s.q_started_at, now())))
       where qi = s.qi and at <= coalesce(s.phase_at, now());
      update hq_state set phase = 'q', song_wait = false, updated_at = now(),
        q_started_at = now() - greatest(interval '0', least(coalesce(s.phase_at, now()) - coalesce(s.q_started_at, now()), make_interval(secs => greatest(i - 10, 0))))
      where id = 1;
      -- 제목학원: 투표 구간으로 돌아가 남은 투표 시간부터(최소 10초)
      if s.cap_vote_at is not null then
        update hq_state set cap_vote_at = now() - greatest(interval '0', least(coalesce(s.phase_at, now()) - s.cap_vote_at, interval '20 seconds')) where id = 1;
      end if;
    elsif s.phase = 'bet' then
      update hq_state set phase = case when s.qi < 0 then 'lobby' else 'answer' end, updated_at = now() where id = 1;
    elsif s.phase = 'final' then
      if s.award_step > 0 then                       -- 시상 한 등수 되돌리기(이름은 바로 보이게)
        update hq_state set award_step = award_step - 1, award_at = now() - interval '60 seconds', updated_at = now() where id = 1;
      else
        update hq_state set phase = 'answer', updated_at = now() where id = 1;
        update hq_state set phase_at = now() - interval '120 seconds' where id = 1;   -- 정답 공개 장면은 처음부터 다시 돌지 않게
      end if;
    elsif s.phase = 'draw' then
      update hq_state set phase = 'final', winner_ids = '{}', updated_at = now() where id = 1;
      update hq_draw set winner_ids = '{}' where id = 1;
    elsif s.phase = 'prize' then
      if exists (select 1 from hq_prizes where id = s.prize_id and drawn_at is not null) then
        -- 방금 한 추첨 취소: 당첨을 지우고 이 경품 대기 화면으로(다시 누르면 새로 뽑는다)
        update hq_players set won = false where id = any(select unnest(winners) from hq_prizes where id = s.prize_id);
        update hq_prizes set winners = '{}', drawn_at = null where id = s.prize_id;
        update hq_state set updated_at = now() where id = 1;
      elsif exists (select 1 from hq_prizes where drawn_at is not null) then
        -- 다음 경품을 너무 일찍 올렸으면: 직전에 뽑은 경품 결과 화면으로
        update hq_state set prize_id = (select id from hq_prizes where drawn_at is not null order by drawn_at desc limit 1), updated_at = now() where id = 1;
        update hq_state set phase_at = now() - interval '120 seconds' where id = 1;
      else
        update hq_state set phase = 'final', updated_at = now() where id = 1;
        update hq_state set award_step = coalesce(jsonb_array_length(awards), 0) + 1, award_at = now() - interval '60 seconds',
          phase_at = now() - interval '120 seconds' where id = 1;   -- 시상은 전체 목록 화면으로 바로
      end if;
    elsif s.phase = 'end' then
      update hq_state set phase = case when s.use_prize and exists (select 1 from hq_prizes) then 'prize' else 'final' end, updated_at = now() where id = 1;
      update hq_state set award_step = coalesce(jsonb_array_length(awards), 0) + 1, award_at = now() - interval '60 seconds',
        phase_at = now() - interval '120 seconds' where id = 1 and phase = 'final';
    end if;

  elsif p_action = 'skip' then                      -- 문제 건너뛰기: 이 문제 답안을 지우고 점수 없이 다음 단계로
    if p_arg ? 'from_phase' and (p_arg->>'from_phase' <> s.phase or (p_arg->>'from_qi')::int <> s.qi) then
      return jsonb_build_object('ok', true, 'skipped', true);
    end if;
    if s.phase <> 'q' then raise exception 'NOT_OPEN'; end if;
    delete from hq_answers where qi = s.qi;
    delete from hq_captions where qi = s.qi;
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
    delete from hq_captions where qi = s.qi;
    delete from hq_reactions where qi = s.qi;
    update hq_players set card = null, card_qi = null, card_hide = null where card_qi = s.qi;
    -- 원래 문제의 영역: 은행에서 온 문제면 그 카테고리, 아니면 회차 이름으로 짐작
    c_cat := (select cat from hq_bank where q = nq.q and media = nq.media limit 1);
    update hq_bank set flagged = true where q = nq.q and media = nq.media;
    if c_cat is null then
      c_cat := case when nq.is_bet then '베팅' else (select v.cat from (values ('추억', '추억 소환'), ('다수결', '100명에게 물었습니다'), ('요즘 말', '요즘 말 테스트'),
        ('가요', '추억의 가요'), ('회사', '회사 생활'), ('소수결', '소수가 이긴다'), ('예능', '예능·드라마 소환'), ('이모지', '이모지 퀴즈'),
        ('노래', '노래 퀴즈'), ('상식', '상식 퀴즈'), ('과학', '과학 상식'), ('학창시절', '학창 시절 소환'), ('게임', '게임·인터넷 추억'), ('트렌드', '요즘 트렌드'), ('인물', '요즘 인물 퀴즈'), ('숫자', '숫자 맞히기'), ('우리 부서', '우리 부서 퀴즈'), ('두뇌', '두뇌 게임'), ('사진', '사진 퀴즈')) v(cat, r) where v.r = nq.round) end;
    end if;
    -- 같은 영역 → (없으면) 아무 영역. 이미 세트에 있는 문제·주제, 교체된 문제는 뺀다. 사진 문제는 사진까지 함께 가져온다.
    select b.id, b.cat into n, c_round from hq_bank b
      where not b.flagged and b.type not in ('num', 'stop', 'unique', 'caption') and (b.cat = '베팅') = nq.is_bet
        and (s.pack = 'mixed' or b.pack in (s.pack, 'all'))
        and not exists (select 1 from hq_questions x where x.q = b.q and x.media = b.media)
      order by (b.cat = coalesce(c_cat, '')) desc, b.used, random() limit 1;
    if n is null then raise exception 'NO_SPARE'; end if;
    delete from hq_images where idx = s.qi;
    delete from hq_audio where idx = s.qi;
    update hq_questions q set type = b.type, q = b.q, opts = b.opts, answer = b.answer, note = b.note, host = b.host, media = b.media, hints = b.hints,
        alt = '[]', reveal = b.reveal, pinned = false, limit_sec = case when b.type = 'stop' then b.answer / 1000 + 8 when b.type = 'unique' then 20 when jsonb_array_length(b.hints) > 0 then 22 when b.media <> '' or b.reveal <> '' then 25 else 15 end,
        round = case when b.cat = coalesce(c_cat, '') then q.round else coalesce((select v.r from (values ('추억', '추억 소환'), ('다수결', '100명에게 물었습니다'), ('요즘 말', '요즘 말 테스트'),
          ('가요', '추억의 가요'), ('회사', '회사 생활'), ('소수결', '소수가 이긴다'), ('예능', '예능·드라마 소환'), ('이모지', '이모지 퀴즈'),
          ('노래', '노래 퀴즈'), ('상식', '상식 퀴즈'), ('과학', '과학 상식'), ('학창시절', '학창 시절 소환'), ('게임', '게임·인터넷 추억'), ('트렌드', '요즘 트렌드'), ('인물', '요즘 인물 퀴즈'), ('숫자', '숫자 맞히기'), ('우리 부서', '우리 부서 퀴즈'), ('사진', '사진 퀴즈'), ('베팅', '올인 베팅')) v(cat, r) where v.cat = b.cat), q.round) end
      from hq_bank b where b.id = n and q.idx = s.qi;
    insert into hq_images (idx, data) select s.qi, data from hq_bank_img where bank_id = n;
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

  elsif p_action = 'rename' then                    -- 진행자가 참가자 닉네임 고치기(팀 번호 빠뜨림 등). 기록은 그대로
    if char_length(btrim(coalesce(p_arg->>'to', ''))) not between 1 and 12 then raise exception 'BAD_NAME'; end if;
    if exists (select 1 from hq_players where name <> p_arg->>'name' and lower(replace(name, ' ', '')) = lower(replace(btrim(p_arg->>'to'), ' ', ''))) then raise exception 'NAME_TAKEN'; end if;
    update hq_players set name = regexp_replace(btrim(p_arg->>'to'), '\s+', ' ', 'g') where name = p_arg->>'name';
    return jsonb_build_object('ok', true);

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
        from hq_questions q where not q.practice and q.idx <= s.qi) y),
      -- 퀴즈 시상 선물 목록(1등부터) · 랜덤 경품 당첨자(추첨한 것만, 뽑힌 순서대로)
      'awards', coalesce(s.awards, '[]'::jsonb),
      'prizes', (select coalesce(jsonb_agg(jsonb_build_object('name', z.name, 'cnt', z.cnt,
          'winners', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'bot', p.is_bot) order by array_position(z.winners, p.id)), '[]') from hq_players p where p.id = any(z.winners)))
          order by z.ord, z.id), '[]') from hq_prizes z where z.drawn_at is not null));

  elsif p_action = 'bank_delete' then               -- 은행에서 여러 문제 지우기({"ids":[..]}). 지운 문제는 기억해서 파일을 다시 적용해도 안 살아난다
    if hq_room() is not null then raise exception 'ROOM_NO_BANK_EDIT'; end if;
    insert into hq_bank_deleted (q, media) select q, media from hq_bank where id in (select (jsonb_array_elements_text(p_arg->'ids'))::int) on conflict do nothing;
    delete from hq_bank where id in (select (jsonb_array_elements_text(p_arg->'ids'))::int);
    return jsonb_build_object('ok', true, 'left', (select count(*) from hq_bank));

  elsif p_action = 'bank_new' then                  -- 진행자가 은행에 새 문제 만들기
    if hq_room() is not null then raise exception 'ROOM_NO_BANK_EDIT'; end if;
    if coalesce(trim(p_arg->>'q'), '') = '' then raise exception 'BAD_QUESTION'; end if;
    if p_arg->>'type' not in ('ox', 'mc', 'num', 'survey', 'minority', 'stop', 'unique') then raise exception 'BAD_QUESTION'; end if;
    -- 사진 문제는 문구가 같으면 다른 사진을 덮어쓰게 되므로 막는다
    if coalesce(p_arg->>'img', '') <> '' and exists (select 1 from hq_bank b join hq_bank_img i on i.bank_id = b.id where b.q = trim(p_arg->>'q') and b.media = '') then raise exception 'DUP_QUESTION'; end if;
    delete from hq_bank_deleted where q = trim(p_arg->>'q') and media = '';
    insert into hq_bank (cat, diff, type, q, opts, answer, note, host, topic, media, pack, hints, reveal)
    values (coalesce(nullif(p_arg->>'cat', ''), '상식'), least(greatest(coalesce((p_arg->>'diff')::int, 2), 1), 3), p_arg->>'type', trim(p_arg->>'q'),
            coalesce(p_arg->'opts', '[]'), (p_arg->>'answer')::int, coalesce(p_arg->>'note', ''), coalesce(p_arg->>'host', ''), '', '',
            case when p_arg->>'pack' in ('boss', 'peer', 'all') then p_arg->>'pack' else 'all' end, coalesce(p_arg->'hints', '[]'), coalesce(p_arg->>'reveal', ''))
    on conflict (q, media) do update set hints = excluded.hints, cat = excluded.cat, diff = excluded.diff, type = excluded.type, opts = excluded.opts, answer = excluded.answer, note = excluded.note, pack = excluded.pack, reveal = excluded.reveal;
    -- 사진 문제: 사진(축소한 JPEG)과 출처를 따로 저장
    if coalesce(p_arg->>'img', '') like 'data:image/%' then
      insert into hq_bank_img (bank_id, data, credit) select id, p_arg->>'img', coalesce(p_arg->>'credit', '') from hq_bank where q = trim(p_arg->>'q') and media = ''
      on conflict (bank_id) do update set data = excluded.data, credit = excluded.credit;
    end if;
    return jsonb_build_object('ok', true);

  elsif p_action = 'bank_update' then               -- 은행 문제 고치기(난이도만 바꿔도 됨). 주어진 칸만 바꾼다
    if hq_room() is not null then raise exception 'ROOM_NO_BANK_EDIT'; end if;
    update hq_bank set
      cat = coalesce(nullif(p_arg->>'cat', ''), cat), diff = coalesce(least(greatest((p_arg->>'diff')::int, 1), 3), diff),
      type = coalesce(nullif(p_arg->>'type', ''), type), q = coalesce(nullif(trim(p_arg->>'q'), ''), q),
      opts = coalesce(p_arg->'opts', opts), answer = case when p_arg ? 'answer' then (p_arg->>'answer')::int else answer end,
      note = coalesce(p_arg->>'note', note), hints = coalesce(p_arg->'hints', hints), pack = case when p_arg->>'pack' in ('boss', 'peer', 'all') then p_arg->>'pack' else pack end,
      reveal = coalesce(p_arg->>'reveal', reveal)
    where id = (p_arg->>'id')::int;
    if coalesce(p_arg->>'img', '') like 'data:image/%' then
      insert into hq_bank_img (bank_id, data, credit) values ((p_arg->>'id')::int, p_arg->>'img', coalesce(p_arg->>'credit', ''))
      on conflict (bank_id) do update set data = excluded.data, credit = excluded.credit;
    elsif p_arg ? 'credit' then
      update hq_bank_img set credit = p_arg->>'credit' where bank_id = (p_arg->>'id')::int;
    end if;
    return jsonb_build_object('ok', true);

  -- ---------- 경품 추첨 ----------
  elsif p_action = 'prize_list' then
    return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'cnt', p.cnt, 'drawn', p.drawn_at is not null, 'img', (select ver from hq_gift_img where key = 'p:' || p.id),
              'winners', (select coalesce(jsonb_agg(pl.name), '[]') from hq_players pl where pl.id = any(p.winners))) order by p.ord, p.id), '[]') from hq_prizes p);

  elsif p_action = 'prize_add' then                 -- {"name":"에어팟","cnt":2}
    if coalesce(trim(p_arg->>'name'), '') = '' then raise exception 'BAD_QUESTION'; end if;
    insert into hq_prizes (ord, name, cnt) values (coalesce((select max(ord) + 1 from hq_prizes), 0), trim(p_arg->>'name'), least(greatest(coalesce((p_arg->>'cnt')::int, 1), 1), 20));
    return jsonb_build_object('ok', true);

  elsif p_action = 'prize_update' then              -- {"id":1,"name":"5만원 경품","cnt":3} 아직 안 뽑은 경품만
    update hq_prizes set name = coalesce(nullif(left(trim(p_arg->>'name'), 30), ''), name),
                         cnt = least(greatest(coalesce((p_arg->>'cnt')::int, cnt), 1), 20)
     where id = (p_arg->>'id')::int and drawn_at is null;
    return jsonb_build_object('ok', true);

  elsif p_action = 'prize_reset' then               -- 추첨 결과만 지우기(경품 목록은 그대로) → 다음 행사에 다시 쓴다
    update hq_prizes set winners = '{}', drawn_at = null where true;
    update hq_players set won = false where true;
    if s.phase = 'prize' then update hq_state set updated_at = now() where id = 1; end if;
    return jsonb_build_object('ok', true);

  elsif p_action = 'gift_img' then                 -- {"key":"p:3"|"a:1", "data":"data:image/jpeg..."} data 없으면 지우기
    if p_arg->>'key' !~ '^(p|a):[0-9]+$' then raise exception 'BAD_QUESTION'; end if;
    if coalesce(p_arg->>'data', '') = '' then delete from hq_gift_img where key = p_arg->>'key';
    else
      if left(p_arg->>'data', 11) <> 'data:image/' then raise exception 'BAD_IMAGE'; end if;
      insert into hq_gift_img (key, data, ver) values (p_arg->>'key', p_arg->>'data', (extract(epoch from now()) * 1000)::bigint)
        on conflict (key) do update set data = excluded.data, ver = excluded.ver;
    end if;
    return jsonb_build_object('ok', true);

  elsif p_action = 'prize_remove' then
    delete from hq_gift_img where key = 'p:' || (p_arg->>'id');
    delete from hq_prizes where id = (p_arg->>'id')::int;
    return jsonb_build_object('ok', true);

  elsif p_action = 'prize_show' then                -- 무대에 올리기(아직 안 뽑음): 두근두근 대기 화면
    update hq_state set phase = 'prize', prize_id = (p_arg->>'id')::int, updated_at = now() where id = 1;

  elsif p_action = 'prize_draw' then                -- {"id":1, "exclude_top":true, "redraw":false}
    if exists (select 1 from hq_prizes where id = (p_arg->>'id')::int and drawn_at is not null) and not coalesce((p_arg->>'redraw')::boolean, false) then
      update hq_state set phase = 'prize', prize_id = (p_arg->>'id')::int where id = 1;
      return jsonb_build_object('ok', true, 'skipped', true);   -- 재전송·연타
    end if;
    -- 다시 뽑기: 지난 당첨자는 won 그대로 두어 다시 안 뽑힌다(자리에 없던 사람 제외 효과)
    -- 후보: 아직 안 뽑힌 사람 중 퀴즈 시상자(시상 등수만큼, 선물 미정이면 1~3등, 시상을 안 하면 0명)를 뺀 전원.
    -- 가상 참가자(리허설)도 같이 뽑는다: 실제 1명 + 가상 동료로 연습해도 인원수대로 추첨된다. 실제 행사엔 가상 참가자가 없다
    update hq_prizes p set drawn_at = now(), winners = coalesce((select array_agg(id) from (
        with r as (select id, won, is_bot, row_number() over (order by active desc, score desc, created_at) rk from hq_players),
             e as (select * from r where not r.won and r.rk > case when not s.use_awards then 0 else coalesce(nullif(jsonb_array_length(s.awards), 0), 3) end)
        select id from e order by random() limit p.cnt) z), '{}')
    where p.id = (p_arg->>'id')::int;
    update hq_players set won = true where id = any(select unnest(winners) from hq_prizes where id = (p_arg->>'id')::int);
    update hq_state set phase = 'prize', prize_id = (p_arg->>'id')::int, updated_at = now() where id = 1;
    if (select cardinality(winners) from hq_prizes where id = (p_arg->>'id')::int) = 0 then raise exception 'NO_CANDIDATE'; end if;

  elsif p_action = 'awards_set' then               -- {"list":["15만원 상품권", ...]} 1등부터 순서대로
    -- 시상 인원 = 목록 길이(선물 이름이 비어 있어도 인원은 그대로). updated_at 은 안 건드린다(시상 화면 박자 유지)
    update hq_state set awards = coalesce((select jsonb_agg(left(trim(x), 30) order by ord_n) from jsonb_array_elements_text(coalesce(p_arg->'list', '[]')) with ordinality t(x, ord_n) where ord_n <= 10), '[]') where id = 1;
    return (select awards from hq_state where id = 1);

  elsif p_action = 'prize_end' then                 -- 추첨 무대 닫고 마무리 화면으로
    update hq_state set phase = 'end', updated_at = now() where id = 1;

  elsif p_action = 'goto' then                      -- 연습용: 원하는 문제로 바로 이동(그 문제부터 답안·카드를 지우고 새로 연다)
    n := least(greatest((p_arg->>'qi')::int, 0), (select count(*) from hq_questions) - 1);
    delete from hq_answers where qi >= n;
    delete from hq_captions where qi >= n;
    update hq_players set card = null, card_qi = null, card_hide = null where card_qi >= n;
    update hq_state set qi = n - 1, winner_ids = '{}', drawn_at = null, updated_at = now() where id = 1;
    update hq_draw set winner_ids = '{}' where id = 1;
    if (select is_bet from hq_questions where idx = n) then
      update hq_state set phase = 'bet', q_started_at = null where id = 1;
    else
      perform hq_open_q();
    end if;

  elsif p_action = 'slides_set' then               -- 시간 장표 목록 통째로
    update hq_state set slides = coalesce(p_arg->'list', '[]'), updated_at = now() where id = 1;

  elsif p_action = 'slide' then                    -- 시간 장표 띄우기 {"i":번호} / 끄기 {"i":null}
    update hq_state set slide = case when p_arg->>'i' is null or jsonb_array_length(slides) = 0 then null
                                     else greatest(0, least((p_arg->>'i')::int, jsonb_array_length(slides) - 1)) end,
                        updated_at = now() where id = 1;

  elsif p_action = 'end_msg' then
    update hq_state set end_msg = left(coalesce(p_arg->>'msg', ''), 120), updated_at = now() where id = 1;

  elsif p_action = 'bots' and coalesce((p_arg->>'team')::boolean, false) then
    -- 팀 리허설: 이 방의 이름 투표 보기(사람 이름들)로 가상 참가자를 만들어 1·2·3팀을 같은 인원으로 채운다.
    -- 이미 들어온 사람 이름은 건너뛴다. 실제 이름은 DB(문제 보기)에만 있고 코드에는 없다.
    declare nm text; t int; begin
      for nm in select x from jsonb_array_elements_text(coalesce((select opts from hq_questions where type = 'poll' and jsonb_array_length(opts) >= 6
                   and opts->>0 !~ '^[0-9]+점$' order by idx limit 1), '[]')) x loop
        exit when (select count(*) from hq_players) >= coalesce((p_arg->>'n')::int, 9);
        continue when exists (select 1 from hq_players where name like '%' || nm || '%');
        t := (select g from generate_series(1, 3) g order by (select count(*) from hq_players where name like g || '팀%'), g limit 1);
        insert into hq_players (name, table_no, is_bot) values (t || '팀 ' || nm, 0, true);
      end loop;
    end;
    return jsonb_build_object('ok', true, 'players', (select count(*) from hq_players));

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
    insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice, hints, x2, adlib)
    select (ord - 1)::int, coalesce(e->>'round', ''), e->>'type', e->>'q', coalesce(e->'opts', '[]'), (e->>'answer')::int,
           coalesce(e->>'note', ''), coalesce((e->>'is_bet')::boolean, false), coalesce((e->>'limit_sec')::int, 15), coalesce(e->>'host', ''), coalesce(e->>'reveal', ''), coalesce((e->>'pinned')::boolean, false), coalesce(e->>'media', ''), coalesce((e->>'practice')::boolean, false), coalesce(e->'hints', '[]'), coalesce((e->>'x2')::boolean, false), coalesce(e->'adlib', '{}')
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

  elsif p_action = 'script_list' then               -- 진행자가 고친 멘트·애드립 전부
    return (select coalesce(jsonb_object_agg(key, jsonb_strip_nulls(jsonb_build_object('say', say, 'adlib', adlib))), '{}') from hq_script);

  elsif p_action = 'script_set' then                -- {"key":"q:3:…","say":"…","adlib":["…"]} 둘 다 비우면 원래대로
    if coalesce(p_arg->>'key', '') = '' then raise exception 'BAD_KEY'; end if;
    if nullif(btrim(coalesce(p_arg->>'say', '')), '') is null and coalesce(jsonb_array_length(p_arg->'adlib'), 0) = 0 then
      delete from hq_script where key = p_arg->>'key';
    else
      insert into hq_script (key, say, adlib, updated_at)
      values (p_arg->>'key', nullif(btrim(coalesce(p_arg->>'say', '')), ''), case when coalesce(jsonb_array_length(p_arg->'adlib'), 0) > 0 then p_arg->'adlib' end, now())
      on conflict (key) do update set say = excluded.say, adlib = excluded.adlib, updated_at = now();
    end if;

  elsif p_action = 'script_reset_all' then          -- 고친 멘트 전부 원래대로
    delete from hq_script where true;

  elsif p_action = 'set_media' then                 -- 노래 시작 지점 저장 등: 한 문제의 노래 링크만 바꾼다(게임 중에도 가능)
    update hq_questions set media = coalesce(p_arg->>'media', '') where idx = (p_arg->>'idx')::int;

  elsif p_action = 'audio_get' then
    return to_jsonb((select data from hq_audio where idx = (p_arg->>'idx')::int));

  elsif p_action = 'flow_set' then                 -- {"awards":true,"prize":true} 게임 끝나고 할 것
    update hq_state set use_awards = coalesce((p_arg->>'awards')::boolean, use_awards),
                        use_prize = coalesce((p_arg->>'prize')::boolean, use_prize), updated_at = now() where id = 1;

  elsif p_action = 'song_go' then                  -- 노래 문제: 진행자가 노래를 튼다 → 이때부터 타이머·답 받기 시작
    if s.phase = 'q' and s.song_wait then
      update hq_answers set at = at - interval '1 day' + (now() - s.q_started_at) where qi = s.qi;   -- 미뤄 둔 리허설 봇 답을 노래 시작 기준으로
      update hq_state set q_started_at = now(), song_wait = false, updated_at = now() where id = 1;
    end if;

  elsif p_action = 'sound_test' then                -- {"idx":16} 대기 중 소리 테스트: 30초 동안 참가자 폰이 이 노래를 받을 수 있다
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    update hq_state set sound_test_idx = (p_arg->>'idx')::int, sound_test_at = now() where id = 1;

  elsif p_action = 'cap_list' then                 -- 제목학원: 지금 문제에 들어온 제목 전부(숨긴 것 포함, 이름 없이)
    return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 't', text, 'hidden', hidden) order by id), '[]') from hq_captions where qi = s.qi and at <= now());

  elsif p_action = 'cap_hide' then                 -- {"id":3,"hide":true} 부적절한 제목 숨기기/되살리기. 숨긴 제목에 간 표는 지워서 다시 투표하게
    if s.phase <> 'q' then raise exception 'NOT_OPEN'; end if;
    update hq_captions set hidden = coalesce((p_arg->>'hide')::boolean, true) where id = (p_arg->>'id')::int and qi = s.qi;
    if coalesce((p_arg->>'hide')::boolean, true) then delete from hq_answers where qi = s.qi and choice = (p_arg->>'id')::int; end if;
    update hq_state set updated_at = now() where id = 1;

  elsif p_action = 'song_phone' then               -- {"on":true} 올린 음원을 각자 폰에서 재생
    update hq_state set song_phone = coalesce((p_arg->>'on')::boolean, true), updated_at = now() where id = 1;

  elsif p_action = 'audio_list' then
    return (select coalesce(jsonb_agg(idx order by idx), '[]') from hq_audio);

  elsif p_action = 'images_list' then
    return (select coalesce(jsonb_agg(idx order by idx), '[]') from hq_images);

  elsif p_action = 'restart' then                   -- 한 판 더: 참가자는 그대로, 점수·답안·베팅·카드·추첨만 비운다. 가상 참가자는 뺀다.
    delete from hq_answers where true; delete from hq_captions where true; delete from hq_bets where true; delete from hq_reactions where true; delete from hq_players where is_bot;
    update hq_players set score = 0, active = false, won = false, prev_score = 0, prev_rank = null, last_gain = 0,
      streak = 0, max_streak = 0, last_bonus = '{}', card = null, card_qi = null, card_hide = null where true;
    update hq_state set phase = 'lobby', qi = -1, q_started_at = null, winner_ids = '{}', drawn_at = null, roulette = null, roulette_done = '{}', updated_at = now() where id = 1;
    update hq_draw set winner_ids = '{}' where id = 1;
    update hq_questions set answer = null, alt = '[]' where type in ('survey', 'minority', 'unique');  -- 지난 판에 정해진 다수결·소수결 정답 지우기
    update hq_prizes set winners = '{}', drawn_at = null where true;   -- 경품 목록은 남기고 당첨 기록만
    delete from hq_reactions where true;

  elsif p_action = 'reset' then                     -- 새 게임 / 행사 후 개인정보 삭제
    delete from hq_answers where true; delete from hq_captions where true; delete from hq_bets where true; delete from hq_reactions where true; delete from hq_players where true;
    update hq_state set phase = 'lobby', qi = -1, q_started_at = null, winner_ids = '{}', drawn_at = null, roulette = null, roulette_done = '{}', updated_at = now() where id = 1;
    update hq_draw set winner_ids = '{}' where id = 1;
    update hq_questions set answer = null, alt = '[]' where type in ('survey', 'minority', 'unique');  -- 지난 판에 정해진 다수결·소수결 정답 지우기
    update hq_prizes set winners = '{}', drawn_at = null where true;   -- 경품 목록은 남기고 당첨 기록만
    delete from hq_reactions where true;

  elsif p_action = 'current' then                   -- 진행자 전용: 지금 문제와 다음 문제의 정답·해설·멘트 (참가자에겐 공개 전까지 안 내려간다)
    return jsonb_build_object(
      'now', (select jsonb_build_object('idx', idx, 'answer', answer, 'alt', alt, 'note', note, 'host', host, 'media', media) from hq_questions where idx = s.qi),
      'next', (select jsonb_build_object('idx', idx, 'q', q, 'type', type, 'opts', opts, 'answer', answer, 'host', host, 'is_bet', is_bet, 'x2', coalesce(x2, false),
               'round', round, 'note', note, 'limit_sec', limit_sec, 'media', media,
               'reveal', reveal, 'has_image', exists (select 1 from hq_images i where i.idx = hq_questions.idx))
               from hq_questions where idx = s.qi + 1),
      'correct', (select count(*) from hq_answers a join hq_questions q on q.idx = a.qi where a.qi = s.qi and (a.choice = q.answer or q.alt @> to_jsonb(a.choice)) and a.at <= now()));

  elsif p_action = 'bank_stats' then                -- 문제 은행 현황: 카테고리 × 난이도 개수
    return (select coalesce(jsonb_object_agg(cat, x), '{}') from (
      select cat, jsonb_build_object('1', count(*) filter (where diff = 1), '2', count(*) filter (where diff = 2),
                                     '3', count(*) filter (where diff = 3)) x from hq_bank where (coalesce(p_arg->>'pack', '') in ('', 'mixed') or pack in (p_arg->>'pack', 'all')) group by cat) z);

  elsif p_action = 'bank_list' then                 -- 문제 은행 둘러보기: 카테고리별 전체 문제
    return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'cat', cat, 'diff', diff, 'type', type, 'q', q, 'opts', opts,
              'answer', answer, 'note', note, 'host', host, 'media', media, 'used', used, 'pack', pack, 'hints', hints, 'reveal', reveal, 'has_img', exists (select 1 from hq_bank_img i where i.bank_id = hq_bank.id), 'has_audio', exists (select 1 from hq_bank_audio a where a.bank_id = hq_bank.id), 'credit', (select credit from hq_bank_img i where i.bank_id = hq_bank.id)) order by cat, diff, id), '[]')
            from hq_bank where (coalesce(p_arg->>'cat', '') in ('', '전체') or cat = p_arg->>'cat') and (coalesce(p_arg->>'pack', '') in ('', 'mixed') or pack in (p_arg->>'pack', 'all')));

  elsif p_action = 'bank_add' then                  -- 은행 문제를 지금 세트에 넣기(베팅 문제 앞). 대기 단계에서만
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    if exists (select 1 from hq_questions q join hq_bank b on b.q = q.q and b.media = q.media where b.id = (p_arg->>'id')::int) then raise exception 'ALREADY_IN_SET'; end if;
    n := coalesce((select min(idx) from hq_questions where is_bet), (select count(*) from hq_questions));
    update hq_questions set idx = idx + 1000 where idx >= n;
    update hq_images set idx = idx + 1000 where idx >= n;
    update hq_audio set idx = idx + 1000 where idx >= n;
    insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, hints)
      select n, (case cat when '추억' then '추억 소환' when '가요' then '추억의 가요' when '노래' then '노래 퀴즈' when '요즘 말' then '요즘 말 테스트'
                 when '예능' then '예능·드라마 소환' when '회사' then '회사 생활' when '상식' then '상식 퀴즈' when '과학' then '과학 상식' when '다수결' then '100명에게 물었습니다'
                 when '소수결' then '소수가 이긴다' when '이모지' then '이모지 퀴즈' when '학창시절' then '학창 시절 소환' when '게임' then '게임·인터넷 추억' when '트렌드' then '요즘 트렌드' when '인물' then '요즘 인물 퀴즈' when '숫자' then '숫자 맞히기' when '우리 부서' then '우리 부서 퀴즈' when '두뇌' then '두뇌 게임' when '사진' then '사진 퀴즈' else '올인 베팅' end),
             type, q, opts, answer, note, false, case when type = 'stop' then answer / 1000 + 8 when type = 'unique' then 20 when jsonb_array_length(hints) > 0 then 22 when media <> '' or reveal <> '' then 25 else 15 end, host, reveal, false, media, hints
      from hq_bank where id = (p_arg->>'id')::int;
    insert into hq_images (idx, data) select n, data from hq_bank_img where bank_id = (p_arg->>'id')::int;
    insert into hq_audio (idx, data) select n, data from hq_bank_audio where bank_id = (p_arg->>'id')::int;
    update hq_questions set limit_sec = 25 where idx = n and exists (select 1 from hq_bank_audio where bank_id = (p_arg->>'id')::int);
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
                                                ('학창시절', '학창 시절 소환'), ('게임', '게임·인터넷 추억'), ('트렌드', '요즘 트렌드'), ('인물', '요즘 인물 퀴즈'), ('숫자', '숫자 맞히기'), ('우리 부서', '우리 부서 퀴즈'), ('두뇌', '두뇌 게임'), ('예능', '예능·드라마 소환'), ('이모지', '이모지 퀴즈'), ('노래', '노래 퀴즈'), ('상식', '상식 퀴즈'), ('과학', '과학 상식'), ('사진', '사진 퀴즈')) v(cat, r) loop
      insert into _pick (round, type, q, opts, answer, note, host, is_bet, limit_sec, reveal, pinned, bank_id, topic, media, hints)
      select c_round, u.type, u.q, u.opts, u.answer, u.note, u.host, false, case when u.type = 'stop' then u.answer / 1000 + 8 when u.type = 'unique' then 20 when jsonb_array_length(u.hints) > 0 then 22 when u.media <> '' or u.reveal <> '' or exists (select 1 from hq_bank_audio a where a.bank_id = u.id) then 25 else 15 end, u.reveal, false, u.id, nullif(u.topic, ''), u.media, u.hints
      from (select distinct on (case when b0.topic = '' then b0.id::text else b0.topic end) b0.*
            from hq_bank b0
            where b0.cat = c_cat and not b0.flagged and b0.type not in ('num', 'stop', 'unique', 'caption') and (coalesce(p_arg->>'pack', '') in ('', 'mixed') or b0.pack in (p_arg->>'pack', 'all')) and b0.diff >= coalesce((p_arg->>'min_diff')::int, 1)
              and (b0.topic = '' or b0.topic not in (select topic from _pick where topic is not null))
            order by case when b0.topic = '' then b0.id::text else b0.topic end, exists (select 1 from hq_bank_audio a where a.bank_id = b0.id) desc, b0.used, random()) u
      -- 음원을 올려 둔 노래 문제를 먼저 고른다(유튜브 링크만 있는 문제보다)
      order by exists (select 1 from hq_bank_audio a where a.bank_id = u.id) desc, u.used, random()
      limit greatest(coalesce((p_arg->'counts'->>c_cat)::int, 0), 0);
    end loop;
    if coalesce((p_arg->>'bet')::boolean, true) then
      insert into _pick (round, type, q, opts, answer, note, host, is_bet, limit_sec, reveal, pinned, bank_id)
        select '올인 베팅', type, q, opts, answer, note, host, true, 15, '', false, id
        from hq_bank where cat = '베팅' and not flagged and (coalesce(p_arg->>'pack', '') in ('', 'mixed') or pack in (p_arg->>'pack', 'all')) and (topic = '' or topic not in (select topic from _pick where topic is not null))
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
    n := (select count(*) from _pick where bank_id is not null and not is_bet and not practice and reveal = '');
    i := (select count(*) from _pick where reveal <> '' and not practice);
    update _pick p set sk = case
      when p.practice then -1e9 + p.ord
      when p.is_bet then 1e9
      when p.reveal <> '' then round((select count(*) from _pick x where x.reveal <> '' and not x.practice and x.ord < p.ord) * n::numeric / greatest(i, 1)) * 10
      when p.bank_id is not null then (select count(*) from _pick x where x.bank_id is not null and not x.is_bet and not x.practice and x.reveal = '' and x.ord < p.ord) * 10 + 5
      else 1e8 + p.ord end
    where true;  -- Supabase 는 WHERE 없는 UPDATE 를 막는다
    create temp table _ord on commit drop as select ord, row_number() over (order by sk, ord) - 1 as idx from _pick;
    create temp table _img on commit drop as
      select o.idx, i.data from _pick p join _ord o on o.ord = p.ord join hq_bank_img i on i.bank_id = p.bank_id;
    delete from hq_images where true;
    insert into hq_images (idx, data) select idx, data from _img;
    create temp table _aud on commit drop as
      select o.idx, a.data from _pick p join _ord o on o.ord = p.ord join hq_bank_audio a on a.bank_id = p.bank_id;
    delete from hq_audio where true;
    insert into hq_audio (idx, data) select idx, data from _aud;
    delete from hq_questions where true;
    insert into hq_questions (idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice, hints)
      select o.idx, round, type, q, opts, answer, note, is_bet, limit_sec, host, reveal, pinned, media, practice, hints from _pick p join _ord o on o.ord = p.ord;
    update hq_bank set used = used + 1 where id in (select bank_id from _pick where bank_id is not null);
    -- 마무리 화면 사진 출처: 이번 세트에 쓴 사진만
    update hq_state set end_credits = coalesce((select '사진 출처: ' || string_agg(distinct i.credit, ', ') from _pick p join hq_bank_img i on i.bank_id = p.bank_id where i.credit <> ''), '') where id = 1;
    update hq_state set pack = coalesce(nullif(p_arg->>'pack', ''), pack) where id = 1;
    return jsonb_build_object('ok', true, 'total', (select count(*) from _pick));

  elsif p_action = 'set_list' then                  -- 저장한 세트 목록(내용은 빼고)
    return (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', jsonb_array_length(qs), 'at', created_at) order by created_at desc), '[]') from hq_saved_sets);

  elsif p_action = 'set_save' then                  -- 지금 세트를 이름 붙여 저장(같은 이름이면 덮어쓰기). {"name":"2026 4Q 송년회"}
    if coalesce(trim(p_arg->>'name'), '') = '' then raise exception 'BAD_NAME'; end if;
    if not exists (select 1 from hq_questions) then raise exception 'EMPTY_SET'; end if;
    insert into hq_saved_sets (room, name, qs, imgs, auds, credits, awards, prizes, created_at) values (hq_room(), trim(p_arg->>'name'),
      (select jsonb_agg(to_jsonb(x) order by x.idx) from hq_questions x),
      (select coalesce(jsonb_agg(jsonb_build_object('idx', idx, 'data', data)), '[]') from hq_images),
      (select coalesce(jsonb_agg(jsonb_build_object('idx', idx, 'data', data)), '[]') from hq_audio),
      coalesce(s.end_credits, ''), s.awards,
      (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'cnt', p.cnt, 'img', g.data) order by p.ord, p.id), '[]')
         from hq_prizes p left join hq_gift_img g on g.key = 'p:' || p.id), now())
    on conflict (name) do update set qs = excluded.qs, imgs = excluded.imgs, auds = excluded.auds, credits = excluded.credits,
      awards = excluded.awards, prizes = excluded.prizes, created_at = now()
      where hq_saved_sets.room is not distinct from hq_room();
    if (select room from hq_saved_sets where name = trim(p_arg->>'name')) is distinct from hq_room() then raise exception 'SET_NAME_TAKEN'; end if;
    return jsonb_build_object('ok', true, 'n', (select count(*) from hq_questions));

  elsif p_action = 'set_load' then                  -- 저장한 세트를 그대로 불러오기(대기 단계에서만)
    if s.phase <> 'lobby' then raise exception 'ONLY_IN_LOBBY'; end if;
    if not exists (select 1 from hq_saved_sets where name = p_arg->>'name') then raise exception 'NO_SET'; end if;
    delete from hq_images where true; delete from hq_audio where true; delete from hq_questions where true;
    insert into hq_questions select * from jsonb_populate_recordset(null::hq_questions, (select qs from hq_saved_sets where name = p_arg->>'name'));
    insert into hq_images (idx, data) select (e->>'idx')::int, e->>'data' from hq_saved_sets, jsonb_array_elements(imgs) e where name = p_arg->>'name';
    insert into hq_audio (idx, data) select (e->>'idx')::int, e->>'data' from hq_saved_sets, jsonb_array_elements(auds) e where name = p_arg->>'name';
    update hq_questions set answer = null, alt = '[]' where type in ('survey', 'minority', 'unique');
    update hq_state set end_credits = (select credits from hq_saved_sets where name = p_arg->>'name') where id = 1;
    -- 세트에 저장된 시상·경품이 있으면 같이 불러온다(경품 사진은 지움: 경품 id 가 새로 매겨지므로)
    if (select awards from hq_saved_sets where name = p_arg->>'name') is not null then
      update hq_state set awards = (select awards from hq_saved_sets where name = p_arg->>'name') where id = 1;
    end if;
    if (select prizes from hq_saved_sets where name = p_arg->>'name') is not null then
      declare old_img jsonb;   -- 지금 경품 사진(이름별). 세트에 사진이 없으면 같은 이름 경품의 사진을 그대로 쓴다
      begin
        select coalesce(jsonb_object_agg(p.name, g.data), '{}') into old_img from hq_prizes p join hq_gift_img g on g.key = 'p:' || p.id;
        delete from hq_gift_img where key like 'p:%';
        delete from hq_prizes where true;
        insert into hq_prizes (ord, name, cnt) select (o - 1)::int, left(e->>'name', 30), least(greatest(coalesce((e->>'cnt')::int, 1), 1), 20)
          from hq_saved_sets, jsonb_array_elements(prizes) with ordinality t(e, o) where name = p_arg->>'name';
        insert into hq_gift_img (key, data, ver)
          select 'p:' || p.id, coalesce(e->>'img', old_img->>p.name), (extract(epoch from now()) * 1000)::bigint
            from hq_saved_sets ss, jsonb_array_elements(ss.prizes) with ordinality t(e, o)
            join hq_prizes p on p.ord = o - 1
           where ss.name = p_arg->>'name' and coalesce(e->>'img', old_img->>p.name) is not null;
      end;
      update hq_players set won = false where true;
    end if;
    return jsonb_build_object('ok', true, 'total', (select count(*) from hq_questions));

  elsif p_action = 'set_delete' then
    delete from hq_saved_sets where name = p_arg->>'name' and room is not distinct from hq_room();
    return jsonb_build_object('ok', true);

  elsif p_action = 'questions_get' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by idx), '[]') from hq_questions x);

  else
    raise exception 'BAD_ACTION';
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function hq_open_q()
returns void language plpgsql as $$   -- search_path 를 고정하지 않는다: 부른 함수의 방을 따른다
declare q public.hq_questions; n int;   -- 변수 타입은 public 기준(방 테이블과 열이 같다)
begin
  update hq_state set qi = qi + 1, phase = 'q', q_started_at = now(), cap_vote_at = null, updated_at = now() where id = 1;
  select hq_questions.* into q from hq_questions, hq_state where idx = hq_state.qi;
  -- 노래 문제는 진행자가 '노래 재생'을 누를 때까지 대기(그때 타이머 시작)
  update hq_state set song_wait = coalesce(q.media, '') <> '' where id = 1;
  n := hq_nopts(q);
  -- 봇은 1.5~12초 사이 미래 시각으로 미리 답을 넣는다(65% 정답). 조회는 at<=now() 만 센다.
  insert into hq_answers (player_id, qi, choice, at)
  select id, q.idx,
         case when q.type = 'unique' then 1 + floor(random() * 10)::int
              when q.type in ('num', 'stop') then q.answer + round((random() - 0.5) * greatest(abs(q.answer), 10) * 0.6)::int
              when q.answer is not null and random() < 0.65 then q.answer else floor(random() * n)::int end,
         now() + make_interval(secs => case when q.q like '초성%' then 5.5 else 1.5 end + random() * 10)
  from hq_players where is_bot and q.type <> 'caption'
  on conflict do nothing;
  -- 제목학원 리허설: 봇은 쓰기 시간 안의 미래 시각으로 예시 제목을 미리 넣는다(조회는 at<=now() 만)
  if q.type = 'caption' then
    insert into hq_captions (qi, player_id, text, at)
    select q.idx, id, (array['월요일 아침 9시의 나','부장님 몰래 퇴근 3초 전','단톡방에 "넵" 치는 중','회식 2차 가자는 말 들은 표정','오늘도 법카는 무사하다',
             '연차 결재 기다리는 중','다이어트는 내일부터','금요일 오후 5시 59분','점심 메뉴 고민 3시간째','대리님 그거 제 거예요',
             '퇴근길 지하철 빈자리 발견','이 구역의 주인공은 나야','엑셀 함수 하나 외운 날','보고서 최종_진짜최종_v3','칼퇴 성공한 사람의 미소'])[1 + floor(random() * 15)::int],
           now() + make_interval(secs => 3 + random() * greatest(q.limit_sec - 8, 3))
    from hq_players where is_bot
    on conflict do nothing;
  end if;
  -- 노래 대기 중엔 봇 답도 노래를 틀 때까지 미뤄 둔다(제출 수가 미리 오르지 않게)
  if (select song_wait from hq_state where id = 1) then update hq_answers set at = at + interval '1 day' where qi = q.idx; end if;
end $$;

-- 제목학원: 투표 열기. 봇은 남의 제목 하나에 1.5~20초 뒤 시각으로 미리 투표한다
create or replace function hq_cap_vote()
returns void language plpgsql as $$   -- search_path 를 고정하지 않는다: 부른 함수의 방을 따른다
declare k int;
begin
  update hq_state set cap_vote_at = now(), updated_at = now() where id = 1 returning qi into k;
  delete from hq_captions where qi = k and at > now();   -- 쓰기 시간 안에 못 낸 봇 제목
  insert into hq_answers (player_id, qi, choice, at)
  select p.id, k, (select c.id from hq_captions c where c.qi = k and not c.hidden and c.player_id <> p.id order by random() limit 1),
         now() + make_interval(secs => 1.5 + random() * 18)
    from hq_players p where p.is_bot
     and exists (select 1 from hq_captions c where c.qi = k and not c.hidden and c.player_id <> p.id)
  on conflict do nothing;
end $$;

-- 채점 -------------------------------------------------------------------
--   기본     : 정답 500 + 빠르기 최대 500
--   2배 카드 : 이번 문제 기본 점수 한 번 더
--   콤보     : 3연속 정답부터 맞힐 때마다 +200
--   베팅     : 건 점수만큼 맞히면 더하고 틀리면(안 풀어도) 뺀다
--   투표     : 정답이 없어 점수·콤보에 영향 없음
create or replace function hq_reveal()
returns void language plpgsql as $$   -- search_path 를 고정하지 않는다: 부른 함수의 방을 따른다
declare s public.hq_state; q public.hq_questions; total int; cut int; mind int;   -- 변수 타입은 public 기준
begin
  select * into s from hq_state where id = 1;
  select * into q from hq_questions where idx = s.qi;
  -- 마감 후 들어온(또는 아직 미래인 봇) 응답은 무효
  delete from hq_answers where qi = s.qi and at > least(now(), s.q_started_at + make_interval(secs => q.limit_sec + 2));
  -- 순위 변동·이번 문제 득점 표시용 스냅샷
  update hq_players p set prev_score = p.score, prev_rank = r.rk, last_bonus = '{}',
    prev_streak = p.streak, prev_max_streak = p.max_streak, prev_active = p.active
  from (select id, rank() over (order by score desc)::int rk from hq_players) r where r.id = p.id;

  -- 눈치 숫자(Low card wins): 혼자 고른 숫자 중 가장 작은 숫자가 정답
  if q.type = 'unique' then
    select choice into q.answer from hq_answers where qi = s.qi and at <= now() group by choice having count(*) = 1 order by choice limit 1;
    update hq_questions set answer = q.answer where idx = s.qi;
    if q.answer is null then
      update hq_players set last_gain = 0 where true;
      update hq_state set phase = 'answer', updated_at = now() where id = 1;
      return;
    end if;
  end if;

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

  -- 제목학원: 득표순 TOP 3 에 1000 / 500 / 300 (2배 문제면 두 배). 표가 같으면 같은 등수. 연속 정답(콤보)은 건드리지 않는다
  if q.type = 'caption' then
    delete from hq_captions where qi = s.qi and at > now();   -- 아직 못 낸 봇 제목
    -- 투표 마감 뒤 표, 아직 미래인 봇 표, 숨긴 제목에 간 표는 무효
    delete from hq_answers a where a.qi = s.qi and (s.cap_vote_at is null or a.at > least(now(), s.cap_vote_at + interval '32 seconds')
      or not exists (select 1 from hq_captions c where c.id = a.choice and c.qi = s.qi and not c.hidden));
    if not q.practice then
      update hq_players p set score = p.score + r.pts, last_bonus = jsonb_build_object('caption', r.rk)
      from (select player_id, rk, (case rk when 1 then 1000 when 2 then 500 else 300 end) * (case when coalesce(q.x2, false) then 2 else 1 end) pts
              from (select c.player_id, dense_rank() over (order by v.n desc)::int rk, v.n
                      from hq_captions c cross join lateral (select count(*) n from hq_answers a where a.qi = s.qi and a.choice = c.id) v
                     where c.qi = s.qi and not c.hidden) z
             where n > 0 and rk <= 3) r
      where p.id = r.player_id;
      update hq_players p set active = true where not p.active and (exists (select 1 from hq_captions c where c.qi = s.qi and c.player_id = p.id)
        or exists (select 1 from hq_answers a where a.qi = s.qi and a.player_id = p.id));
    end if;
    update hq_players set last_gain = score - prev_score where true;
    update hq_state set phase = 'answer', song_wait = false, updated_at = now() where id = 1;
    return;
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
             case when x.correct and (coalesce(q.x2, false) or (x.card = 'double' and x.card_qi = s.qi)) then x.base else 0 end as dbl,
             0 as under,   -- 역전 보너스는 없앴다(공정성)
             case when x.correct and x.streak + 1 >= 3 then 200 else 0 end as combo,
             case when x.stake = 0 then 0 when x.correct then x.stake else -x.stake end as bet
      from (
        select p2.id, p2.card, p2.card_qi, p2.prev_rank, p2.streak,
               a.player_id is not null as answered,
               case when q.type = 'unique' then coalesce(a.choice = q.answer, false)
                    when q.type in ('num', 'stop') then coalesce(abs(a.choice - q.answer) = mind, false)
                    else coalesce(a.choice = q.answer or q.alt @> to_jsonb(a.choice), false) end as correct,
               -- 숫자 맞히기는 빠르기 대신 가까움: 정확히 맞히면 1000, 정답의 ±50% 밖이면 0 (가장 가까운 사람은 최소 500)
               case when q.type = 'unique' then case when a.choice = q.answer then 1000 else 0 end
                    when q.type in ('num', 'stop') then case when a.choice is null then 0 else greatest(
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
  update hq_state set phase = 'answer', song_wait = false, updated_at = now() where id = 1;
end $$;

-- 권한: 내부 함수는 직접 못 부르게, 공개 RPC 만 열어 둔다
revoke all on function hq_open_q() from public;
revoke all on function hq_reveal() from public;
revoke all on function hq_cap_vote() from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on function hq_open_q() from anon, authenticated;
    revoke all on function hq_reveal() from anon, authenticated;
    revoke all on function hq_cap_vote() from anon, authenticated;
    grant execute on function hq_caption(uuid, text) to anon, authenticated;
    grant execute on function hq_join(text, uuid), hq_resume(text), hq_song(int), hq_gift(text), hq_leave(uuid), hq_rename(uuid,text), hq_gallery_img(int), hq_answer(uuid,int), hq_card(uuid,text), hq_bet(uuid,int),
      hq_image(int), hq_react(text), hq_view(uuid), hq_roster(uuid), hq_admin(text,text,jsonb) to anon, authenticated;
  end if;
end $$;

-- 안전장치: 게임 중(대기 단계가 아닐 때)엔 문제 순서·구성을 못 바꾼다.
-- 진행 중에 문제를 넣거나 빼거나 자리를 옮기면, 이미 낸 문제가 뒤에 또 나오거나(중복) 번호가 밀린다.
-- 앱의 세트 변경 기능은 전부 대기 단계 전용이라 영향 없음. 게임 중 허용: 문제 교체·정답 추가 인정(같은 자리 내용만 바뀜).
create or replace function hq_guard_questions() returns trigger language plpgsql as $$
begin
  if coalesce((select phase from hq_state where id = 1), 'lobby') <> 'lobby'
     and (tg_op <> 'UPDATE' or new.idx is distinct from old.idx) then
    raise exception 'SET_LOCKED_IN_GAME' using hint = '게임 중엔 문제 순서·구성을 바꿀 수 없어요. 대기 단계(새 게임)에서 바꿔 주세요.';
  end if;
  return coalesce(new, old);
end $$;
drop trigger if exists hq_guard_questions on hq_questions;
create trigger hq_guard_questions before insert or update or delete on hq_questions for each row execute function hq_guard_questions();

-- 단계(phase·문제 번호·경품)가 바뀔 때만 phase_at 을 새로 찍는다
create or replace function hq_state_phase_at() returns trigger language plpgsql as $$
begin
  if new.phase is distinct from old.phase or new.qi is distinct from old.qi or new.prize_id is distinct from old.prize_id then new.phase_at := now(); end if;
  if new.phase = 'final' and old.phase is distinct from 'final' then new.award_step := 0; new.award_at := null; end if;
  -- 문제를 열거나 단계가 바뀌면 시간 장표는 자동으로 내려간다(장표를 바꾸는 업데이트는 그대로)
  if (new.phase is distinct from old.phase or new.qi is distinct from old.qi) and new.slide is not distinct from old.slide then new.slide := null; end if;
  return new;
end $$;
drop trigger if exists hq_state_phase_at on hq_state;
create trigger hq_state_phase_at before update on hq_state for each row execute function hq_state_phase_at();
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
-- 예시 문항 15개. 진행자 화면 [문항 편집]에서 바꾼다. R4 사진 퀴즈 2문제는 사진과 보기를 진행자가 채워야 한다.
delete from hq_questions where true;
delete from hq_images where true;
insert into hq_questions (idx,round,type,q,opts,answer,note,is_bet,limit_sec,host,reveal,pinned) values (0,'추억 소환','ox','2002 월드컵에서 한국은 4강에 올랐다.','[]'::jsonb,0,'4강 신화! 그날 어디서 보셨어요?',false,15,'몸풀기 갑니다! 2002년 그 여름, 다들 기억나시죠? 빨리 맞힐수록 높은 점수를 획득해요!','',false);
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
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1988 서울 올림픽의 마스코트는?','["수호랑", "호돌이", "반다비", "꿈돌이"]'::jsonb,1,'꿈돌이는 93 대전 엑스포, 수호랑·반다비는 2018 평창이에요','88 올림픽 마스코트, 기억하세요?','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1993 대전 엑스포의 마스코트는?','["반다비", "수호랑", "꿈돌이", "호돌이"]'::jsonb,2,'외계에서 온 아기 요정 콘셉트였어요','수학여행으로 엑스포 다녀오신 분 손!','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','삐삐 숫자 "8282"의 뜻은?','["잘 자", "사랑해", "빨리빨리", "보고 싶어"]'::jsonb,2,'"1004"는 천사, "486"은 사랑해','삐삐 세대 나와 주세요. 손이 먼저 기억할 거예요!','pager','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','서태지와 아이들의 데뷔곡은?','["컴백홈", "교실 이데아", "난 알아요", "하여가"]'::jsonb,2,'1992년, 회오리 춤의 시작','회오리 춤 추실 수 있는 분?','seotaiji','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1995년 "귀가시계"라 불린 드라마 "모래시계"의 방송사는?','["KBS", "EBS", "MBC", "SBS"]'::jsonb,3,'방송 시간엔 거리가 텅 빌 정도였어요','이 드라마 할 땐 다들 집에 일찍 들어갔다죠?','sandglass','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"응답하라 1994"의 주무대는?','["건대 자취방", "신촌 하숙집", "대학로 극장", "쌍문동 골목"]'::jsonb,1,'신촌 하숙집, 쓰레기와 나정이','응사 보신 분들은 바로 아실 거예요.','reply','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"응답하라 1988"의 배경이 된 동네는?','["신촌", "성수동", "쌍문동", "봉천동"]'::jsonb,2,'덕선이네 골목, 쌍문동이었죠','응팔 정주행하신 분들 손!','reply','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1994년 드라마 "마지막 승부"의 소재가 된 스포츠는?','["배구", "축구", "야구", "농구"]'::jsonb,3,'장동건·손지창, 그리고 농구 붐','"마지막 승부" 주제곡 흥얼거리실 수 있는 분?','lastgame','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','만화 "슬램덩크" 강백호의 등번호는?','["7번", "10번", "4번", "11번"]'::jsonb,1,'서태웅이 11번, 채치수가 4번이에요','농구 좀 하셨던 분들, 등번호 기억나세요?','slamdunk','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','슬램덩크 명대사 "포기하면 그 순간이 시합 종료예요"의 주인공은?','["채치수", "강백호", "서태웅", "안 선생님"]'::jsonb,3,'북산고 안 선생님의 명대사','인생 명언 하나 갑니다.','slamdunk','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','스타크래프트에서 "show me the money"를 입력하면?','["건설이 바로 끝난다", "맵이 다 보인다", "자원이 생긴다", "유닛이 무적이 된다"]'::jsonb,2,'PC방 시간당 1,000원이던 시절','PC방 좀 다니신 분들은 바로 아실 겁니다.','starcraft','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',3,'mc','스타크래프트 치트키 "power overwhelming"의 효과는?','["자원 획득", "빠른 건설", "유닛 무적", "맵 전체 보기"]'::jsonb,2,'"black sheep wall"은 맵 보기, "operation cwal"은 빠른 건설','이건 진짜 고수만 압니다.','starcraft','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"중꺾마"의 뜻은?','["중간에 꺾으면 마이너스", "중년은 꺾여도 마음은 청춘", "중식은 꺾어 먹어야 제맛", "중요한 건 꺾이지 않는 마음"]'::jsonb,3,'2022년 롤드컵 데프트 선수 인터뷰에서 퍼진 말이에요','요즘 말 테스트입니다. 30대는 쉽겠죠?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"스불재"의 뜻은?','["스스로 불러온 재앙", "스트레스 불태우는 재택", "스타일 불타는 재력가", "스페셜 불금 재미"]'::jsonb,0,'야근 자청했다가 후회할 때 딱이에요','야근하다 한 번쯤 써 본 말입니다.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'ox','"킹받네"는 "기분이 아주 좋다"는 뜻이다.','[]'::jsonb,1,'"열받네"를 더 세게 말한 거예요','단어만 보면 좋아 보이는데요…','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"갓생"의 뜻은?','["부지런하고 알차게 사는 삶", "갓 쓰고 사는 선비의 삶", "갓 태어난 신입의 삶", "신을 믿는 생활"]'::jsonb,0,'"갓생 산다" = 아침 운동하고 책 읽는 그런 삶','오늘 회식은 갓생일까요?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"삼귀다"의 뜻은?','["삼겹살 먹으며 친해짐", "사귀기 전 썸 타는 단계", "세 번째 사귄 사람", "셋이 함께 어울림"]'::jsonb,1,'"사귀다"의 "사(4)"보다 하나 모자란 "삼(3)"','숫자 말장난입니다.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"뇌절"의 뜻은?','["갑자기 아이디어가 떠오름", "같은 말이나 행동을 질리게 반복함", "회의 중 졸음", "머리가 너무 좋아 끊김"]'::jsonb,1,'아재 개그 세 번째부터가 뇌절이에요','회식 자리에서 특히 조심해야 할 것!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"추구미"의 뜻은?','["추천받은 구내식당 메뉴", "추가로 구매한 미용품", "추억 속 구미호", "내가 추구하는 이미지"]'::jsonb,3,'"내 추구미는 꾸안꾸"처럼 써요','이건 MZ 고수용입니다.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"어쩔티비"의 뜻은?','["어쩌라고, 가서 TV나 봐", "어쩌다 TV 출연", "어쩐지 TV가 재밌더라", "어쩔 수 없이 TV 시청"]'::jsonb,0,'"저쩔티비"로 받아치면 고수','이 말 들으면 킹받는 분들 계시죠?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',3,'mc','"무지성"의 뜻은?','["지성이 넘쳐흐름", "깊이 생각하지 않고 그냥 함", "성실하게 무조건 함", "무지개처럼 다양함"]'::jsonb,1,'"무지성 결제" 같은 데 써요','이 문제는 무지성으로 찍지 마세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','MBTI에서 "T"가 뜻하는 것은?','["직관형", "감정형", "판단형", "사고형"]'::jsonb,3,'"너 T야?" = 공감보다 해결책부터 말하는 사람','"너 T야?" 들어 보신 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"런닝맨"에서 상대를 탈락시키려면 등에 붙은 무엇을 떼야 할까?','["스티커", "이름표", "손목 밴드", "번호표"]'::jsonb,1,'이름표 뜯기, 해 본 분?','오늘 회식 끝나고 해 볼까요?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㄱㄴㅅㅌㅇ", 2012년 전 세계를 휩쓴 이 노래는?','["챔피언", "강남스타일", "젠틀맨", "새"]'::jsonb,1,'유튜브 조회수 10억을 처음 넘긴 뮤직비디오','신서유기 초성 퀴즈 스타일로 갑니다!','chosung','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㅁㅎㄷㅈ", 토요일 저녁을 책임졌던 이 예능은?','["무엇이든 물어보살", "무릎팍도사", "미운 우리 새끼", "무한도전"]'::jsonb,3,'"무모한 도전"에서 시작했어요','초성만 보고 맞혀 보세요!','chosung','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㄴㅁㅎㄴ", 유재석의 부캐들이 탄생한 이 예능은?','["놀면 뭐하니?", "나 혼자 산다", "냉장고를 부탁해", "놀라운 토요일"]'::jsonb,0,'유산슬, 유두래곤, 지미유의 고향','부캐 부자 유재석!','chosung','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"무한도전" 마지막 회가 방송된 해는?','["2018년", "2016년", "2017년", "2019년"]'::jsonb,0,'2018년 3월, 13년 만의 마무리','무도 마지막 회, 보면서 우신 분?','muhan','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"무한도전" 무한상사에서 유재석의 직급은?','["대리", "과장", "사장", "부장"]'::jsonb,3,'유 부장, 박 차장, 정 과장…','우리 회사 얘기 같은 그 콩트!','muhan','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"놀면 뭐하니?"에서 유재석의 트로트 가수 이름은?','["유고스타", "유산슬", "유두래곤", "지미유"]'::jsonb,1,'유고스타는 드러머, 유두래곤은 싹쓰리, 지미유는 제작자','"합정역 5번 출구" 아시는 분?','yoo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',3,'mc','다음 중 "싹쓰리" 멤버가 아닌 사람은?','["비", "유재석", "이효리", "엄정화"]'::jsonb,3,'엄정화는 환불원정대 멤버예요','2020년 여름을 쓸어 담은 그 그룹!','yoo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',3,'mc','다음 중 "환불원정대" 멤버가 아닌 사람은?','["선미", "제시", "엄정화", "화사"]'::jsonb,0,'엄정화·이효리·제시·화사, 제작자는 지미유','언니들의 그 그룹!','yoo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"가족오락관"을 오래 진행한 MC는?','["주병진", "송해", "허참", "이덕화"]'::jsonb,2,'"몇 대 몇!" 하던 그분','고요 속의 외침, 기억나세요?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"오징어 게임" 주인공 성기훈의 참가 번호는?','["001번", "218번", "456번", "067번"]'::jsonb,2,'1번은 오일남, 67번 강새벽, 218번 조상우','마지막 번호였죠!','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','드라마 "더 글로리"에서 복수를 준비하는 주인공 이름은?','["박연진", "전재준", "문동은", "하도영"]'::jsonb,2,'"연진아~"','"멋지다, 연진아!" 아시는 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','10원짜리 동전에 새겨진 탑은?','["석가탑", "미륵사지 석탑", "다보탑", "첨성대"]'::jsonb,2,'불국사 다보탑이에요','지갑에 10원짜리 있는 분, 보지 마세요!','money','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','1만 원권 뒷면에 그려진 것은?','["혼천의", "다보탑", "거북선", "매화"]'::jsonb,0,'조선의 천체 관측기구, 혼천의','지금 지갑 꺼내면 반칙입니다!','money','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','우리나라 최초의 고속도로는?','["영동고속도로", "경부고속도로", "호남고속도로", "경인고속도로"]'::jsonb,3,'1968년 12월, 서울~인천 구간 개통','드라이브 좋아하시는 분들!','highway','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','골프에서 파(Par)보다 1타 적게 치면?','["버디", "보기", "이글", "알바트로스"]'::jsonb,0,'1타 많으면 보기예요','주말 골퍼분들 나오세요!','golf','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','바둑판의 가로·세로 줄 수는?','["19줄", "21줄", "15줄", "17줄"]'::jsonb,0,'19×19 = 361개의 교차점','"응답하라 1988" 택이를 떠올려 보세요.','baduk','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','한국 프로야구가 출범한 해는?','["1982년", "1985년", "1979년", "1988년"]'::jsonb,0,'"어린이에게 꿈을, 젊은이에게 낭만을"','야구팬들 준비되셨나요?','baseball','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','야구에서 "사이클링 히트"란?','["한 경기 무안타", "3연타석 홈런", "한 경기 단타·2루타·3루타·홈런", "한 이닝 타자 일순"]'::jsonb,2,'KBO에서도 손에 꼽을 만큼 드문 기록','야구 고수만 아는 용어!','baseball','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','마라톤 풀코스의 거리는?','["42km", "45km", "42.195km", "40km"]'::jsonb,2,'1908년 런던 올림픽에서 처음 쓰인 거리예요','회식 다음 날 아침 조깅 하실 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','월드컵 최다 우승국은?','["이탈리아", "아르헨티나", "브라질", "독일"]'::jsonb,2,'브라질 5회 우승','축구 좋아하시는 분들 나오세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','올림픽 오륜기에 없는 색은?','["보라", "노랑", "초록", "파랑"]'::jsonb,0,'파랑·노랑·검정·초록·빨강, 그리고 흰 바탕','오륜기 떠올려 보세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'ox','라거 맥주는 비교적 낮은 온도에서 하면발효로 만든다.','[]'::jsonb,0,'에일은 상면발효, 라거는 하면발효','맥주 한 잔 드시면서 풀어 보세요!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'ox','"샴페인"은 프랑스 상파뉴 지역의 이름에서 왔다.','[]'::jsonb,0,'원칙적으로 상파뉴산만 샴페인이라 불러요','건배 전에 한 문제!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','국보 1호로 불렸던 문화재는?','["석굴암", "흥인지문", "훈민정음", "숭례문"]'::jsonb,3,'2021년부터 지정 번호는 없어졌어요','남대문 하면 떠오르는 그것!','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"너에게로 또다시"를 부른 가수는?','["변진섭", "신승훈", "윤종신", "이승환"]'::jsonb,0,'"발라드의 황태자" 변진섭의 대표곡','노래방 단골곡 하나 갑니다!','byun','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','신승훈의 데뷔곡은?','["처음 그 느낌처럼", "미소 속에 비친 그대", "I Believe", "보이지 않는 사랑"]'::jsonb,1,'1990년, 발라드 황제의 시작','발라드 황제의 첫 곡은?','shinseunghun','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','H.O.T.의 데뷔곡은?','["전사의 후예", "캔디", "행복", "빛"]'::jsonb,0,'1996년 데뷔. "캔디"는 그다음 히트곡','1세대 아이돌 갑니다!','idol1','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','god의 데뷔곡은?','["어머님께", "촛불하나", "거짓말", "길"]'::jsonb,0,'"어머님은 짜장면이 싫다고 하셨어"','짜장면 하면 떠오르는 그 노래!','idol1','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','S.E.S.의 데뷔곡은?','["Just A Feeling", "꿈을 모아서", "Dreams Come True", "I''m Your Girl"]'::jsonb,3,'1997년 데뷔','1세대 걸그룹입니다!','idol2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','핑클의 데뷔곡은?','["내 남자친구에게", "영원한 사랑", "Now", "블루레인"]'::jsonb,3,'1998년 데뷔, 효리·주현·유리·진','핑클 팬클럽 출신 계세요?','idol2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"해변의 여인"을 부른 그룹은?','["클론", "쿨", "룰라", "터보"]'::jsonb,1,'여름 하면 쿨!','여름 노래의 정석!','summer','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"날개 잃은 천사"를 부른 그룹은?','["터보", "R.ef", "쿨", "룰라"]'::jsonb,3,'1995년 대히트, 룰라 전성기!','룰라 춤 기억나세요?','roo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"나를 돌아봐", "여름 안에서"를 부른 2인조는?','["클론", "지누션", "쿨", "듀스"]'::jsonb,3,'이현도·김성재의 힙합 듀오','힙합 1세대!','deux','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',3,'mc','다음 중 서태지와 아이들 멤버가 아닌 사람은?','["이주노", "서태지", "양현석", "이현도"]'::jsonb,3,'이현도는 듀스 멤버예요','이건 헷갈리실걸요?','deux','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','015B의 대표곡은?','["너에게로 또다시", "미소 속에 비친 그대", "슬픈 언약식", "아주 오래된 연인들"]'::jsonb,3,'정석원·장호일의 프로젝트 그룹, 1990년 데뷔','공일오비 하면 이 노래!','015b','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','김광석의 노래가 아닌 것은?','["너에게로 또다시", "사랑했지만", "이등병의 편지", "서른 즈음에"]'::jsonb,0,'"너에게로 또다시"는 변진섭 노래예요','노래방 단골곡 후보!','kks','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',3,'mc','이문세의 "광화문 연가"를 작곡한 사람은?','["이영훈", "유재하", "윤상", "김현철"]'::jsonb,0,'이문세 명곡 대부분을 만든 작곡가','진짜 음악 애호가만 아는 문제!','lms','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','이메일의 "CC"는 무엇의 줄임말?','["Common Contact", "Copy Check", "Carbon Copy", "Central Copy"]'::jsonb,2,'먹지(카본지)로 복사하던 시절에서 온 말. BCC는 숨은 참조','매일 쓰는 참조, 원래 뜻은요?','email','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','이메일에서 다른 수신자에게 보이지 않게 넣는 것은?','["숨은 참조(BCC)", "전달(FW)", "참조(CC)", "회신(RE)"]'::jsonb,0,'BCC = Blind Carbon Copy','실수하면 큰일 나는 그것!','email','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','근로기준법상 1주 최대 근로시간(연장근로 포함)은?','["48시간", "52시간", "40시간", "60시간"]'::jsonb,1,'기본 40시간 + 연장 12시간','칼퇴 요정들 주목!','worklaw','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','입사 1년 미만 직원이 한 달 개근하면 생기는 연차는?','["2일", "없음", "1일", "0.5일"]'::jsonb,2,'1년 미만은 한 달 개근마다 1일씩 생겨요','막내들 이거 꼭 아세요!','worklaw','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','엑셀에서 조건에 맞는 값만 더하는 함수는?','["VLOOKUP", "SUMIF", "SUM", "COUNTIF"]'::jsonb,1,'=SUMIF(범위, 조건, 합계범위)','엑셀 장인 나와 주세요!','excel','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','엑셀 함수 VLOOKUP의 "V"가 뜻하는 것은?','["Visual", "Value", "Variable", "Vertical"]'::jsonb,3,'세로 방향으로 찾는다는 뜻. 가로는 HLOOKUP','엑셀 고수 판별 문제!','excel','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','파워포인트 슬라이드 쇼를 처음부터 시작하는 단축키는?','["Ctrl+P", "F5", "F12", "F1"]'::jsonb,1,'Shift+F5는 현재 슬라이드부터','발표 직전에 꼭 필요한 그 키!','ppt','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','윈도우에서 자리 비울 때 화면을 잠그는 단축키는?','["Ctrl + L", "윈도우 키 + L", "윈도우 키 + D", "Alt + F4"]'::jsonb,1,'보안 점검 때 단골 지적 사항!','자리 비울 때 꼭 누르세요!','winkey','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','"KPI"의 "K"는?','["Key", "Knowledge", "Keep", "Korea"]'::jsonb,0,'Key Performance Indicator, 핵심 성과 지표','평가 시즌 생각나시죠?','kpi','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','회사에서 말하는 "R&R"의 뜻은?','["보고와 결재", "역할과 책임", "규칙과 규정", "보상과 승진"]'::jsonb,1,'Roles and Responsibilities','"R&R 정리해서 주세요"의 그 R&R!','rnr','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','"OKR"의 "O"가 뜻하는 것은?','["Operations", "Objectives", "Overtime", "Output"]'::jsonb,1,'Objectives and Key Results','요즘 많이 쓰는 목표 관리 방식!','kpi','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','소주 "참이슬"을 만드는 회사는?','["무학", "보해양조", "하이트진로", "롯데칠성"]'::jsonb,2,'"처음처럼"은 롯데칠성','잔 비우기 전에 한 문제!','soju','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','부대찌개로 유명한 도시는?','["전주", "안동", "의정부", "춘천"]'::jsonb,2,'의정부 부대찌개 거리','술안주로도 최고!','foodcity','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'ox','함흥냉면은 보통 비빔(회)냉면으로 즐긴다.','[]'::jsonb,0,'함흥은 비빔(회)냉면, 평양은 물냉면','냉면파 손!','naengmyeon','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','손흥민이 프리미어리그 득점왕에 오른 시즌은?','["2019-20", "2021-22", "2022-23", "2020-21"]'::jsonb,1,'23골로 공동 득점왕, 아시아 선수 최초','축구 좋아하시는 분들 나오세요!','son','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','박찬호가 메이저리그에 처음 입단한 팀은?','["샌디에이고 파드리스", "텍사스 레인저스", "뉴욕 양키스", "LA 다저스"]'::jsonb,3,'1994년 다저스로 데뷔','새벽에 박찬호 경기 보신 분?','mlb','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','김연아가 밴쿠버 올림픽에서 금메달을 딴 해는?','["2008년", "2006년", "2010년", "2014년"]'::jsonb,2,'당시 세계 기록 228.56점','그날 다 같이 울었던 그 경기!','yuna','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','박세리가 연못에 맨발로 들어가 샷을 한 US여자오픈 우승은 몇 년?','["1998년", "1996년", "2000년", "2002년"]'::jsonb,0,'IMF 시절 온 국민에게 힘을 준 장면','맨발 투혼, 기억하시죠?','golf','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','차범근이 활약한 독일 프로축구 리그는?','["세리에 A", "프리미어리그", "분데스리가", "라리가"]'::jsonb,2,'"차붐", 프랑크푸르트와 레버쿠젠','레전드 중의 레전드!','bundes','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',1,'mc','2002 월드컵 응원 "대~한민국!" 뒤에 치는 박수는 몇 번?','["4번", "3번", "6번", "5번"]'::jsonb,3,'짝짝 짝 짝짝!','다 같이 한번 해 볼까요?','2002','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','국내에 처음 정식 출시된 아이폰은?','["아이폰 4", "아이폰 3GS", "1세대 아이폰", "아이폰 3G"]'::jsonb,1,'2009년 11월 KT로 출시','스마트폰 처음 산 날 기억나세요?','iphone','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','카카오톡이 처음 출시된 해는?','["2008년", "2010년", "2012년", "2014년"]'::jsonb,1,'문자 요금 아끼던 그 시절','단톡방의 시작!','kakao','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"포켓몬 GO" 열풍으로 사람들이 속초로 몰려간 해는?','["2016년", "2014년", "2018년", "2020년"]'::jsonb,0,'출시 초기 국내에선 속초 일대만 됐어요','속초 가 보신 분 손!','pokemon','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','2018 평창 동계올림픽(패럴림픽 제외)의 마스코트는?','["호돌이", "반다비", "꿈돌이", "수호랑"]'::jsonb,3,'반다비는 패럴림픽 마스코트','평창 하면 떠오르는 하얀 호랑이!','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','BTS가 데뷔한 해는?','["2011년", "2013년", "2015년", "2017년"]'::jsonb,1,'"No More Dream"으로 데뷔','아미 계세요?','bts','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','BTS가 미국 빌보드 핫100에서 처음 1위를 한 곡은?','["Fake Love", "Butter", "Dynamite", "DNA"]'::jsonb,2,'2020년, 한국 가수 최초','빌보드 1위의 그 곡!','bts','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','영화 "기생충"이 아카데미 작품상을 받은 해는?','["2021년", "2018년", "2020년", "2019년"]'::jsonb,2,'비영어 영화 최초의 작품상','"오스카는 로컬 영화제" 명언!','parasite','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',3,'mc','국내 개봉 영화 역대 관객 수 1위는?','["신과함께-죄와 벌", "명량", "극한직업", "국제시장"]'::jsonb,1,'2014년 개봉, 약 1,761만 명','영화 좋아하시는 분들!','boxoffice','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"애기야, 가자!"라는 명대사가 나온 드라마는?','["미안하다 사랑한다", "풀하우스", "파리의 연인", "내 이름은 김삼순"]'::jsonb,2,'2004년 박신양·김정은','이 대사 따라 해 보신 분?','drama2000','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"오징어 게임" 시즌 1이 공개된 해는?','["2020년", "2019년", "2022년", "2021년"]'::jsonb,3,'넷플릭스 전 세계 1위','달고나 뽑기 해 보신 분?','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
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
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','2009년 "Gee"를 부른 그룹은?','["소녀시대", "2NE1", "카라", "원더걸스"]'::jsonb,0,'"Gee Gee Gee Gee baby baby"','2000년대 걸그룹 갑니다!','snsd','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','2007년 "Tell Me"로 전국에 춤 열풍을 일으킨 그룹은?','["소녀시대", "티아라", "원더걸스", "카라"]'::jsonb,2,'"텔미 텔미 테테테테테 텔미"','이 춤 추실 수 있는 분?','wondergirls','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','동방신기의 데뷔곡은?','["주문 (MIROTIC)", "풍선", "Rising Sun", "HUG"]'::jsonb,3,'2004년 데뷔','2000년대 아이돌 대표 주자!','tvxq','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"가시"(2005)를 부른 밴드는?','["부활", "버즈", "YB", "넬"]'::jsonb,1,'노래방 고음 도전곡의 단골','노래방에서 목 나가던 그 노래!','buzz','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"슈퍼스타K2"(2010)의 우승자는?','["장재인", "강승윤", "허각", "존박"]'::jsonb,2,'오디션 열풍의 시작','오디션 프로그램 좋아하셨던 분?','superstark','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','드라마 "대장금"(2003)에서 장금 역을 맡은 배우는?','["고현정", "이영애", "전도연", "김혜수"]'::jsonb,1,'한류 초기의 대표작','"홍시 맛이 나서 홍시라 생각했사온데"','janggeum','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','드라마 "꽃보다 남자"(2009)에서 구준표 역을 맡은 배우는?','["이민호", "김준", "김현중", "김범"]'::jsonb,0,'F4 신드롬','F4 기억하세요?','boysoverflowers','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','드라마 "사랑이 뭐길래"(1991)에서 "대발이" 역을 맡은 배우는?','["이덕화", "차인표", "최민수", "최수종"]'::jsonb,2,'시청률 60%를 넘긴 국민 드라마','50대 선배님들의 국민 드라마!','daebal','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','1986년 아시안게임이 열린 도시는?','["서울", "부산", "도쿄", "베이징"]'::jsonb,0,'88 올림픽 2년 전','88 올림픽 직전의 큰 대회!','asiangames','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 회식 1차 메뉴로 최고는?','["삼겹살", "회", "소고기", "치킨"]'::jsonb,null,'다음 회식 메뉴는 이걸로!','오늘 메뉴 만족하셨나요?','s9','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 출근길에 가장 많이 하는 것은?','["음악 듣기", "유튜브 보기", "잠", "뉴스 보기"]'::jsonb,null,'출근길 풍경 그대로','다들 비슷하겠죠?','s10','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 주말에 가장 많이 하는 것은?','["낮잠", "운동", "외출", "집안일·육아"]'::jsonb,null,'주말은 짧다','주말 얘기 나오면 다들 웃죠?','s11','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','100명에게 물었습니다! 가장 받고 싶은 회사 복지는?','["재택근무", "보너스", "휴가 추가", "점심 지원"]'::jsonb,null,'인사팀 보고 있나요?','인사팀에 전달하겠습니다!','s12','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 커피가 정답!','["아메리카노", "라떼", "바닐라라떼", "아이스티"]'::jsonb,null,'카페 주문도 심리전','눈치 싸움 갑니다!','m6','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 계절이 정답!','["봄", "여름", "가을", "겨울"]'::jsonb,null,'심리전의 승자는?','남들이 안 고를 계절은?','m7','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 동물이 정답!','["강아지", "고양이", "토끼", "햄스터"]'::jsonb,null,'반려동물 심리전','눈치껏 골라 보세요!','m8','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 숫자가 정답!','["5", "6", "7", "8"]'::jsonb,null,'숫자 심리전 2탄','이번엔 5부터 8까지!','m9','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 가장 적게 고른 편의점이 정답!','["GS25", "CU", "세븐일레븐", "이마트24"]'::jsonb,null,'퇴근길 편의점 심리전','남들이 안 갈 편의점은?','m10','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','카카오톡이 처음 출시된 해는?','["2014년", "2010년", "2012년", "2008년"]'::jsonb,1,'2010년 3월 출시','마지막 문제! 30대에게 유리한 역전 찬스!','kakao','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','영화 "기생충"이 아카데미 작품상을 받은 해는?','["2019년", "2021년", "2018년", "2020년"]'::jsonb,3,'비영어 영화 최초','마지막 문제! 점수를 걸고 갑니다.','parasite','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','인천국제공항이 문을 연 해는?','["1998년", "2003년", "2005년", "2001년"]'::jsonb,3,'2001년 3월 개항','마지막 문제! 걸 만큼 걸어 보세요.','airport','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','청계천 복원 공사가 끝나 개통된 해는?','["2007년", "2005년", "2010년", "2002년"]'::jsonb,1,'2005년 10월 개통','마지막 문제! 올인하실 분?','cheonggye','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','2018 평창 동계올림픽이 열린 달은?','["12월", "3월", "1월", "2월"]'::jsonb,3,'2018년 2월 9~25일','마지막 문제! 역전의 기회!','mascot','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["애상", "바다의 왕자", "운명", "해변의 여인"]'::jsonb,3,'쿨 「해변의 여인」(1997)','노래 틀게요! 앞부분만 듣고 맞혀 보세요.','m_cool','https://youtu.be/x28aE-d2chY','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["행복", "빛", "캔디", "전사의 후예"]'::jsonb,2,'H.O.T. 「캔디」(1996)','1세대 아이돌 노래!','idol1','https://youtu.be/BaQDN_Ex9L4','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["길", "거짓말", "촛불하나", "어머님께"]'::jsonb,3,'god 「어머님께」(1999)','짜장면이 싫다고 하셨어~','idol2','https://youtu.be/6H_IilsR6Fo','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["So Hot", "Nobody", "Irony", "Tell Me"]'::jsonb,3,'원더걸스 「Tell Me」(2007)','이 노래 나오면 다들 손 흔드시죠?','wondergirls','https://youtu.be/0wX6er00xrE','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["소원을 말해봐", "Gee", "Oh!", "다시 만난 세계"]'::jsonb,1,'소녀시대 「Gee」(2009)','2000년대 걸그룹 대표곡!','snsd','https://youtu.be/qizghQs4K6E','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["여름 안에서", "굴레를 벗어나", "나를 돌아봐", "우리는"]'::jsonb,0,'듀스 「여름 안에서」(1994)','여름 노래 하나 더!','m_deux','https://youtu.be/_HsRbUaVw5c','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',1,'mc','🎵 지금 나오는 노래의 제목은?','["강남스타일", "새", "챔피언", "젠틀맨"]'::jsonb,0,'싸이 「강남스타일」(2012)','이건 다들 아시죠?','chosung','https://youtu.be/9bZkp7q19f0','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["DNA", "Dynamite", "Fake Love", "Butter"]'::jsonb,1,'BTS 「Dynamite」(2020)','30대 막내들 차례!','bts','https://youtu.be/OiMWFojB9Ok','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["남자를 몰라", "겁쟁이", "가시", "나에게로 떠나는 여행"]'::jsonb,2,'버즈 「가시」(2005)','노래방 고음 도전곡!','buzz','https://youtu.be/KlIzxf3ViLY','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["미녀와 야수", "DOC와 춤을", "런 투 유", "머피의 법칙"]'::jsonb,1,'DJ DOC 「DOC와 춤을」(1997)','젓가락 행진곡 춤 준비!','m_doc','https://youtu.be/tV4PQOGJo3U','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["초련", "꿍따리 샤바라", "난", "도시의 법칙"]'::jsonb,1,'클론 「꿍따리 샤바라」(1996)','다 같이 꿍따리 샤바라!','clon','https://youtu.be/lJqqvP4lUb8','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🧟 🚆 💨 이 영화는?','["부산행", "지금 우리 학교는", "반도", "킹덤"]'::jsonb,0,'공유 주연, 2016년 천만 영화','이모지만 보고 맞혀 보세요!','e_busan','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🦑 🎮 💰 이 드라마는?','["더 글로리", "머니게임", "D.P.", "오징어 게임"]'::jsonb,3,'456억을 건 생존 게임','이건 쉽죠?','squid','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🍗 🚔 🕵️ 이 영화는?','["범죄도시", "극한직업", "투캅스", "베테랑"]'::jsonb,1,'"지금까지 이런 맛은 없었다"','치킨 냄새 나는 영화!','e_chicken','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🐋 ⚖️ 👩‍💼 이 드라마는?','["슬기로운 의사생활", "비밀의 숲", "이상한 변호사 우영우", "빈센조"]'::jsonb,2,'"우영우, 거꾸로 해도 우영우"','고래 좋아하는 그 변호사!','e_woo','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🪂 🇰🇵 ❤️ 이 드라마는?','["도깨비", "사랑의 불시착", "태양의 후예", "미스터 션샤인"]'::jsonb,1,'패러글라이딩 사고로 북한에 불시착','현빈·손예진의 그 드라마!','e_crash','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🗡️ 👰 🍂 이 드라마는?','["구미호뎐", "킹덤", "도깨비", "호텔 델루나"]'::jsonb,2,'"날이 좋아서, 날이 좋지 않아서…"','공유·김고은의 그 드라마!','e_goblin','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 👻 🏨 🌙 이 드라마는?','["호텔 델루나", "오 나의 귀신님", "도깨비", "주군의 태양"]'::jsonb,0,'아이유·여진구, 귀신 전용 호텔','이번엔 귀신 호텔!','e_delluna','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🏚️ ⬇️ 🪨 💸 이 영화는?','["기생충", "올드보이", "살인의 추억", "버닝"]'::jsonb,0,'반지하, 그리고 수석','아카데미 그 영화!','parasite','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',3,'mc','이모지 퀴즈! 🍲 👑 👩‍🍳 이 드라마는?','["상도", "허준", "동이", "대장금"]'::jsonb,3,'"홍시 맛이 나서 홍시라 생각한 것이온데"','50대 선배님들 유리!','janggeum','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㄴ ㅎㅈ ㅅㄷ" 금요일 밤 이 예능은?','["남자의 자격", "냉장고를 부탁해", "놀면 뭐하니?", "나 혼자 산다"]'::jsonb,3,'무지개 회원들','초성만 보고 맞혀 보세요!','chosung2','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㅅㄹㅇ ㅂㅅㅊ" 이 드라마는?','["시를 잊은 그대에게", "사랑의 불시착", "사랑의 온도", "쌈, 마이웨이"]'::jsonb,1,'현빈·손예진','드라마 초성 갑니다!','e_crash','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','초성 퀴즈! "ㅇㄷㅎㄹ 1988" 쌍문동 골목 드라마는?','["응답하라 1988", "우리들의 블루스", "은밀하게 위대하게", "응급남녀"]'::jsonb,0,'덕선이, 택이, 정환이','이건 너무 쉬운가요?','reply','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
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
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["헤어지는 중입니다", "현명한 선택", "보낼 수밖에 없는 난", "Tears"]'::jsonb,3,'소찬휘 「Tears」(2000), 전설의 고음','노래방 고음 끝판왕!','m_tears','https://youtu.be/jhy-MexJiuA','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["빙고", "도시 탈출", "슬픈 언약식", "버스 안에서"]'::jsonb,3,'자자 「버스 안에서」(1996)','다 같이 박수!','m_zaza','https://youtu.be/sZ0e2k-AuxA','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["실연", "파란", "순정", "비몽"]'::jsonb,2,'코요태 「순정」(1999)','코요태 하면 이 노래!','m_koyote','https://youtu.be/CHiizjoys1Q','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["빈 잔", "황진이", "무조건", "자옥아"]'::jsonb,2,'박상철 「무조건」(2005)','트로트 한 곡 갑니다!','m_trot','https://youtu.be/G_KNxk_q8PU','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["붉은 노을", "거짓말", "하루하루", "마지막 인사"]'::jsonb,1,'빅뱅 「거짓말」(2007)','2000년대 길거리 BGM!','m_bigbang','https://youtu.be/Y4RmVcKav9Q','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('노래',2,'mc','🎵 지금 나오는 노래의 제목은?','["Hype Boy", "Ditto", "OMG", "Attention"]'::jsonb,0,'뉴진스 「Hype Boy」(2022)','30대 막내들 차례!','m_newjeans','https://youtu.be/ghrlZIMDzbM','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','1997년 IMF 때 "금 모으기 운동"으로 모인 금은 약 몇 톤?','["약 120톤", "약 500톤", "약 50톤", "약 227톤"]'::jsonb,3,'약 350만 명이 참여했어요','마지막 문제! 지금까지 모은 점수를 걸고 역전을 노려 보세요.','imf','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','경부고속도로가 개통된 해는?','["1973년", "1970년", "1977년", "1968년"]'::jsonb,1,'1968년 착공, 1970년 7월 개통','마지막 문제! 점수를 걸고 갑니다.','highway','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','여의도 63빌딩이 완공된 해는?','["1981년", "1992년", "1985년", "1988년"]'::jsonb,2,'당시 국내 최고층(높이 약 249m)','마지막 문제! 올인하실 분?','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','KTX가 처음 개통한 해는?','["2000년", "2007년", "2004년", "2002년"]'::jsonb,2,'2004년 4월 경부선·호남선 개통','마지막 문제! 걸 만큼 걸어 보세요.','','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','한국 프로야구 원년(1982년) 우승팀은?','["MBC 청룡", "해태 타이거즈", "삼성 라이온즈", "OB 베어스"]'::jsonb,3,'한국시리즈에서 삼성을 꺾었어요','마지막 문제! 야구팬의 역전 찬스!','baseball','','boss','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','2011년쯤 "등골 브레이커"라 불린 패딩 브랜드는?','["캐나다구스", "몽클레어", "노스페이스", "디스커버리"]'::jsonb,2,'부모님 등골을 휘게 한다고 붙은 별명','이거 입으면 반에서 서열이 정해졌죠','padding','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','학교 앞 문방구 과자 "아폴로"는 어떤 모양?','["반지", "빨대", "동전", "막대 사탕"]'::jsonb,1,'빨대 속 젤리를 쭉 빨아 먹었죠','50원이면 행복했던 시절','apollo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','학교 컴퓨터실의 대표 타자 연습 프로그램은?','["알타자", "키보드 마스터", "타자왕", "한컴타자연습"]'::jsonb,3,'"산성비" 게임으로 단어 받아치기!','산성비 최고 단계 가 본 사람?','typing','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','셀카 "얼짱 각도"는 어디서 찍는 각도?','["정면에서", "아래에서 올려다보며", "옆에서", "위에서 내려다보며"]'::jsonb,3,'위에서 45도, 턱은 살짝 당기기','지금 바로 얼짱 각도 한 번!','ulzzang','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','김연아가 밴쿠버 동계올림픽에서 금메달을 딴 해는?','["2008년", "2012년", "2014년", "2010년"]'::jsonb,3,'당시 세계 신기록','그 경기 생방송으로 본 사람?','yuna','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','싸이월드에서 "일촌"을 맺으면 남길 수 있던 것은?','["일촌평", "방명록 금지", "쪽지 금지", "도토리 선물만"]'::jsonb,0,'메인에 떠서 신경 엄청 썼죠','일촌명 기억나는 분?','cyworld_ilchon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','"카트라이더" 대표 캐릭터, 머리띠 한 소년은?','["다오", "우니", "마리드", "배찌"]'::jsonb,0,'배찌는 친구, 우니는 고양이 모자','드리프트 실력 자랑 타임','kart','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','"쿠키런" 주인공 쿠키의 이름은?','["용감한 쿠키", "버터 쿠키", "초코 쿠키", "딸기맛 쿠키"]'::jsonb,0,'마녀의 오븐에서 탈출!','점프 연타 기억나죠?','cookierun','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','소녀시대의 데뷔곡은?','["소원을 말해봐", "Genie", "Gee", "다시 만난 세계"]'::jsonb,3,'2007년 데뷔','지금도 시위에서 부르는 노래','snsd','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','카라의 "엉덩이 춤"으로 유명한 노래는?','["루팡", "점핑", "맘마미아", "미스터"]'::jsonb,3,'2009년 대히트','엉덩이 춤 가능하신 분?','kara','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','고양이 손 춤으로 유명한 티아라 노래는?','["Day by Day", "롤리폴리", "보핍보핍", "왜 이러니"]'::jsonb,2,'2009년 노래','냥냥 펀치~','tara','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',1,'mc','"TT 포즈"를 유행시킨 그룹은?','["아이오아이", "레드벨벳", "여자친구", "트와이스"]'::jsonb,3,'2016년 "TT"','다 같이 TT 포즈!','twice','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"아이오아이(I.O.I)"를 만든 오디션 프로그램은?','["프로듀스 101", "슈퍼스타K", "K팝스타", "쇼미더머니"]'::jsonb,0,'2016년, 국민 프로듀서님!','"픽미 픽미 픽미 업~"','produce','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','"슈퍼스타K2" 우승자는?','["존박", "허각", "강승윤", "장재인"]'::jsonb,1,'2010년, 환풍기 수리공 출신','오디션 프로 전성기!','superstark','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','무한도전 "무한상사"에서 유재석의 직급은?','["차장", "부장", "사장", "과장"]'::jsonb,1,'"유 부장님!"','우리 회사에도 계시죠?','muhan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','런닝맨에서 "기린"이라 불린 멤버는?','["이광수", "하하", "지석진", "김종국"]'::jsonb,0,'배신의 아이콘이기도','이름표 떼기 해 볼까요?','runningman','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"응답하라 1988"에서 덕선의 남편은?','["정환", "선우", "동룡", "택이"]'::jsonb,3,'"어남택" 확정','어남류파 손 드세요','reply88','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"태양의 후예" 송중기(유시진)의 직업은?','["소방관", "의사", "경찰", "군인"]'::jsonb,3,'"그 어려운 걸 자꾸 해냅니다"','"요"로 끝나는 말투 해 보세요','dots','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',3,'mc','"개그콘서트"가 마지막으로 방송된 해는?','["2016년", "2018년", "2020년", "2022년"]'::jsonb,2,'2020년 6월 휴방(2023년 부활)','"따따따~" 엔딩 음악 기억나죠?','gagcon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"MZ오피스"로 유명한 코미디 프로그램은?','["웃찾사", "개그콘서트", "코미디 빅리그", "SNL 코리아"]'::jsonb,3,'쿠팡플레이 SNL','우리 얘기 아니죠?','mzoffice','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',1,'mc','"럭키비키"의 뜻은?','["운이 정말 나쁨", "안 좋은 일도 긍정적으로 받아들임", "친구와 내기", "복권 당첨"]'::jsonb,1,'"원영적 사고"','오늘 회식도 완전 럭키비키잖아!','lucky','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"꾸안꾸"의 뜻은?','["꾸미고 안 나감", "꾸준히 안 꾸밈", "꾸민 듯 안 꾸민 듯", "꾸중 안 들음"]'::jsonb,2,'제일 어려운 스타일','오늘 꾸안꾸 하고 오신 분?','kkuankku','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"분좋카"의 뜻은?','["분명 좋은 카드", "분노 좋게 카운트", "분위기 좋은 카페", "분식 좋아하는 카톡방"]'::jsonb,2,'주말 데이트 필수 코스','분좋카 추천 받아요','bunjoka','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"군싹"의 뜻은?','["군것질 싹 끊음", "군대 가기 싫어", "군침이 싹 도네", "군고구마 싹쓸이"]'::jsonb,2,'"군침이 싹 도노~"','안주 나오면 군싹!','gunssak','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"머선129"의 뜻은?','["무슨 일이고", "머리끈 129원", "머리 선 129개", "먹을 선물 129"]'::jsonb,0,'경상도 사투리 "머선 일이고"','이 문제 정답률 머선129','meoseon','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"쩝쩝박사"의 뜻은?','["편식하는 사람", "요리 자격증 소지자", "맛있는 조합을 잘 아는 사람", "많이 먹는 사람"]'::jsonb,2,'편의점 꿀조합 장인','우리 중 쩝쩝박사는?','jjeopjjeop','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','1년 동안 80% 이상 출근하면 생기는 기본 연차는?','["12일", "15일", "20일", "10일"]'::jsonb,1,'근로기준법 기준, 이후 2년마다 1일씩 늘어요','연차 다 쓰셨어요?','annual','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','다음 중 4대 보험이 아닌 것은?','["고용보험", "건강보험", "국민연금", "자동차보험"]'::jsonb,3,'나머지 하나는 산재보험','월급 명세서 다시 보기','4insurance','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','연말정산이 "13월의 월급"이라 불리는 이유는?','["연봉이 13등분돼서", "보너스가 13번 나와서", "13월에 월급이 나와서", "낸 세금을 돌려받아서"]'::jsonb,3,'반대로 토해 내면 "13월의 세금폭탄"','올해 환급 받으셨어요?','yearend','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','주휴수당을 받으려면 일주일에 최소 몇 시간 일해야 할까?','["40시간", "20시간", "15시간", "10시간"]'::jsonb,2,'소정 근로 주 15시간 이상','알바 시절 기억나시죠?','juhyu','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',1,'mc','이모지 퀴즈! 🦑🎲💰 이 드라마는?','["더 글로리", "킹덤", "머니 게임", "오징어 게임"]'::jsonb,3,'456억!','무궁화 꽃이~','e_squid','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 🚂🧟‍♂️ 이 영화는?','["#살아있다", "부산행", "반도", "킹덤"]'::jsonb,1,'2016년 공유 주연','KTX 탈 때마다 생각남','e_busan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('이모지',2,'mc','이모지 퀴즈! 👻🗡️💍 이 드라마는?','["구미호뎐", "호텔 델루나", "도깨비", "아랑사또전"]'::jsonb,2,'"메밀꽃 필 무렵"','첫눈 오는 날 소환!','e_goblin','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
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
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','카카오톡이 처음 출시된 해는?','["2008년", "2010년", "2014년", "2012년"]'::jsonb,1,'2010년 3월 아이폰 앱으로 시작','마지막 문제! 점수를 걸고 역전을 노려 보세요.','b_kakao','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','싸이월드 서비스가 시작된 해는?','["2002년", "1996년", "2004년", "1999년"]'::jsonb,3,'미니홈피는 2001년부터','마지막 문제! 올인하실 분?','b_cyworld','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','"강남스타일"이 유튜브 최초로 10억 뷰를 넘은 해는?','["2012년", "2014년", "2013년", "2011년"]'::jsonb,0,'2012년 12월, 유튜브 역사상 처음','마지막 문제! 걸 만큼 걸어 보세요.','b_gangnam','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','넷플릭스가 한국에 정식 서비스를 시작한 해는?','["2018년", "2016년", "2019년", "2014년"]'::jsonb,1,'2016년 1월 한국 진출','마지막 문제! 역전의 기회!','b_netflix','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('베팅',3,'mc','"응답하라 1994" 속 주인공들이 지내던 곳은?','["대학 기숙사", "홍대 원룸", "강남 오피스텔", "신촌 하숙집"]'::jsonb,3,'"신촌 하숙"이 무대','마지막 문제! 응답하라 점수!','b_reply94','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"치이카와"의 한국 별명은?','["먼귀작", "먼작귀", "귀작먼", "작귀먼"]'::jsonb,1,'"먼가 작고 귀여운 녀석"의 줄임말','오늘 굿즈 들고 오신 분?','t_chiikawa','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',1,'mc','"두쫀쿠"는 무엇의 줄임말?','["두 번 쫀득한 쿠키", "두툼한 쫀디 쿠키", "두바이 쫀득 쿠키", "두부 쫀득 쿠키"]'::jsonb,2,'피스타치오 크림 + 카다이프','오픈런 해 본 사람?','t_dubai','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"케이팝 데몬 헌터스"에서 빌보드 1위까지 한 노래는?','["Takedown", "Soda Pop", "How It''s Done", "Golden"]'::jsonb,3,'헌트릭스의 대표곡','다 같이 고음 도전!','t_kdh','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','로제와 브루노 마스가 함께 부른, 술 게임 이름의 노래는?','["Soju", "Hot", "Bomb", "APT."]'::jsonb,3,'"아파트 아파트~"','다 같이 아파트 게임 한 판?','t_apt','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"흑백요리사" 시즌 1 우승자의 별명은?','["트리플 스타", "철가방 요리사", "요리하는 돌아이", "나폴리 맛피아"]'::jsonb,3,'권성준 셰프','"이븐하게" 익었나요?','t_blackwhite','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"흑백요리사" 안성재 셰프의 명대사, "OO하게 익지 않았어요"?','["이븐", "레어", "웰던", "미디엄"]'::jsonb,0,'"채소의 익힘 정도가 이븐하지 않아요"','고기 익힘 정도 이븐한가요?','t_blackwhite','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"폭싹 속았수다"의 뜻은?','["폭삭 망했어요", "너무 맛있어요", "완전히 속았네요", "수고 많으셨습니다"]'::jsonb,3,'제주어 인사말','눈물 버튼 드라마!','t_poksak','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"폭싹 속았수다" 부상길의 추임새로 유행한 말은?','["헐랭", "킹받", "어쩔", "학씨"]'::jsonb,3,'최대훈 배우의 명연기','오늘 학씨 나올 일 없길','t_poksak','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"퉁퉁퉁 사후르"는 어떤 밈?','["디저트 이름", "AI로 만든 이상한 캐릭터 밈", "아이돌 춤 챌린지", "드라마 대사"]'::jsonb,1,'이탈리아풍 이름의 "AI 브레인롯" 밈','다 같이 "퉁퉁퉁~"','t_sahur','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('트렌드',2,'mc','"아보하"는 무엇의 줄임말?','["아침 보고 하루", "아이 보는 하루", "아주 보통의 하루", "아무튼 보람찬 하루"]'::jsonb,2,'평범한 하루의 소중함, 트렌드 키워드로 뽑혔어요','오늘은 아보하 말고 특별한 하루!','t_aboha','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','요즘 "밤티"의 뜻은?','["못생기거나 촌스러움", "밤 티라미수", "밤새 노는 사람", "밤에 마시는 차"]'::jsonb,0,'게임 아바타 짤에서 시작된 말','오늘 우리 옷차림은 밤티 아니죠?','w_bamti','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"밤티"의 반대말로 유행한 사람 이름은?','["아이유", "장원영", "카리나", "윈터"]'::jsonb,1,'방송에서 비비가 "밤티 반대말은 장원영"이라고 해서 유행','완전 장원영이잖아!','w_bamti','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"테토남"의 "테토"는 무엇에서 왔을까?','["테스토스테론", "테트리스", "테토라(새 이름)", "테이크아웃"]'::jsonb,0,'반대로 "에겐남"은 에스트로겐','우리 중 테토남은?','w_teto','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"감다살"의 뜻은?','["감자 다 샀어", "감정 다 살림", "감기 다 나았어", "감 다 살았네(센스 최고)"]'::jsonb,3,'반대말은 "감다뒤"','오늘 진행 감다살?','w_gamdasal','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"T발 C야?"는 어떤 상황에서 쓰는 말?','["택시를 잡을 때", "티셔츠를 고를 때", "시험 점수가 C일 때", "공감 없이 너무 이성적으로 말할 때"]'::jsonb,3,'MBTI의 T(사고형)에서 나온 밈','혹시 T세요?','w_tbal','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('요즘 말',2,'mc','"원영적 사고"란?','["나쁜 일도 긍정적으로 바꿔 생각하기", "영원히 생각하기", "원래대로 돌아가기", "원하는 것만 하기"]'::jsonb,0,'"럭키비키잖아~"','오늘 문제 틀려도 럭키비키!','w_wonyoung','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','9X년생 100명에게 물었습니다! 나는 테토? 에겐?','["테토", "에겐", "반반", "모르겠음"]'::jsonb,null,'','솔직하게 골라 주세요!','s_teto','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 유행 디저트는?','["두쫀쿠", "탕후루", "요아정", "버터떡"]'::jsonb,null,'','눈치 싸움 시작!','m_dessert','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('소수결',2,'minority','소수가 이긴다! 남들이 덜 고를 것 같은 치이카와 캐릭터는?','["치이카와", "하치와레", "우사기", "모몽가"]'::jsonb,null,'','최애 말고 소수를!','m_chiikawa','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','2026년 "러브 어택" 역주행으로 멜론 1위에 오른 걸그룹은?','["키스오브라이프", "트리플에스", "리센느", "아일릿"]'::jsonb,2,'2024년 8월 발표곡이 2년 만에 1위!','"러브 어택" 따라 불러 볼까요?','p_rescene','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','리센느 역주행의 시작이 된 유튜브 채널의 주인공 멤버는?','["제나", "미나미", "리브", "원이"]'::jsonb,3,'채널명 "안녕하세요원이입니다잘부탁드립니다"','채널명 한 번에 말해 보기!','p_rescene','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','리센느가 리메이크한 "Pretty Girl"의 원곡 가수는?','["소녀시대", "티아라", "원더걸스", "카라"]'::jsonb,3,'2008년 카라의 노래','"프리티 걸~"','p_prettygirl','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','기안84가 2023년 대상을 받은 시상식은?','["MBC 연예대상", "SBS 연예대상", "KBS 연예대상", "백상예술대상"]'::jsonb,0,'"나 혼자 산다"로 비연예인 출신 첫 대상','다 같이 박수!','p_kian','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','기안84의 마라톤 도전 예능 이름은?','["극한84", "인생84", "달려84", "러닝84"]'::jsonb,0,'"인생84"는 그의 유튜브 채널','오늘 회식 끝나고 뛰실 분?','p_kian','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','"태계일주"에 기안84와 함께 나온 멤버가 아닌 사람은?','["빠니보틀", "이시언", "덱스", "곽튜브"]'::jsonb,3,'곽튜브는 "지구마불 세계여행" 등으로 유명','여행 유튜버 전성시대!','p_taegye','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','유튜브 2025년 결산 인기 크리에이터 1위로 꼽힌 사람은?','["빠니보틀", "침착맨", "추성훈", "풍자"]'::jsonb,2,'유튜브 연말 결산 보도 기준','"아조씨" 채널 보시는 분?','p_choo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','"한사랑산악회"로 유명한 유튜브 채널은?','["빠더너스", "너덜트", "숏박스", "피식대학"]'::jsonb,3,'"이택조 회장님!"','부장님 성대모사 가능하신 분?','p_psick','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','흑백요리사 심사위원 안성재 셰프의 미쉐린 3스타 레스토랑은?','["정식당", "밍글스", "라연", "모수"]'::jsonb,3,'국내 유일 3스타였던 곳','"이븐"하게 정답!','p_ahn','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','아이브 장원영의 "원영적 사고"를 대표하는 말은?','["갓생", "럭키비키", "완전 럭키", "오히려 좋아"]'::jsonb,1,'"완전 럭키비키잖아~"','틀려도 럭키비키!','p_wonyoung','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('인물',2,'mc','"쯔양"은 어떤 콘텐츠로 유명한 유튜버?','["뷰티", "게임", "먹방", "여행"]'::jsonb,2,'한 번에 라면 10봉 이상','오늘 쯔양처럼 드실 분?','p_tzuyang','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','수학여행 단골 "경주"에서 볼 수 없는 곳은?','["경복궁", "석굴암", "첨성대", "불국사"]'::jsonb,0,'경복궁은 서울!','수학여행 숙소 베개 싸움 기억나죠?','trip','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','"국민학교"가 "초등학교"로 이름을 바꾼 해는?','["2002년", "1988년", "1996년", "2000년"]'::jsonb,2,'우리가 입학할 땐 이미 초등학교!','부장님들은 국민학교 출신','school_name','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('학창시절',2,'mc','고등학생 때 PMP로 가장 많이 본 것은?','["게임 영상", "드라마", "뮤직비디오", "인터넷 강의"]'::jsonb,3,'…라고 부모님께 말했죠','진짜 인강만 본 사람?','pmp','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','"모두의 마블"의 원조 격인 보드게임은?','["부루마불", "할리갈리", "루미큐브", "젠가"]'::jsonb,0,'무인도에 갇히면 3턴 쉬기','황금 열쇠!','marble','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','카카오프렌즈 "무지"는 무엇을 입은 토끼?','["양파 옷", "감자 옷", "단무지 옷", "바나나 옷"]'::jsonb,2,'사실 토끼라는 걸 아셨나요?','이모티콘 뭐 쓰세요?','muzi','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('게임',2,'mc','카카오프렌즈 "라이언"의 특징은?','["줄무늬 없는 호랑이", "귀가 없는 강아지", "꼬리가 없는 곰", "갈기가 없는 수사자"]'::jsonb,3,'그래서 늘 모자를 쓰는(?) 느낌','라이언 굿즈 하나쯤은 있죠?','ryan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','"빵꾸똥꾸"를 유행시킨 시트콤은?','["순풍산부인과", "지붕 뚫고 하이킥", "거침없이 하이킥", "논스톱"]'::jsonb,1,'2009년, 해리의 명대사','"빵꾸똥꾸!" 한 번 해 주세요','highkick2','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','드라마 "꽃보다 남자" 구준표 역 배우는?','["이민호", "김현중", "김범", "김준"]'::jsonb,0,'2009년 F4 열풍','F4 브로마이드 있던 사람?','f4','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('추억',2,'mc','개그콘서트 "달인" 코너의 주인공은?','["정종철", "유세윤", "김병만", "박성광"]'::jsonb,2,'"16년 동안 ○○만 하신 달인"','달인 정신으로 다음 문제!','dalin','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"나 혼자 산다" 무지개 회원 회장으로 오래 활약한 사람은?','["이시언", "박나래", "기안84", "전현무"]'::jsonb,3,'"무지개 회장님"','혼자 사시는 분 손!','nahonsan','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('가요',2,'mc','방탄소년단이 처음으로 빌보드 핫100 1위를 한 노래는?','["Butter", "Fake Love", "Dynamite", "Boy With Luv"]'::jsonb,2,'2020년, 전곡 영어 가사','다 같이 "다이나다이나~"','bts_debut','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('예능',2,'mc','"나는 솔로" 남자 출연자 가명이 아닌 것은?','["광수", "영수", "상철", "민수"]'::jsonb,3,'영수·영호·영식·영철·광수·상철 등','오늘 여기 영수 계세요?','solo','','peer','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'ox','연습 문제! 이 퀴즈는 빨리 맞힐수록 높은 점수를 획득한다','[]'::jsonb,0,'맞아요! 정답을 맞히면 기본 점수를 받고, 빨리 누를수록 점수가 더 붙어요.','연습 첫 문제예요! 폰에 뜬 보기 하나만 꾹 누르면 끝이에요. 빨리 맞힐수록 높은 점수를 획득해요!','pr_speed','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'ox','연습 문제! 한 번 낸 답은 바꿀 수 없다','[]'::jsonb,0,'한 번 누르면 못 바꿔요. 신중하게, 하지만 빠르게 눌러 주세요!','연습이니까 편하게 눌러 보세요!','pr_once','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'mc','연습 문제! 1 + 1 × 2 = ?','["6", "3", "4", "2"]'::jsonb,1,'곱셈을 먼저 하니까 1 더하기 2, 그래서 3이에요! 본게임에도 이런 함정 문제가 나오니까 조심하세요.','이번엔 산수 문제 하나 낼게요! 함정 조심하세요!','pr_math','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'mc','연습 문제! 오늘 우리가 하는 퀴즈 이름은?','["석잔 퀴즈", "한잔 퀴즈", "두잔 퀴즈", "막잔 퀴즈"]'::jsonb,1,'한잔 하면서 즐겁게 풀어 봐요!','다 같이 짠 하고 시작할게요!','pr_name','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'survey','연습 문제(다수결)! 지금 내 기분은?','["최고", "좋음", "배고픔", "집에 가고 싶음"]'::jsonb,null,'본게임에도 이렇게 가장 많이 고른 답이 정답이 되는 문제가 나와요.','정해진 정답은 없고, 가장 많은 사람이 고른 답이 정답이 돼요. 지금 기분을 솔직하게 눌러 주세요.','pr_mood','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('연습',1,'minority','연습 문제(소수결)! 남들이 덜 고를 것 같은 숫자는?','["1", "2", "3", "4"]'::jsonb,null,'가장 적게 고른 답이 정답인 문제도 있어요','눈치 싸움 연습!','pr_num','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 2026년 최저시급은 얼마일까요?','["원"]'::jsonb,10320,'2025년 10,030원에서 2.9% 올랐어요','내 시급 아니고 최저시급!','n_minwage','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'mc','잠실 롯데월드타워는 몇 층일까요?','["101층","112층","123층","133층"]'::jsonb,2,'높이가 555m로 우리나라에서 가장 높은 건물이에요. 전망대 서울스카이는 117층부터 맨 꼭대기까지 있어요.','이번엔 층수 문제예요! 잠실 가면 늘 보이는 그 건물, 몇 층인지 감으로 골라 보세요.','n_lotte','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! "무한도전" 마지막 방송은 몇 회였을까요?','["회"]'::jsonb,563,'2018년 3월 31일 종영','13년의 역사!','n_muhan','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 여의도 63빌딩은 지상 몇 층일까요?','["층"]'::jsonb,60,'이름은 63이지만 지상은 60층, 지하 3층','이름에 속지 마세요!','n_63','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 아이유가 데뷔한 해는?','["년"]'::jsonb,2008,'"미아"로 데뷔, 15살이었어요','국민 여동생의 시작!','n_iu','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 한국 프로야구가 출범한 해는?','["년"]'::jsonb,1982,'원년 우승은 OB 베어스','야구팬 실력 발휘!','n_kbo','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('숫자',2,'num','숫자 맞히기! 서울 지하철은 1호선부터 몇 호선까지 있을까요?','["호선"]'::jsonb,9,'번호 노선 기준(신분당선 등 제외)','출근길 생각해 보세요!','n_subway','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','"주 52시간"에서 52시간은 법정 근로 40시간 + 연장 근로 몇 시간?','["12시간", "16시간", "10시간", "8시간"]'::jsonb,0,'연장 근로는 주 12시간까지','야근 계산 들어갑니다','w_52','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','퇴직금을 받으려면 최소 얼마나 일해야 할까?','["2년 이상", "3년 이상", "6개월 이상", "1년 이상"]'::jsonb,3,'주 15시간 이상, 1년 이상 근무','다들 1년은 넘으셨죠?','w_severance','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','결재 서류에서 "전결"의 뜻은?','["결재를 취소함", "전원이 함께 결재", "결재를 미룸", "위임받은 사람이 대신 최종 결재"]'::jsonb,3,'팀장 전결, 본부장 전결 등','결재 라인 아시는 분?','w_jeongyeol','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','엑셀에서 오늘 날짜를 바로 넣는 단축키는?','["Ctrl + T", "Alt + =", "Ctrl + ;", "Ctrl + D"]'::jsonb,2,'Ctrl + Shift + ; 는 현재 시각','엑셀 고수 나와 주세요','w_excel','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',2,'mc','파워포인트에서 슬라이드 쇼를 처음부터 시작하는 키는?','["F5", "F2", "F11", "F12"]'::jsonb,0,'Shift + F5 는 현재 슬라이드부터','발표 전 필수 키!','w_ppt','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('회사',3,'mc','국민연금 보험료율은 2026년부터 매년 얼마씩 오를까?','["0.5%p", "0.3%p", "2%p", "1%p"]'::jsonb,0,'9%에서 13%까지 8년에 걸쳐 인상','월급 명세서 확인해 보세요','w_pension','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','직장인 100명에게 물었습니다! 월요병 극복 방법 1위는?','["커피", "점심 메뉴 기대", "주말 계획 세우기", "그냥 버티기"]'::jsonb,null,'','솔직하게 골라 주세요!','s_monday','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('다수결',2,'survey','직장인 100명에게 물었습니다! 연말 보너스가 나오면 제일 먼저?','["저축·투자", "여행", "가족 선물", "대출 상환"]'::jsonb,null,'','보너스 기원!','s_bonus','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'stop','10초 스톱워치! 숫자는 3초 뒤 사라져요. 정확히 10초에 STOP!','[]'::jsonb,10000,'감으로 10초 세기, 쉬워 보이지만 어렵죠?','다 같이 속으로 세 보세요!','b_stop10','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'stop','7초 스톱워치! 숫자는 3초 뒤 사라져요. 정확히 7초에 STOP!','[]'::jsonb,7000,'짧을수록 더 어려워요','7초! 집중!','b_stop7','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'unique','눈치 숫자! 1~100 중 하나를 고르세요. 아무도 안 겹친 숫자 중 가장 작은 숫자가 승리!','[]'::jsonb,null,'다들 1을 피할 거라 생각했죠?','눈치 싸움 갑니다! 너무 작으면 겹치고, 너무 크면 져요','b_unique1','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'unique','눈치 숫자 2라운드! 지난번 결과를 떠올려 보세요. 혼자 고른 가장 작은 숫자가 승리!','[]'::jsonb,null,'역으로 노린 사람이 있었을까요?','2라운드! 아까 본 숫자는 피할까요?','b_unique2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','다른 하나 찾기! 넷 중 성격이 다른 하나는?','["연어", "상어", "참치", "고래"]'::jsonb,3,'고래만 포유류예요','함정 조심!','b_odd1','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','다른 하나 찾기! 넷 중 수도가 아닌 도시는?','["캔버라", "시드니", "오타와", "도쿄"]'::jsonb,1,'호주의 수도는 캔버라, 캐나다는 오타와','여행 좀 다녀 보신 분?','b_odd2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','다른 하나 찾기! 넷 중 과일이 아닌 것은?','["바나나", "토마토", "아보카도", "고구마"]'::jsonb,3,'토마토·아보카도는 식물학적으로 과일이에요','헷갈리죠?','b_odd3','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','업다운! 한라산 높이는 2,000m보다?','["높다 ▲", "낮다 ▼"]'::jsonb,1,'1,947m라서 아깝게 낮아요','감으로 갑니다!','b_updown1','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','업다운! 에베레스트산 높이는 9,000m보다?','["낮다 ▼", "높다 ▲"]'::jsonb,0,'8,849m로 9,000m에는 못 미쳐요','세계 최고봉!','b_updown2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',2,'mc','업다운! 사람 몸의 뼈 개수는 200개보다?','["많다 ▲", "적다 ▼"]'::jsonb,0,'성인 기준 206개','과학 시간 기억나세요?','b_updown3','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','순서 맞히기! 88 서울올림픽 · 2002 월드컵 · 평창올림픽, 먼저 열린 순서는?','["월드컵 → 서울올림픽 → 평창", "서울올림픽 → 평창 → 월드컵", "서울올림픽 → 월드컵 → 평창", "평창 → 서울올림픽 → 월드컵"]'::jsonb,2,'1988 → 2002 → 2018','역사 감각 테스트!','b_order1','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('상식',3,'mc','순서 맞히기! 카카오톡 · 인스타그램 · 틱톡, 먼저 나온 순서는?','["카톡 → 인스타 → 틱톡", "틱톡 → 카톡 → 인스타", "카톡 → 틱톡 → 인스타", "인스타 → 카톡 → 틱톡"]'::jsonb,0,'카카오톡 2010.3, 인스타그램 2010.10, 틱톡 2016','앱 고인물 나와 주세요','b_order2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'num','규칙 찾기! 2, 6, 12, 20, 30, ? 다음 숫자는?','[""]'::jsonb,42,'1×2, 2×3, 3×4 … 6×7 = 42','두뇌 풀가동!','b_seq1','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'num','규칙 찾기! 1, 1, 2, 3, 5, 8, ? 다음 숫자는?','[""]'::jsonb,13,'앞의 두 수를 더하는 피보나치 수열','유명한 수열이에요','b_seq2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 빨간 과일은?','["사과", "석류", "딸기", "체리"]'::jsonb,0,'빨간 과일 넷 중 나무에서 크게 열리는 건 사과·석류, 뉴턴은 사과','첫 힌트로는 못 맞혀요. 기다릴수록 쉬워지고 점수는 줄어요!','b_apple','','all','["빨간색", "나무에서 딴다", "주먹만 하다", "뉴턴"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 노란 캐릭터는?','["피카츄", "미니언", "트위티", "스폰지밥"]'::jsonb,0,'노란 캐릭터 넷 중 게임에서 나오고 전기를 쓰는 건 피카츄','노란 친구들 중 누구일까요?','b_pikachu','','all','["노란색", "작고 귀엽다", "게임에도 나온다", "전기"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 대표팀 감독은?','["아드보카트", "히딩크", "베어벡", "슈틸리케"]'::jsonb,1,'넷 다 외국인 감독, 셋은 네덜란드 출신. 2002년 4강은 히딩크','축구팬 실력 발휘!','b_hiddink','','all','["외국인 감독", "네덜란드 출신", "2002년", "4강 신화"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 겨울 손님은?','["산타클로스", "펭귄", "루돌프", "눈사람"]'::jsonb,0,'12월·빨강·하얀 수염까지 오면 산타','크리스마스 느낌 오나요?','b_santa','','all','["겨울", "빨간색", "하얀 수염", "굴뚝"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 여름 과일은?','["참외", "멜론", "복숭아", "수박"]'::jsonb,3,'덩굴에서 자라고 겉은 초록·속은 빨강','시원한 거 하나!','b_watermelon','','all','["여름", "덩굴에서 자란다", "겉은 초록", "속은 빨강"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 국민 MC는?','["신동엽", "강호동", "전현무", "유재석"]'::jsonb,3,'넷 다 국민 MC, 개그맨 출신 중 무한도전·메뚜기는 유재석','국민 MC 대결!','b_mc','','all','["국민 MC", "개그맨 출신", "무한도전", "메뚜기"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 가수는?','["아이유", "수지", "윤아", "태연"]'::jsonb,0,'가수 출신·90년대생·배우 활동까지 오면 아이유·수지, 3단 고음은 아이유','가수 겸 배우 넷!','b_iu','','all','["가수 출신", "1990년대생", "배우로도 활동", "3단 고음"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 커피 브랜드는?','["이디야", "스타벅스", "투썸플레이스", "메가커피"]'::jsonb,1,'넷 다 어디에나 있는 커피 프랜차이즈, 사이렌 오더·초록 로고는 스타벅스','오늘 커피 어디서 드셨어요?','b_coffee','','all','["커피", "어디에나 있다", "사이렌 오더", "초록색 로고"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 직장인의 연례 행사는?','["인사평가", "성과급", "연말정산", "건강검진"]'::jsonb,2,'넷 다 해마다 회사에서 챙기는 일, 영수증·13월의 월급은 연말정산','직장인 필수 행사!','b_yearend','','all','["해마다 한 번", "회사에서 챙긴다", "영수증", "13월의 월급"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','연상 퀴즈! 힌트가 가리키는 한 주의 순간은?','["일요일 밤", "월요병", "점심시간", "불금"]'::jsonb,1,'넷 다 직장인의 한 주, 출근·알람·커피 두 잔은 월요병','직장인이라면 다 알죠','b_monday','','all','["직장인", "한 주에 한 번", "알람", "커피 두 잔"]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','추리! 철수는 영희보다 크고, 민수는 철수보다 커요. 키가 가장 작은 사람은?','["철수", "영희", "민수", "알 수 없다"]'::jsonb,1,'민수 > 철수 > 영희 순이에요','차근차근 줄 세워 보세요!','b_logic1','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','함정 추리! 달리기 시합에서 2등을 제치면 나는 몇 등?','["1등", "2등", "3등", "알 수 없다"]'::jsonb,1,'2등을 제치면 내가 2등이에요. 1등은 아직 앞에!','머리 말고 다리로 생각해 보세요','b_logic2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'mc','함정 추리! 1년 열두 달 중 28일이 있는 달은 몇 개?','["1개", "2개", "6개", "12개"]'::jsonb,3,'모든 달에 28일은 있어요!','2월만 떠올리면 함정입니다','b_logic3','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'num','추리! 엘리베이터가 1층에서 3층까지 10초. 같은 속도로 1층에서 9층까지는 몇 초?','["초"]'::jsonb,40,'1→3층은 2층 올라가는 데 10초, 1→9층은 8층이라 40초','30초라고 쓰셨다면… 함정!','b_logic4','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',2,'num','규칙 찾기! 3, 5, 9, 17, 33, ? 다음 숫자는?','[""]'::jsonb,65,'앞 숫자 × 2 − 1 → 33×2−1 = 65','규칙이 보이시나요?','b_seq3','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('두뇌',3,'mc','규칙 찾기! 월, 수, 금, 일, ? 다음은?','["화", "목", "토", "월"]'::jsonb,0,'하루씩 건너뛰어요: 일 → (월) → 화','요일 달력을 떠올려 보세요','b_seq4','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
-- 짧은 과학 상식(science_questions.py)
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'mc','물이 끓는 온도는? (1기압 기준)','["90℃", "100℃", "120℃", "80℃"]'::jsonb,1,'높은 산 위에서는 기압이 낮아서 100℃보다 낮은 온도에서 끓어요.','라면 끓일 때 생각해 보세요!','sc_boil','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','지구에서 가장 가까운 별은?','["달", "북극성", "시리우스", "태양"]'::jsonb,3,'태양도 별이에요! 달은 별이 아니라 지구를 도는 위성이에요.','밤하늘만 떠올리시면 안 돼요!','sc_star','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','사람 몸에서 가장 큰 장기는?','["폐", "피부", "간", "뇌"]'::jsonb,1,'피부도 장기예요! 몸속에 있는 장기 중에서는 간이 가장 커요.','몸속만 생각하면 함정에 빠질 수도 있어요!','sc_organ','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','다음 중 포유류가 아닌 것은?','["펭귄", "박쥐", "고래", "오리너구리"]'::jsonb,0,'펭귄은 새예요. 오리너구리는 알을 낳지만 새끼에게 젖을 먹이는 포유류예요.','동물 친구들이 모였어요!','sc_mammal','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'ox','번개가 번쩍한 뒤에 천둥소리가 들리는 건 빛이 소리보다 빠르기 때문이다.','[]'::jsonb,0,'빛은 1초에 약 30만 km를 가고, 소리는 1초에 약 340m를 가요.','번쩍 하고 나서 하나, 둘, 셋 세어 보세요!','sc_thunder','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','태양계에서 가장 큰 행성은?','["해왕성", "지구", "토성", "목성"]'::jsonb,3,'목성 안에는 지구가 1,300개 넘게 들어갈 수 있어요.','우주로 한번 떠나 볼까요?','sc_jupiter','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'mc','물(H₂O)을 이루는 원소는?','["수소와 질소", "산소와 질소", "수소와 산소", "탄소와 산소"]'::jsonb,2,'수소 두 개와 산소 하나가 만나면 물이 돼요.','화학 시간 기억나세요?','sc_water','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','금붕어의 기억력은 3초밖에 안 된다.','[]'::jsonb,1,'실험해 보니 금붕어는 몇 달 전 일도 기억했어요. 3초는 잘못 알려진 이야기예요.','어디서 많이 들어 본 얘기죠?','sc_goldfish','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','무지개 일곱 색깔 중 가장 바깥쪽 색은?','["노랑", "파랑", "보라", "빨강"]'::jsonb,3,'바깥쪽부터 빨주노초파남보 순서예요.','비 온 뒤 하늘을 떠올려 보세요!','sc_rainbow','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'ox','달은 스스로 빛을 낸다.','[]'::jsonb,1,'달은 햇빛을 받아서 반사하는 거예요.','오늘 밤 달 보신 분 계세요?','sc_moon','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','어른 몸에 있는 뼈는 몇 개쯤일까?','["약 206개", "약 306개", "약 106개", "약 506개"]'::jsonb,0,'아기는 300개쯤 가지고 태어나는데, 자라면서 뼈가 합쳐져요.','손가락으로 세다간 밤새요!','sc_bone','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','다음 중 소리가 전달되지 않는 곳은?','["쇠막대 속", "우주 공간", "물속", "나무 속"]'::jsonb,1,'소리는 공기나 물처럼 전해 줄 물질이 있어야 해요. 우주는 거의 텅 빈 진공이에요.','영화 속 우주 폭발 장면 떠올려 보세요!','sc_sound','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'mc','식물이 햇빛을 받아 양분을 만드는 과정은?','["증산 작용", "발효", "광합성", "호흡"]'::jsonb,2,'이산화탄소와 물로 포도당과 산소를 만들어요.','과학 시간 단골 문제예요!','sc_photo','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'mc','다음 중 가장 단단한 광물은?','["다이아몬드", "금", "석영", "철"]'::jsonb,0,'다이아몬드는 굳기 10으로 자연에서 가장 단단해요.','이건 금방 맞히실 거예요!','sc_diamond','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',3,'ox','노을이 붉은 건 빨간빛이 공기에 가장 잘 흩어지기 때문이다.','[]'::jsonb,1,'반대예요! 파란빛은 먼 길을 오면서 다 흩어지고, 잘 안 흩어지는 빨간빛만 남아서 붉게 보여요.','퇴근길에 노을 보신 적 있으시죠?','sc_sunset','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','비행기 블랙박스의 실제 색깔은?','["흰색", "검은색", "빨간색", "주황색"]'::jsonb,3,'사고가 나도 잘 찾을 수 있게 눈에 잘 띄는 주황색으로 칠해요.','비행기 타 보신 분 많으시죠?','sc_blackbox','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','사람은 뇌의 10%만 사용한다.','[]'::jsonb,1,'뇌를 찍어 보면 하루 동안 거의 모든 부분이 일해요. 10%는 근거 없는 이야기예요.','영화에서 많이 들어 본 얘기죠?','sc_brain','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','주기율표의 첫 번째 원소는?','["산소", "수소", "헬륨", "탄소"]'::jsonb,1,'수소는 우주에서 가장 흔한 원소이기도 해요.','고등학교 화학 시간으로 돌아가 볼게요!','sc_hydrogen','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'mc','다음 중 곤충이 아닌 것은?','["개미", "나비", "매미", "거미"]'::jsonb,3,'곤충은 다리가 6개예요. 거미는 다리가 8개라서 곤충이 아니에요.','벌레라고 다 같은 게 아니에요!','sc_insect','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','소리의 크기를 나타내는 단위는?','["룩스(lx)", "데시벨(dB)", "와트(W)", "헤르츠(Hz)"]'::jsonb,1,'헤르츠는 소리의 높낮이를, 룩스는 밝기를 나타내는 단위예요.','단위 문제 하나 갈게요!','sc_db','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','전자레인지는 음식 속 물 분자를 흔들어서 데운다.','[]'::jsonb,0,'전자파가 물 분자를 빠르게 흔들면 열이 나요. 그래서 물기가 많은 음식이 잘 데워져요.','야식 데우실 때 생각해 보세요!','sc_micro','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',3,'mc','햇빛이 태양에서 지구까지 오는 데 걸리는 시간은?','["약 8초", "약 8시간", "약 8분", "약 8일"]'::jsonb,2,'지금 보는 햇빛은 8분쯤 전에 태양을 떠난 빛이에요.','보기 숫자가 전부 같아요!','sc_light8','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','고래는 아가미로 숨을 쉰다.','[]'::jsonb,1,'고래는 포유류라서 폐로 숨을 쉬어요. 머리 위 숨구멍으로 물을 뿜는 게 숨 쉬는 모습이에요.','바다 친구 문제예요!','sc_whale','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','사람 피가 빨간 건 피 속의 무엇 때문일까?','["구리", "칼슘", "소금", "철분"]'::jsonb,3,'적혈구 속 헤모글로빈에 철분이 들어 있어서 빨개요. 문어 피는 구리 때문에 파란색이에요.','과학 시간에 배운 거 기억나세요?','sc_blood','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','우리 몸에서 비타민 D가 가장 많이 만들어지게 하는 것은?','["커피 마시기", "잠자기", "물 마시기", "햇볕 쬐기"]'::jsonb,3,'피부가 햇볕을 받으면 비타민 D를 만들어요. 사무실에만 있으면 부족해지기 쉬워요.','직장인들이 많이 부족하다는 그 비타민이에요!','sc_vitd','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','물은 얼면 부피가 줄어든다.','[]'::jsonb,1,'물은 얼면 부피가 10% 정도 늘어나요. 그래서 얼음이 물에 뜨고, 겨울에 수도관이 터지기도 해요.','겨울이니까 얼음 문제 하나 낼게요!','sc_ice','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'mc','손톱과 머리카락을 이루는 주요 성분은?','["케라틴", "지방", "칼슘", "콜라겐"]'::jsonb,0,'케라틴이라는 단백질이에요. 동물의 뿔이나 새의 부리도 케라틴으로 되어 있어요.','거울 보면서 생각해 보세요!','sc_keratin','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',3,'mc','공기 중에 가장 많은 기체는?','["산소", "질소", "이산화탄소", "아르곤"]'::jsonb,1,'질소가 약 78%, 산소가 약 21%예요.','지금 숨 쉬고 계신 그 공기요!','sc_air','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','소금물은 맹물보다 낮은 온도에서 언다.','[]'::jsonb,0,'소금이 녹아 있으면 어는 온도가 내려가요. 그래서 겨울에 길에 염화칼슘을 뿌려요.','이번엔 OX 문제예요!','sc_salt','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',1,'mc','달이 지구 주위를 한 바퀴 도는 데 걸리는 시간은?','["약 일주일", "약 하루", "약 1년", "약 한 달"]'::jsonb,3,'약 27일이 걸려요. 보름달에서 다음 보름달까지는 약 29.5일이라서 이게 음력 한 달이 됐어요.','보름달 생각하면서 골라 보세요!','sc_moon2','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
insert into hq_bank (cat,diff,type,q,opts,answer,note,host,topic,media,pack,hints) values ('과학',2,'ox','혀는 부위마다 느끼는 맛이 정해져 있다.','[]'::jsonb,1,'혀는 어느 부분이든 단맛, 짠맛, 신맛, 쓴맛을 다 느껴요. 혀 지도는 잘못 알려진 이야기예요.','교과서에서 본 혀 지도 기억나세요?','sc_tongue','','all','[]'::jsonb) on conflict (q, media) do update set pack=excluded.pack, hints=excluded.hints, cat=excluded.cat, diff=excluded.diff, type=excluded.type, opts=excluded.opts, answer=excluded.answer, note=excluded.note, host=excluded.host, topic=excluded.topic;
-- 진행자가 앱에서 지운 문제는 다시 넣지 않는다
delete from hq_bank b using hq_bank_deleted d where b.q = d.q and b.media = d.media;
