// 효과음·진동. 소리 파일 없이 Web Audio 로 바로 합성한다(로딩·저작권 걱정 없음).
// 브라우저는 사용자가 한 번 누른 뒤에야 소리를 허락하므로 첫 터치(또는 '효과음 켜기')에서 unlock 한다.
// 데모 페이지(#/demo) 안의 화면은 부모 페이지의 오디오를 빌려 쓴다(부모에서 '소리 켜기'를 누르면 같이 난다).
import { DEMO } from './demo'

const SKEY = 'hq-sfx'
const isDemoFrame = DEMO && window.parent !== window
const demoPhone = DEMO && !location.hash.startsWith('#/screen')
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
export function setSfxOn(v) { localOn = v; try { localStorage.setItem(SKEY, v ? 'on' : 'off') } catch { /* noop */ } }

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
  // 박수: 수십 명이 제각각 치는 손뼉을 미리 소리 조각으로 만들어 두고 틀어 준다(진짜 객석 느낌)
  applause(dur = 4, start = 0, level = 1) {
    const ctx = C(); if (!ctx) return
    const a = audio()
    if (!a.clap) {
      const sr = ctx.sampleRate, len = Math.floor(sr * 7), b = ctx.createBuffer(2, len, sr)
      for (let ch = 0; ch < 2; ch++) {
        const d = b.getChannelData(ch)
        for (let p = 0; p < 34; p++) {                       // 34명
          const rate = 3.2 + Math.random() * 2.2, amp = 0.35 + Math.random() * 0.65, decay = sr * (0.004 + Math.random() * 0.004)
          for (let t = Math.random() * 0.4; t < 7; t += (1 / rate) * (0.85 + Math.random() * 0.3)) {
            const i0 = Math.floor(t * sr), L = Math.floor(decay * 6)
            let lp = 0
            for (let i = 0; i < L && i0 + i < len; i++) { const x = (Math.random() * 2 - 1) * Math.exp(-i / decay) * amp; lp += 0.55 * (x - lp); d[i0 + i] += x - lp * 0.6 }
          }
        }
        let peak = 0; for (let i = 0; i < len; i++) peak = Math.max(peak, Math.abs(d[i]))
        for (let i = 0; i < len; i++) d[i] /= peak * 1.1
      }
      a.clap = b
    }
    const t = ctx.currentTime + start, D = Math.min(dur, 6.8)
    const src = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain()
    src.buffer = a.clap; f.type = 'peaking'; f.frequency.value = 1800; f.gain.value = 4
    g.gain.setValueAtTime(0.0001, t)
    g.gain.exponentialRampToValueAtTime(0.5 * level, t + 0.35)
    g.gain.setValueAtTime(0.5 * level, t + D * 0.55)
    g.gain.exponentialRampToValueAtTime(0.0001, t + D)
    src.connect(f).connect(g).connect(out(ctx))
    src.start(t, 0); src.stop(t + D + 0.05)
    // 환호 '와~': 낮게 깔리는 사람 소리 느낌(모음처럼 걸러 낸 잡음)
    noise(start + 0.1, D * 0.7, 0.05 * level, { freq: 650, q: 2.5, attack: 0.3 })
  },
  bigFanfare(start = 0) {                                                             // 1등·당첨: 금관 팡파르 + 심벌 + 박수
    const n = [[392, 0, 0.16], [523, 0.16, 0.16], [659, 0.32, 0.16], [784, 0.48, 0.9]]
    n.forEach(([f, s, d]) => { tone(f, start + s, d, 'sawtooth', 0.09, { filter: 2400 }); tone(f / 2, start + s, d, 'square', 0.04, { filter: 1200 }) })
    fx.crash(start + 0.48, 0.14); fx.applause(5.5, start + 0.5, 1.2)
  },
}
