import { useEffect, useMemo, useRef, useState } from 'react'
import { ChevronDown, ScrollText } from 'lucide-react'
import { cornerInfo } from '../lib/ui'

// 진행 대본: 식순 전체를 한눈에. 지금 단계는 강조하고 자동으로 그 자리로 스크롤한다.
// 문제 세트(코너 순서)를 읽어 코너별 대사를 만들고, 절반 지점엔 중간 순위 대사를 끼운다.

// 코너 이름으로 고르는 대사(진행 멘트 + 센스 멘트)
export function cornerLines(round, first) {
  const r = round ?? ''
  if (/몸풀기/.test(r)) return ['가볍게 몸부터 풀고 가겠습니다! 첫 문제는 다 같이 박수 칠 준비 하시고요.', ['틀려도 괜찮아요, 몸풀기니까요. 대신 점수는 진짜로 들어갑니다~', '빨리 맞힐수록 높은 점수를 획득해요. 고민은 짧게!']]
  if (/연도/.test(r)) return ['이번엔 사진 연도 맞히기! 우리끼리 찍은 사진을 보고 몇 년도인지 맞혀 주세요. 머리 스타일, 옷, 마스크… 힌트가 다 숨어 있어요!', ['사진 속 본인 찾으신 분, 그때 기억나세요?', '그때 그 시절, 다들 그대로세요~']]
  if (/발언/.test(r)) return ['이번엔 단톡방 명대사와 사진이에요! 말투만 보고, 사진만 보고 누군지 맞혀 보세요!', ['주인공분들은 표정 관리 부탁드려요!', '본인 대사 나와도 놀라지 마세요~']]
  if (/TMI/.test(r)) return ['이번엔 우리끼리 TMI! 서로 얼마나 알고 있는지 볼게요.', ['생일, 성씨… 평소에 관심 있으셨던 분들 유리합니다!', '모르면 찍으세요. 그것도 실력입니다!']]
  if (/단톡/.test(r)) return ['우리 단톡방 대화 기록을 분석해서 낸 문제예요! 평소에 단톡방 얼마나 열심히 보셨는지 볼게요!', ['읽씹만 하신 분들, 오늘 들킵니다~', '정답 맞히면 단톡방 정독 인증!']]
  if (/사진/.test(r)) return ['사진이 점점 선명해지는데, 먼저 알아보는 분이 점수 왕창 가져갑니다!', ['안경 쓰신 분들, 오늘 안경값 하실 차례입니다!', '보기가 다 비슷하게 생겼어요. 끝까지 보고 누르셔도 돼요.']]
  if (/부서|회사/.test(r)) return ['이번 문제는 우리끼리만 아는 문제입니다! 메일 자주 주고받으신 분들이 유리해요.', ['틀리신 분은 내일 메일 주소 다시 확인하기~', '출제자는 이 문제 참여 금지입니다. 농담이에요!']]
  if (/리더/.test(r)) return ['이번엔 우리 리더님 이야기예요! 직접 여쭤본 답으로 냈습니다. 평소에 얼마나 관심 있으셨는지 볼게요!', ['리더님은 정답 아셔도 표정 관리 부탁드려요!', '틀리신 분은 이따 직접 여쭤보세요~']]
  if (/머리|두뇌/.test(r)) return ['이번엔 머리 좀 쓰셔야 합니다! 함정이 숨어 있으니까 문제를 끝까지 잘 읽어 보세요!', ['술 드신 분들, 지금이 고비입니다!', '남들 화면 훔쳐보시면 오히려 손해예요~']]
  if (/그때|트렌드|요즘/.test(r)) return ['이번엔 요즘 유행이랑 그때 그 시절을 오가는 문제예요! 막내도 부장님도 한 문제씩은 자신 있으실 거예요.', ['요즘 말은 막내한테, 옛날 예능은 선배님한테 눈빛으로만 물어보세요~', '세대 차이 확인하는 시간입니다!']]
  if (/노래|가요/.test(r) || first?.music) return ['행사장 스피커로 노래가 나가요! 다들 귀 기울여 주세요.', ['따라 부르셔도 됩니다. 대신 정답은 몰래 누르세요!', '노래방 18번이신 분들, 오늘 실력 보여 주세요.']]
  const c = cornerInfo({ round: r, type: first?.type, photo: !!first?.reveal })
  return ['이번 코너도 빨리 맞힐수록 높은 점수를 획득해요!', ['고민은 짧게, 누르는 건 빠르게 해 주세요!']]
}

export function buildScript(questions = []) {
  const steps = []
  steps.push({ key: 'open', title: '오프닝 · 입장', time: '5분',
    say: '안녕하세요! 오늘 진행을 맡은 ○○입니다. 다들 폰 꺼내 주세요! 화면 QR 찍고 닉네임만 쓰면 끝! 밝기 올리고, 무음은 꼭 풀어 주세요. TOP 5 안에 드시면 상품 있습니다!',
    sense: ['닉네임은 센스 있게! 본명 쓰시면 틀릴 때마다 다 같이 웃습니다~', '오늘만큼은 나이·직급 다 떼고 한판 붙습니다!', '늦게 오신 분도 화면 오른쪽 아래 QR 찍으면 바로 들어올 수 있어요.'] })
  const practice = questions.filter((q) => q.practice)
  if (practice.length) steps.push({ key: 'practice', title: `연습 문제 ${practice.length}개`, time: '3분',
    say: '본게임 전에 연습부터 해 볼게요! 점수가 없으니까 편하게 눌러 보세요. 빨리 맞힐수록 높은 점수를 획득해요.',
    sense: ['연습인데 벌써 손이 떨리시는 분 계시네요~', '연습 때 1등 하시면 본게임 때 견제 들어옵니다!'] })
  if (practice.length) steps.push({ key: 'start', title: '본게임 시작', time: '',
    say: '연습은 여기까지예요! 다들 감 잡으셨죠? 지금부터는 점수가 진짜로 쌓입니다. 모두 0점에서 출발해요! 3문제 연속으로 맞히면 보너스, 중간에 점수 2배 문제도 있어요!',
    sense: ['점수 2배 문제에서 한 번에 뒤집힐 수 있어요!'] })

  // 코너: 연습·베팅을 뺀 문제를 라운드 이름이 같은 덩어리로 묶는다
  const main = questions.filter((q) => !q.practice && !q.is_bet)
  const half = main.length >= 6 ? main[Math.floor(main.length / 2) - 1]?.idx : null
  let cur = null
  main.forEach((q) => {
    if (!cur || cur.round !== q.round) { cur = { round: q.round, items: [] }; steps.push({ key: `c${q.idx}`, corner: cur, from: q.idx }) }
    cur.items.push(q)
    if (q.idx === half) steps.push({ key: 'mid', title: '⏱️ 중간 순위 발표', time: '1분', after: q.idx,
      say: '벌써 절반 왔습니다! 중간 순위를 발표할게요. 3등… 2등… 그리고 지금 1등은…! 아직 남은 문제가 많으니까 충분히 뒤집힐 수 있어요!',
      sense: ['1등 하신 분, 지금부터 견제 들어갑니다~', '하위권 분들, 아직 점수 2배 문제 남았습니다. 지금부터가 진짜입니다!'] })
  })
  steps.forEach((s) => {
    if (!s.corner) return
    const [say, sense] = cornerLines(s.corner.round, s.corner.items[0])
    const n = s.corner.items.length, until = s.corner.items[n - 1].idx
    Object.assign(s, { title: `${cornerInfo({ round: s.corner.round, type: s.corner.items[0].type, music: !!s.corner.items[0].media, photo: !!s.corner.items[0].reveal })?.emoji ?? '🎯'} ${s.corner.round} · ${n}문제`, time: `${Math.max(1, Math.round(n * 1.2))}분`, say, sense, until })
  })
  const bet = questions.find((q) => q.is_bet)
  if (bet) steps.push({ key: 'bet', title: '🔥 올인 베팅 · 마지막 문제', time: '3분', idx: bet.idx,
    say: '드디어 마지막 문제예요! 그 전에 베팅 시간입니다. 안 걸기, 반만 걸기, 올인 중에 고르세요. 맞히면 건 점수만큼 더 받고, 틀리면 건 점수만큼 잃습니다!',
    sense: ['하위권은 올인 한 방이면 역전 가능합니다!', '1등 하신 분, 지킬까요? 걸까요? 인생은 한 방입니다~'] })
  steps.push({ key: 'awards', title: '🏆 퀴즈 시상', time: '7분',
    say: '오늘의 퀴즈왕을 발표하겠습니다! 아래 순위부터 한 분씩 이름이 열립니다. 1등은 마지막에 두구두구 하고 공개할게요!',
    sense: ['수상자분들께 큰 박수 부탁드립니다!', '사진 찍으실 분들 지금 폰 드세요!'] })
  steps.push({ key: 'prize', title: '🎁 랜덤 경품 추첨', time: '10분',
    say: '이제 진짜 하이라이트, 랜덤 경품 추첨입니다! 퀴즈 성적과 상관없이 입장하신 모든 분이 대상이에요. 퀴즈 수상자분들은 빠집니다. 화면을 잘 봐 주세요!',
    sense: ['선물은 끝나고 진행자에게 받아 가세요!', '당첨되신 분은 큰 소리로 "저요!" 해 주세요~'] })
  steps.push({ key: 'end', title: '👏 마무리', time: '2분',
    say: '오늘 함께해 주셔서 감사합니다! 마지막으로 다 같이 박수 한번 부탁드립니다!',
    sense: ['오늘 1등에게 소감 한마디 듣고 마무리할게요!', '다음 판에서 복수전 하실 분들, 또 만나요~'] })
  return steps
}

// 지금 화면 상태로 대본에서 현재 단계를 찾는다
function currentKey(view, steps) {
  const ph = view.phase, qi = view.qi, q = view.question
  if (ph === 'lobby') return 'open'
  if (ph === 'final') return 'awards'
  if (ph === 'prize' || ph === 'draw') return 'prize'
  if (ph === 'end') return 'end'
  if (ph === 'bet' || q?.is_bet) return 'bet'
  if (ph === 'answer' && view.practice_done) return 'start'
  if (q?.practice) return 'practice'
  if (ph === 'answer' && view.mid_rank) return 'mid'
  // 정답 공개 뒤 다음이 새 코너면, 그 코너 소개 대사를 미리 띄운다
  if (ph === 'answer' && view.next_corner) return steps.find((s) => s.corner && s.from === qi + 1)?.key ?? null
  return steps.find((s) => s.corner && qi >= s.from && qi <= s.until)?.key ?? null
}

// 지금 장면의 애드립: 문제를 푸는 중이면 연출·유형·제출 현황에 맞춰, 정답 공개 뒤면 정답률·함정·1등 변화에 맞춰 고른다.
// 그 외 단계(입장·베팅·시상·추첨·마무리)는 식순 단계의 센스 멘트를 쓴다.
const REVEAL_LINES = {
  pixel: ['모자이크가 점점 걷히고 있어요! 누가 먼저 알아보실까요?', '벌써 알아보신 분 계신 것 같은데요? 손가락이 움찔하시네요~'],
  zoom: ['사진이 점점 멀어지고 있어요! 조금씩 전체 얼굴이 드러납니다~', '아직 얼굴 일부만 보이는데, 벌써 누르신 분이 계시네요!'],
  blur: ['흐릿하던 사진이 점점 선명해지고 있어요!', '실눈을 뜨고 보시면 더 잘 보입니다~'],
  silhouette: ['그림자만 보이다가 점점 원래 색이 돌아와요!', '윤곽만 보고 맞히시면 진짜 고수입니다!'],
}
// 문제별로 써 둔 애드립(adlib.q / adlib.a)을 먼저, 그 뒤에 상황 애드립(제출률·정답률·1등 등)을 붙인다
export function sceneAdlib(view, questions, opt = {}) {
  const base = baseAdlib(view, questions, opt)
  const q = view.question
  const own = (q && (questions ?? []).find((x) => x.idx === q.idx)?.adlib) || {}
  const mine = (view.phase === 'q' ? own.q : view.phase === 'answer' ? own.a : null) ?? []
  if (!mine.length) return base
  return [...mine, ...base.filter((t) => !mine.includes(t))].slice(0, mine.length + 2)
}
function baseAdlib(view, questions, { correct = null, trapHit = null } = {}) {
  const q = view.question, ph = view.phase
  const out = []
  if (ph === 'q' && q) {
    const mode = String(q.reveal ?? '').split('@')[0]
    const rate = view.players ? view.submitted / view.players : 0
    if (q.x2) out.push('점수 2배 문제예요! 여기서 순위가 크게 바뀔 수 있어요.')
    if (q.is_bet) out.push('올인하신 분들, 지금 심장이 제일 빨리 뛰고 계실 거예요!')
    if (REVEAL_LINES[mode]) out.push(...REVEAL_LINES[mode])
    else if (q.music) out.push('노래 시작하자마자 누르신 분, 진짜 노래방 고수시네요!', '따라 부르셔도 됩니다. 대신 정답은 몰래 누르세요!')
    else if (q.type === 'survey') out.push('내 취향 말고, 남들이 뭘 고를지 생각해 보세요!', '옆 사람 눈치 보셔도 괜찮아요~')
    else if (q.type === 'minority') out.push('남들이 안 고를 답을 골라야 이겨요. 너무 뻔한 답은 피하세요!', '여기서 다들 머리 굴리는 소리가 들리네요~')
    else if (q.practice) out.push('연습이니까 틀려도 괜찮아요. 편하게 눌러 보세요!')
    else out.push('고민은 짧게, 누르는 건 빠르게 해 주세요!')
    out.push(rate >= 0.7 ? '벌써 거의 다 내셨네요! 아직 안 내신 분, 서둘러 주세요!' : rate > 0 ? '벌써 누르신 분들, 자신감이 대단하시네요!' : '아직 아무도 안 누르셨어요. 첫 번째 주인공은 누구일까요?')
    return out.slice(0, 3)
  }
  if (ph === 'answer' && q) {
    if (q.practice) return view.practice_done ? ['이제 진짜 점수가 들어가니까 다들 손 풀어 두세요!', '연습 때 1등 하신 분, 본게임에서는 견제 들어갑니다~'] : ['연습인데도 벌써 손이 빠르시네요!', '본게임에서도 이 속도면 점수 왕창 받으세요!']
    if (q.type === 'poll') return ['다들 생각이 비슷하시네요!']
    const n = view.submitted ?? 0
    const top = view.ranking ?? []
    if (correct != null && n > 0) {
      const r = correct / n
      out.push(correct === 0 ? '이번 문제는 아무도 못 맞히셨어요! 출제자로서 살짝 뿌듯하네요~'
        : r >= 0.8 ? '거의 다 맞히셨네요! 이번 문제는 너무 쉬웠나 봐요.'
        : r <= 0.3 ? '정답자가 얼마 안 되네요! 맞히신 분들, 박수 한번 받으세요!'
        : '반반 갈렸네요! 맞히신 분들 축하드려요!')
    }
    if (trapHit) out.push(`'${trapHit.label}' 고르신 분들, 저도 처음엔 헷갈렸어요~`)
    if (q.x2) out.push('2배 문제 맞히신 분들, 점수가 확 뛰었어요! 순위표 꼭 확인해 보세요.')
    else if (q.is_bet) out.push('올인하신 분들, 결과 확인해 보세요! 희비가 엇갈리네요~')
    else if (top[0]) out.push(top[0].prev_rank != null && top[0].prev_rank !== 1 ? `${top[0].name}님이 1등으로 올라섰어요! 순위가 뒤집혔습니다!` : `${top[0].name}님, 1등 자리를 계속 지키고 계시네요! 견제 들어갑니다~`)
    if (view.next_corner) { const [, sense] = cornerLines(view.next_corner.round, { ...view.next_corner, reveal: view.next_corner.photo }); if (sense?.[0]) out.push(sense[0]) }
    return out.slice(0, 3)
  }
  const steps = buildScript(questions)
  const k = currentKey(view, steps)
  return steps.find((s) => s.key === k)?.sense ?? []
}

export default function HostScript({ view, questions }) {
  const steps = useMemo(() => buildScript(questions), [questions])
  const now = currentKey(view, steps)
  const [open, setOpen] = useState(() => { try { return localStorage.getItem('hq-script') !== '0' } catch { return true } })
  const [showSos, setShowSos] = useState(false)
  const [all, setAll] = useState(false)
  const box = useRef(null)
  useEffect(() => {
    const el = box.current?.querySelector('.hs-step.now')
    if (el && box.current) box.current.scrollTo({ top: el.offsetTop - box.current.offsetTop - 8, behavior: 'smooth' })
  }, [now, open])
  const toggle = () => { setOpen(!open); try { localStorage.setItem('hq-script', open ? '0' : '1') } catch { /* noop */ } }
  return <aside className="host-script">
    <button className="hs-head" onClick={toggle}><ScrollText size={18} /><b>진행 대본</b><small>전체 식순 · 돌발 상황 멘트</small><ChevronDown size={18} className={open ? 'up' : ''} /></button>
    {open && <>
      <div className={`hs-list ${all ? 'all' : ''}`} ref={box}>
        {steps.map((s, i) => <div key={s.key} className={`hs-step ${s.key === now ? 'now' : ''}`}>
          <div className="hs-title"><span className="num">{i + 1}</span><b>{s.title}</b>{s.time && <em>{s.time}</em>}{s.key === now && <i>지금</i>}</div>
        </div>)}
      </div>
      <button className="hs-sos-btn hs-all-btn" onClick={() => setAll(!all)}>📋 전체 식순 {all ? '접기' : `보기 (${steps.length}단계)`}</button>
      <button className="hs-sos-btn" onClick={() => setShowSos(!showSos)}>🚨 돌발 상황 멘트 {showSos ? '접기' : '보기'}</button>
      {showSos && <ul className="hs-sos">
        <li><b>폰이 튕겼다는 분</b> “같은 닉네임으로 다시 들어오시면 점수 그대로 이어서 할 수 있어요!”</li>
        <li><b>늦게 온 분</b> “화면 오른쪽 아래 QR 찍으시면 지금 바로 참여돼요!”</li>
        <li><b>화면이 멈췄을 때</b> “잠시만요, 인터넷이 한잔했나 봐요~ 금방 돌아옵니다!”</li>
        <li><b>노래가 안 나올 때</b> “무음 모드 풀고 볼륨 끝까지! 그래도 안 나오면 화면을 한 번 톡 눌러 주세요.”</li>
        <li><b>정답 이의 제기</b> “이의 제기는 경품 추첨 끝나고 받겠습니다~” (진짜 오류면 진행 화면에서 정답 추가 인정)</li>
        <li><b>분위기 처질 때</b> “지금 1등과 꼴찌 차이 얼마 안 납니다! 다음 문제 3배 집중!”</li>
      </ul>}
    </>}
  </aside>
}
