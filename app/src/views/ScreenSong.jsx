import { useEffect, useRef, useState } from 'react'
import { Volume2, VolumeX } from 'lucide-react'
import { rk, rpc } from '../lib/supabase'
import { parseYouTube } from '../lib/ui'
import { loadYT } from '../lib/ytplayer'
import { unlockAudio, useSfxOn, setSfxOn } from '../lib/fx'
import { useSignal } from '../lib/useView'

const KEY = rk('hq-screen-pin')
const PLAY_SEC = 20   // 문제가 열리면 시작 지점부터 20초

/**
 * 빔(노트북)에서 노래 틀기.
 * - 처음 한 번 '빔에서 노래 틀기'를 누르고 진행자 PIN 입력(이 클릭이 브라우저의 소리 재생 허락이 된다)
 * - 다음 문제가 노래면 소리 끈 채 미리 틀어 광고를 넘기고 시작 지점에 멈춰 둔다
 * - 그 문제가 열리는 순간 소리를 켜고 시작 지점부터 재생 → 20초 뒤 또는 정답 공개 때 정지
 * - 진행자가 올린 음원 클립(WAV)도 같은 방식으로 재생
 */
export default function ScreenSong({ view }) {
  const [pin, setPin] = useState(() => { try { return sessionStorage.getItem(KEY) } catch { return null } })
  const [state, setState] = useState('')       // '' | 준비 중 | 준비 완료 | 재생 중
  const box = useRef(null), yt = useRef(null), ytId = useRef(null), clip = useRef(null), stopT = useRef(null), live = useRef(null), liveIdx = useRef(null)
  const target = useRef(null)                  // { idx, kind: 'yt'|'clip', id, start, data }
  const [toast, setToast] = useState(null)
  // 음소거(왼쪽 아래 '소리 켬/끔')는 노래도 같이 끈다
  const on = useSfxOn()
  useEffect(() => { if (clip.current) clip.current.muted = !on; try { if (stateRef.current === '재생 중') { if (on) yt.current?.unMute(); else yt.current?.mute() } } catch { /* noop */ } }, [on])
  // 소리 테스트: 진행자가 대기 화면에서 누르면 그 노래 앞부분 6초
  useSignal(async (kind, p) => {
    if (kind !== 'sound_test') return
    const say = (m, ms = 6000) => { setToast(m); setTimeout(() => setToast(null), ms) }
    if (!pin) return say("빔에서 노래가 나오려면 오른쪽 아래 '빔에서 노래 틀기'를 먼저 눌러 주세요", 8000)
    if (!on) return say('🔇 빔이 음소거 중이에요 · 왼쪽 아래 소리 버튼을 켜 주세요', 8000)
    const d = await rpc('hq_admin', { p_pin: pin, p_action: 'audio_get', p_arg: { idx: p.idx } }).catch(() => null)
    const src = d?.data ?? d
    if (!src) return say('테스트할 노래 음원을 못 불러왔어요')
    const a = new Audio(src); a.play().then(() => { say('🔊 소리 테스트 중이에요 · 노래가 들리나요?'); setTimeout(() => a.pause(), 6000) }).catch(() => say("소리를 낼 수 없어요. '빔에서 노래 틀기'를 다시 눌러 주세요", 8000))
  })

  async function enable() {
    const p = prompt('진행자 PIN을 입력하면 이 화면에서 노래가 나와요')
    if (!p) return
    const r = await rpc('hq_admin', { p_pin: p, p_action: 'check', p_arg: {} }).catch(() => null)
    if (!r?.ok) return alert('PIN이 맞지 않아요')
    try { sessionStorage.setItem(KEY, p) } catch { /* noop */ }
    new Audio().play().catch(() => {})       // 이 클릭으로 소리 재생 허락 받기
    unlockAudio(); setSfxOn(true)   // 효과음도 같이 켠다(버튼 하나로 빔 소리 준비 끝)
    setPin(p)
  }

  // 지금/다음 노래 문제 정보(정답이 드러나는 노래 링크는 진행자 PIN 으로만 받는다)
  useEffect(() => {
    if (!pin) return
    let dead = false
    ;(async () => {
      const cur = await rpc('hq_admin', { p_pin: pin, p_action: 'current', p_arg: {} }).catch(() => null)
      const clips = await rpc('hq_admin', { p_pin: pin, p_action: 'audio_list', p_arg: {} }).catch(() => [])
      if (dead || !cur) return
      const want = view.phase === 'q' ? cur.now : ['lobby', 'answer', 'bet'].includes(view.phase) ? cur.next : null
      if (!want) { target.current = null; return }
      const idx = want.idx
      if ((clips ?? []).includes(idx)) {
        if (target.current?.idx !== idx) {
          const d = await rpc('hq_admin', { p_pin: pin, p_action: 'audio_get', p_arg: { idx } }).catch(() => null)
          target.current = { idx, kind: 'clip', data: d?.data ?? d }
          clip.current = new Audio(target.current.data); setState('준비 완료')
        }
      } else {
        const y = parseYouTube(want.media)
        if (!y) { target.current = null; return }
        if (target.current?.idx !== idx || target.current?.id !== y.id) {
          target.current = { idx, kind: 'yt', id: y.id, start: y.start ?? 0 }
          await prepareYT()
        }
      }
      if (!dead && view.phase === 'q' && !view.song_wait && target.current?.idx === view.qi) play()   // 그사이 다음으로 넘어갔으면 틀지 않는다
    })()
    return () => { dead = true }
  }, [pin, view.phase, view.qi, view.song_wait]) // eslint-disable-line

  // 정답 공개 등으로 문제가 끝나면 정지
  // 올린 음원은 정답 공개 화면에서도 끝까지 이어서 튼다(후렴 떼창). 유튜브·다른 단계는 정지
  // 다음 문제로 넘어가거나(버튼을 빨리 눌러도) 다른 단계로 가면 앞 곡은 반드시 끈다
  useEffect(() => {
    const same = liveIdx.current === view.qi
    if (view.phase === 'q' && same) return
    if (view.phase === 'answer' && same && live.current && !live.current.paused) return
    stop()
  }, [view.phase, view.qi]) // eslint-disable-line

  async function prepareYT() {
    const t = target.current
    const YT = await loadYT()
    setState('준비 중')
    const onState = (e) => {
      // 광고가 끝나고 본 영상이 나오기 시작하면 시작 지점으로 옮겨 1.5초 뒤 멈춰 둔다(검은 화면 방지)
      if (e.data === 1 && stateRef.current === '준비 중') {
        stateRef.current = '정리'; e.target.seekTo(t.start, true)
        setTimeout(() => { if (stateRef.current !== '정리') return; e.target.pauseVideo(); e.target.seekTo(t.start, true); setState('준비 완료') }, 1500)
      }
    }
    if (yt.current && ytId.current !== t.id) { try { yt.current.destroy() } catch { /* noop */ } yt.current = null }
    if (!yt.current) {
      const el = document.createElement('div'); box.current.innerHTML = ''; box.current.appendChild(el)
      yt.current = await new Promise((resolve) => new YT.Player(el, { videoId: t.id, width: 240, height: 135,
        playerVars: { playsinline: 1, rel: 0, start: t.start }, events: { onReady: (e) => resolve(e.target), onStateChange: onState } }))
      ytId.current = t.id
    }
    stateRef.current = '준비 중'
    yt.current.mute(); yt.current.seekTo(t.start, true); yt.current.playVideo()
  }

  function play() {
    const t = target.current
    clearTimeout(stopT.current)
    if (live.current && live.current !== clip.current) live.current.pause()   // 앞 곡이 정답 공개 중에 아직 나오고 있으면 끈다
    live.current = null; liveIdx.current = t?.idx ?? null
    if (t?.kind === 'clip' && clip.current) { clip.current.muted = !on; clip.current.currentTime = 0; clip.current.play().catch(() => {}); live.current = clip.current }
    else if (t?.kind === 'yt' && yt.current) { stateRef.current = '재생 중'; if (on) yt.current.unMute(); yt.current.setVolume(100); yt.current.seekTo(t.start, true); yt.current.playVideo() }
    else return
    setState('재생 중')
    // 올린 음원은 그 길이만큼(후렴을 길게 자른 곡도 끝까지), 유튜브는 20초
    const d = t.kind === 'clip' && Number.isFinite(clip.current?.duration) ? clip.current.duration : PLAY_SEC
    stopT.current = setTimeout(stop, d * 1000 + 300)
  }
  function stop() {
    clearTimeout(stopT.current)
    try { yt.current?.pauseVideo() } catch { /* noop */ }
    clip.current?.pause(); live.current?.pause(); live.current = null; liveIdx.current = null
    if (stateRef.current === '재생 중') { stateRef.current = ''; setState(target.current ? '준비 완료' : '') }
  }
  const stateRef = useRef(state); if (state !== '재생 중' && state !== '준비 중') stateRef.current = stateRef.current === '정리' ? '정리' : state

  return <div className="screen-song">
    {toast && <div className="sound-test-toast">{toast}</div>}
    <div ref={box} className="ss-player" style={{ display: pin && target.current?.kind === 'yt' ? 'block' : 'none' }} />
    {pin
      ? <span className="ss-chip"><Volume2 size={16} />빔에서 노래 재생{state ? ` · ${state}` : ''}</span>
      : <button className={`ss-chip ${view.phase === 'lobby' ? 'big' : ''}`} onClick={enable}><VolumeX size={view.phase === 'lobby' ? 20 : 16} />{view.phase === 'lobby' ? '빔 소리 준비: 눌러서 노래·효과음 켜기' : '빔에서 노래 틀기'}</button>}
  </div>
}
