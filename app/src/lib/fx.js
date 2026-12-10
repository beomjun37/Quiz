// 효과음·진동. 소리 파일 없이 Web Audio 로 바로 합성한다(로딩·저작권 걱정 없음).
// 브라우저는 사용자가 한 번 누른 뒤에야 소리를 허락하므로 첫 터치(또는 '효과음 켜기')에서 unlock 한다.
// 데모 페이지(#/demo) 안의 화면은 부모 페이지의 오디오를 빌려 쓴다(부모에서 '소리 켜기'를 누르면 같이 난다).
import { useEffect as useEffectR, useState as useStateR } from 'react'
import { DEMO } from './demo'

const SKEY = 'hq-sfx'
const isDemoFrame = DEMO && window.parent !== window
const demoPhone = DEMO && !location.hash.startsWith('#/screen') && !location.hash.startsWith('#/race/screen')   // 레이스 데모의 빔도 소리를 낸다
function host() {
  try { if (isDemoFrame && window.parent.__hqAudio) return window.parent } catch { /* 다른 출처 */ }
  return window
}
function audio() { const h = host(); return h.__hqAudio ?? null }
let localOn = (() => { try { return localStorage.getItem(SKEY) !== 'off' } catch { return true } })()

export function unlockAudio() {
  if (isDemoFrame) return
  try {
    window.__hqAudio ??= { ctx: new (window.AudioContext || window.webkitAudioContext)(), on: true }
    const { ctx } = window.__hqAudio
    if (ctx.state === 'suspended') ctx.resume()
  } catch { /* 지원 안 하는 브라우저 */ }
}
export const audioReady = () => audio()?.ctx?.state === 'running'
export const sfxOn = () => localOn
export function setSfxOn(v) { localOn = v; try { localStorage.setItem(SKEY, v ? 'on' : 'off') } catch { /* noop */ } try { dispatchEvent(new Event('hq-sfx')) } catch { /* noop */ } }
// 음소거 버튼이 효과음과 노래를 같이 끄도록, 노래 재생 쪽에서 구독한다
export function useSfxOn() {
  const [on, setOn] = useStateR(localOn)
  useEffectR(() => { const f = () => setOn(localOn); addEventListener('hq-sfx', f); return () => removeEventListener('hq-sfx', f) }, [])
  return on
}

function C() {
  if (demoPhone) return null                 // 데모의 폰 화면은 조용히(빔 소리만)
  const a = audio()
  if (!a?.ctx || a.on === false || (!isDemoFrame && !localOn)) return null
  return a.ctx
}
function out(ctx) {
  const a = audio()
  if (!a.master) { a.master = ctx.createGain(); a.master.gain.value = 0.9; a.master.connect(ctx.destination) }
  return a.master
}
function tone(freq, start, dur, type = 'sine', gain = 0.18, { to = null, filter = null } = {}) {
  const ctx = C(); if (!ctx) return
  const t = ctx.currentTime + start
  const o = ctx.createOscillator(), g = ctx.createGain()
  o.type = type; o.frequency.setValueAtTime(freq, t)
  if (to) o.frequency.exponentialRampToValueAtTime(to, t + dur)
  g.gain.setValueAtTime(0.0001, t)
  g.gain.exponentialRampToValueAtTime(gain, t + 0.012)
  g.gain.exponentialRampToValueAtTime(0.0001, t + dur)
  let node = o
  if (filter) { const f = ctx.createBiquadFilter(); f.type = 'lowpass'; f.frequency.value = filter; o.connect(f); node = f }
  node.connect(g).connect(out(ctx))
  o.start(t); o.stop(t + dur + 0.05)
}
function noiseBuf(ctx) {
  const a = audio()
  if (!a.noise) {
    const b = ctx.createBuffer(1, ctx.sampleRate * 2, ctx.sampleRate), d = b.getChannelData(0)
    for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1
    a.noise = b
  }
  return a.noise
}
function noise(start, dur, gain = 0.2, { type = 'bandpass', freq = 2000, to = null, q = 1, attack = 0.005 } = {}) {
  const ctx = C(); if (!ctx) return
  const t = ctx.currentTime + start
  const s = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain()
  s.buffer = noiseBuf(ctx); f.type = type; f.Q.value = q
  f.frequency.setValueAtTime(freq, t); if (to) f.frequency.exponentialRampToValueAtTime(to, t + dur)
  g.gain.setValueAtTime(0.0001, t)
  g.gain.exponentialRampToValueAtTime(gain, t + attack)
  g.gain.exponentialRampToValueAtTime(0.0001, t + dur)
  s.connect(f).connect(g).connect(out(ctx))
  s.start(t, Math.random() * 1.5); s.stop(t + dur + 0.05)
}
const vibrate = (p) => { try { navigator.vibrate?.(p) } catch { /* iOS 미지원 */ } }

export const fx = {
  // ── 폰(개인) 피드백 ──
  correct() { tone(660, 0, 0.15); tone(880, 0.12, 0.25); vibrate(60) },
  wrong() { tone(196, 0, 0.35, 'triangle', 0.22); vibrate([80, 60, 80]) },
  tick() { tone(1200, 0, 0.05, 'square', 0.05) },
  fanfare() { [523, 659, 784, 1047].forEach((f, i) => tone(f, i * 0.12, 0.3)); vibrate([60, 40, 60, 40, 200]) },

  // ── 빔(공용 스피커) 효과음 ──
  join() { tone(880, 0, 0.09, 'sine', 0.07, { to: 1320 }) },                         // 입장: 뿅
  open() { noise(0, 0.4, 0.12, { freq: 400, to: 3500, q: 0.8 }); tone(1047, 0.28, 0.5, 'triangle', 0.12); tone(1568, 0.36, 0.6, 'sine', 0.08) },   // 문제 시작: 휙 + 띵
  // 남은 시간: 처음부터 1초마다 작은 째깍(똑·딱 번갈아), 마지막 5초는 '삐빅' 경고음(크지 않게)
  tickTock(alt = false) { tone(alt ? 1500 : 1150, 0, 0.035, 'sine', 0.045); noise(0, 0.02, 0.025, { type: 'highpass', freq: 6000 }) },
  urgent(last = false) { const f = last ? 1046 : 880; tone(f, 0, 0.08, 'square', 0.045, { filter: 2600 }); tone(f, 0.13, 0.08, 'square', 0.045, { filter: 2600 }) },
  clock(last = false) { tone(last ? 1600 : 1300, 0, 0.06, 'square', 0.07, { filter: 4000 }); noise(0, 0.03, 0.05, { type: 'highpass', freq: 5000 }) },
  timeUp() { [220, 233].forEach((f) => tone(f, 0, 0.9, 'sawtooth', 0.1, { filter: 900 })); noise(0, 0.5, 0.06, { freq: 300, q: 0.7 }) },   // 땡
  tada() { [523, 659, 784].forEach((f) => tone(f, 0, 0.18, 'triangle', 0.12)); [523, 659, 784, 1047].forEach((f) => tone(f, 0.2, 0.9, 'triangle', 0.1)); fx.crash(0.2, 0.08) },
  swoosh(start = 0) { noise(start, 0.35, 0.12, { freq: 2500, to: 350, q: 1.2 }) },
  crash(start = 0, gain = 0.12) { noise(start, 1.4, gain, { type: 'highpass', freq: 5000, attack: 0.003 }) },
  pop(start = 0) { tone(500, start, 0.12, 'sine', 0.16, { to: 1400 }); noise(start, 0.04, 0.08, { freq: 3000 }) },
  ding(start = 0) { tone(1319, start, 0.6, 'sine', 0.12); tone(1976, start + 0.02, 0.5, 'sine', 0.06) },
  // 순위 발표: 아래에서부터 한 줄씩 '톡톡' 올라가는 소리
  rankPops(n = 5, start = 0) { for (let i = 0; i < n; i++) tone(520 + i * 120, start + i * 0.09, 0.1, 'sine', 0.1, { to: 900 + i * 160 }) },
  // 누적 점수가 올라가는 동안 '따라라락' 카운트 → 끝에 띵
  countUp(start = 0, dur = 1.4) {
    for (let t = 0; t < dur; t += 0.045) { const k = t / dur; tone(700 + 900 * k, start + t, 0.03, 'square', 0.03 * (1 - k * 0.4), { filter: 3500 }) }
    fx.ding(start + dur)
  },
  heartbeat() { [0, 0.22, 0.9, 1.12].forEach((s, i) => tone(i % 2 ? 50 : 62, s, 0.18, 'sine', 0.5)) },
  drumroll(dur = 2.5, start = 0) {                                                    // 두구두구 → 심벌
    for (let s = 0; s < dur; s += 0.045) noise(start + s, 0.05, 0.03 + 0.12 * (s / dur), { freq: 2200, q: 0.9, attack: 0.002 })
    fx.crash(start + dur, 0.14); tone(98, start + dur, 0.5, 'sine', 0.4)
  },
  // 로또 추첨기: 바람에 날리는 플라스틱 공들이 서로 '딱딱' 부딪히는 소리 + 송풍기 바람
  rattle(dur = 3) {
    noise(0, dur + 0.3, 0.05, { type: 'lowpass', freq: 700, q: 0.5, attack: 0.25 })          // 송풍기
    let s = 0
    while (s < dur) {
      const f = 1800 + Math.random() * 2600, g = 0.05 + Math.random() * 0.09
      tone(f, s, 0.018 + Math.random() * 0.02, 'triangle', g)                                 // 공끼리 딱
      if (Math.random() < 0.5) noise(s, 0.015, g * 0.6, { freq: f * 1.4, q: 6, attack: 0.001 })
      s += 0.018 + Math.random() * 0.045
    }
  },
  // 공 하나가 관을 타고 '또르르르' 굴러 나와 '딱' 멈추고 '띵'
  ballOut(start = 0) {
    const n = 9
    for (let i = 0; i < n; i++) { const t = start + 0.55 * (1 - Math.pow(1 - i / n, 1.6)); tone(2400 - i * 90, t, 0.02, 'triangle', 0.07 + i * 0.006) }
    tone(1500, start + 0.6, 0.05, 'triangle', 0.16); noise(start + 0.6, 0.03, 0.08, { freq: 2500, q: 3 })
    fx.ding(start + 0.68)
  },
  // 박수: 실제 손뼉처럼 '짝' 하는 울림(공명 대역 잡음, 아주 짧은 감쇠)을 50명분 제각각 치게 만들고
  // 방 울림(리버브)을 얹어 객석 박수처럼 들리게 한다. 소리 조각은 처음 한 번만 만든다.
  applause(dur = 4, start = 0, level = 1) {
    const ctx = C(); if (!ctx) return
    const a = audio()
    if (!a.clap2) {
      const sr = ctx.sampleRate, len = Math.floor(sr * 7), b = ctx.createBuffer(2, len, sr)
      for (let ch = 0; ch < 2; ch++) {
        const d = b.getChannelData(ch)
        for (let p = 0; p < 50; p++) {
          // 사람마다 손 모양(울림 높이)·세기·박자가 다르다
          const f0 = 900 + Math.random() * 1700, Q = 1.2 + Math.random() * 1.6
          const amp = 0.3 + Math.random() * 0.7, rate = 2.6 + Math.random() * 2.4, pan = ch === 0 ? Math.random() : 1 - Math.random()
          const w = 2 * Math.PI * f0 / sr, al = Math.sin(w) / (2 * Q), a0 = 1 + al
          const b0 = al / a0, b2 = -al / a0, a1 = -2 * Math.cos(w) / a0, a2 = (1 - al) / a0
          for (let t = Math.random() * 0.5; t < 6.9; t += (1 / rate) * (0.8 + Math.random() * 0.4)) {
            const i0 = Math.floor(t * sr), tau = sr * (0.005 + Math.random() * 0.008), L = Math.floor(tau * 7)
            const g = amp * (0.6 + Math.random() * 0.4) * (0.5 + pan)
            let x1 = 0, x2 = 0, y1 = 0, y2 = 0
            for (let i = 0; i < L && i0 + i < len; i++) {
              const env = i < 24 ? i / 24 : Math.exp(-(i - 24) / tau)
              const x = (Math.random() * 2 - 1) * env
              const y = b0 * x + b2 * x2 - a1 * y1 - a2 * y2
              x2 = x1; x1 = x; y2 = y1; y1 = y
              d[i0 + i] += y * g * 3
            }
          }
        }
        let peak = 0; for (let i = 0; i < len; i++) peak = Math.max(peak, Math.abs(d[i]))
        for (let i = 0; i < len; i++) d[i] /= peak * 1.05
      }
      a.clap2 = b
      // 방 울림: 1.3초 동안 사라지는 잡음 응답
      const rl = Math.floor(sr * 1.3), ir = ctx.createBuffer(2, rl, sr)
      for (let ch = 0; ch < 2; ch++) { const d = ir.getChannelData(ch); for (let i = 0; i < rl; i++) d[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / rl, 3.2) }
      a.room = ir
    }
    const t = ctx.currentTime + start, D = Math.min(dur, 6.8)
    const src = ctx.createBufferSource(), g = ctx.createGain(), dry = ctx.createGain(), wet = ctx.createGain(), rv = ctx.createConvolver()
    src.buffer = a.clap2; rv.buffer = a.room
    dry.gain.value = 0.85; wet.gain.value = 0.22
    g.gain.setValueAtTime(0.0001, t)
    g.gain.exponentialRampToValueAtTime(0.55 * level, t + 0.3)
    g.gain.setValueAtTime(0.55 * level, t + D * 0.6)
    g.gain.exponentialRampToValueAtTime(0.0001, t + D)
    src.connect(g); g.connect(dry).connect(out(ctx)); g.connect(rv).connect(wet).connect(out(ctx))
    src.start(t, 0); src.stop(t + D + 0.05)
  },
  // 1등 직전 웅장한 두구두구: 스네어 연타가 점점 커지고 낮은 북(팀파니)이 깔리다가 '쾅' + 심벌
  epicRoll(dur = 4, start = 0) {
    for (let s = 0; s < dur; s += 0.035) { const k = s / dur; noise(start + s, 0.045, 0.04 + 0.2 * k * k, { freq: 1800 + 800 * k, q: 0.8, attack: 0.002 }) }
    for (let s = 0; s < dur; s += 0.5) { const k = s / dur; tone(55 + 20 * k, start + s, 0.45, 'sine', 0.25 + 0.3 * k) }
    for (let s = 0; s < dur; s += 1.5) noise(start + s, Math.min(1.6, dur - s), 0.03 + 0.08 * (s / dur), { type: 'lowpass', freq: 220, q: 0.6, attack: 0.3 })
  },
  // 1등 공개: 쾅(낮은 북) + 큰 심벌 + 금관 팡파르 + 큰 박수
  boom(start = 0) {
    tone(49, start, 1.2, 'sine', 0.7, { to: 38 }); tone(98, start, 0.6, 'triangle', 0.35)
    noise(start, 0.5, 0.25, { type: 'lowpass', freq: 400, q: 0.7, attack: 0.002 })
    fx.crash(start, 0.22); fx.crash(start + 0.05, 0.12)
  },
  bigFanfare(start = 0) {                                                             // 1등·당첨: 금관 팡파르 + 심벌 + 박수
    const n = [[392, 0, 0.16], [523, 0.16, 0.16], [659, 0.32, 0.16], [784, 0.48, 0.9]]
    n.forEach(([f, s, d]) => { tone(f, start + s, d, 'sawtooth', 0.09, { filter: 2400 }); tone(f / 2, start + s, d, 'square', 0.04, { filter: 1200 }) })
    fx.crash(start + 0.48, 0.14); fx.applause(5.5, start + 0.5, 1.2)
  },
}
