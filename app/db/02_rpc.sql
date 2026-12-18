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
