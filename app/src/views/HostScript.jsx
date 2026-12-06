import { useEffect, useMemo, useRef, useState } from 'react'
import { ChevronDown, ScrollText } from 'lucide-react'
import { cornerInfo } from '../lib/ui'

// 진행 대본: 식순 전체를 한눈에. 지금 단계는 강조하고 자동으로 그 자리로 스크롤한다.
// 문제 세트(코너 순서)를 읽어 코너별 대사를 만들고, 절반 지점엔 중간 순위 대사를 끼운다.

// 코너 이름으로 고르는 대사(진행 멘트 + 센스 멘트)
export function cornerLines(round, first) {
  const r = round ?? ''
  if (/몸풀기/.test(r)) return ['가볍게 몸부터 풀고 가겠습니다! 첫 문제는 다 같이 박수 칠 준비 하시고요.', ['틀려도 괜찮아요, 몸풀기니까요. 대신 점수는 진짜로 들어갑니다~', '빨리 맞힐수록 높은 점수를 획득해요. 고민은 짧게!']]
  if (/사진/.test(r)) return ['사진이 점점 선명해지는데, 먼저 알아보는 분이 점수 왕창 가져갑니다!', ['안경 쓰신 분들, 오늘 안경값 하실 차례입니다!', '보기가 다 비슷하게 생겼어요. 끝까지 보고 누르셔도 돼요.']]
  if (/부서|회사/.test(r)) return ['이번 문제는 우리끼리만 아는 문제입니다! 메일 자주 주고받으신 분들이 유리해요.', ['틀리신 분은 내일 메일 주소 다시 확인하기~', '그룹장님은 이 문제 참여 금지입니다. 농담이에요!']]
  if (/머리|두뇌/.test(r)) return ['이번엔 머리 좀 쓰셔야 합니다! 소수결은 남들이 안 고를 답을 골라야 이기고, 추리 문제는 함정을 조심하세요!', ['술 드신 분들, 지금이 고비입니다!', '남들 화면 훔쳐보시면 오히려 손해예요~']]
  if (/그때|트렌드|요즘/.test(r)) return ['이번엔 요즘 유행이랑 그때 그 시절을 오가는 문제예요! 막내도 부장님도 한 문제씩은 자신 있으실 거예요.', ['요즘 말은 막내한테, 옛날 예능은 선배님한테 눈빛으로만 물어보세요~', '세대 차이 확인하는 시간입니다!']]
  if (/노래|가요/.test(r) || first?.music) return ['폰 소리 끝까지 올려 주세요! 문제가 열리면 바로 노래가 나와요.', ['따라 부르셔도 됩니다. 대신 정답은 몰래 누르세요!', '노래방 18번이신 분들, 오늘 실력 보여 주세요.']]
  const c = cornerInfo({ round: r, type: first?.type, photo: !!first?.reveal })
  return ['이번 코너도 빨리 맞힐수록 높은 점수를 획득해요!', ['고민은 짧게, 누르는 건 빠르게 해 주세요!']]
}

export function buildScript(questions = []) {
  const steps = []
  steps.push({ key: 'open', title: '오프닝 · 입장', time: '5분',
    say: '안녕하세요! 오늘 송년회 진행을 맡은 ○○입니다. 한 해 동안 정말 고생 많으셨습니다! 잔은 잠깐 내려놓으시고 폰 꺼내 주세요. 화면 QR 찍고 닉네임만 쓰면 끝! 밝기 올리고, 무음은 꼭 풀어 주세요. TOP 5 안에 드시면 상품 있습니다!',
    sense: ['닉네임은 센스 있게! 본명 쓰시면 틀릴 때마다 다 같이 웃습니다~', '오늘만큼은 직급 떼고 한판 붙습니다. 그룹장님도 예외 없어요!', '늦게 오신 분도 화면 오른쪽 아래 QR 찍으면 바로 들어올 수 있어요.'] })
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
    say: '오늘의 퀴즈왕을 발표하겠습니다! 아래 순위부터 한 분씩 이름이 열립니다. 1등은 마지막에 두구두구 하고 공개할게요! 수상자분들은 앞으로 나와 주세요!',
    sense: ['수상 소감은 10초 이내로 부탁드립니다~', '사진 찍으실 분들 지금 폰 드세요!'] })
  steps.push({ key: 'prize', title: '🎁 랜덤 경품 추첨', time: '10분',
    say: '이제 진짜 하이라이트, 랜덤 경품 추첨입니다! 퀴즈 성적과 상관없이 입장하신 모든 분이 대상이에요. 퀴즈 수상자분들은 빠집니다. 화면을 잘 봐 주세요!',
    sense: ['자리 비우신 분은 바로 다시 뽑습니다. 화장실은 잠시 참아 주세요!', '당첨되신 분은 큰 소리로 "저요!" 해 주세요~'] })
  steps.push({ key: 'end', title: '👏 마무리', time: '2분',
    say: '오늘 함께해 주셔서 감사합니다! 올 한 해 정말 고생 많으셨고, 내년에도 우리 팀 잘해 봅시다! 마지막으로 다 같이 박수 한번 부탁드립니다!',
    sense: ['건배사: "올해도 수고했다!" 하면 "내년엔 더 잘하자!"', '그룹장님 한 말씀 듣고 마무리할게요.'] })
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

// 지금 단계의 애드립(센스 멘트): 진행자 🎤 카드 안에 같이 보여 준다
export function nowSense(view, questions) {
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
