---
name: quiz-set-edit
description: 한잔 퀴즈의 실제 서버 문제 세트(hq_questions·hq_images·hq_audio·hq_saved_sets)를 고치거나 순서를 바꾸기 전에 반드시 사용. 문제 추가·삭제·교체·자리 바꾸기·코너 이동·세트 저장/불러오기, 멘트·해설·연출 수정 요청이 오면 먼저 읽는다.
---

# 문제 세트 고치기 (실서버)

## 왜 필요한가
리허설 중에 문제 자리를 바꿨더니, 이미 2번에서 낸 문제가 10번에 또 나왔다.
게임 진행은 `hq_state.qi`(지금 몇 번째)만 보고 다음 번호를 연다. 진행 중에 자리를 옮기면
- 이미 지나간 번호로 옮긴 문제는 **영영 안 나오고**
- 아직 안 온 번호로 옮긴 문제는 **두 번 나온다.**

앱 기능(세트 만들기·연습 넣기·은행에서 넣기·세트 불러오기)은 전부 대기 단계 전용이라 안전하다.
사고는 **SQL로 직접 고칠 때** 난다. 그래서 DB에 안전장치(트리거 `hq_guard_questions`)를 걸어 두었다:
대기 단계가 아니면 문제 추가·삭제·자리 이동이 `SET_LOCKED_IN_GAME` 으로 막힌다. (같은 자리 내용 수정은 허용)

## 순서 (매번)
1. **지금 단계 확인** — `select phase, qi, (select count(*) from hq_players where not is_bot) humans from hq_state where id=1;`
2. 무엇을 고치는지 나눈다.
   - **자리·구성 변경**(추가·삭제·순서·코너 이동): `phase = 'lobby'` 일 때만. 아니면 고치지 말고
     "리허설이 진행 중이라 끝나고 새 게임을 누르면 바꿀게요" 라고 사용자에게 말한다.
     저장 세트(`hq_saved_sets`)만 먼저 고쳐 두는 건 괜찮다(다음 불러오기 때 반영).
   - **내용만 수정**(멘트·해설·연출·보기 글자): 게임 중에도 가능. 단 이미 지나간 번호(`idx <= qi`)는
     지금 판엔 안 보인다는 걸 알린다. 지금 열린 문제(`idx = qi`)의 정답·보기는 건드리지 않는다.
3. 자리를 바꿀 땐 `hq_questions`·`hq_images`·`hq_audio` 의 idx 를 **같이** 옮긴다(+1000 으로 비켰다가 제자리로).
4. 고친 뒤 확인 쿼리:
   - 중복: `select q, count(*) from hq_questions group by q having count(*) > 1;` → 0행이어야 한다
   - 번호 빈칸: `select count(*), max(idx) from hq_questions;` → count = max + 1
   - 사진·노래 짝: 사진 문제(reveal <> '')마다 hq_images, 노래 문제마다 hq_audio 가 있는지
5. 저장 세트 반영: 대기 단계면 `hq_admin(pin, 'set_save', {"name": ...})`.
   게임 중이면 set_save 를 부르지 말고(진행 중 상태가 같이 저장됨) `hq_saved_sets.qs` 의 해당 항목만 jsonb 로 고친다.
6. 사용자에게 알릴 것: 무엇을 바꿨는지, 지금 판에 반영되는지(아니면 언제부터인지), 저장 세트에도 들어갔는지.

## 하지 말 것
- 트리거를 끄거나(`disable trigger`) 우회하지 않는다.
- 진행 중인 게임의 단계(`hq_state`)를 바꾸지 않는다.
- 공개 저장소 파일에 실제 이름·사내 ID 를 적지 않는다(실데이터는 DB 에만).
