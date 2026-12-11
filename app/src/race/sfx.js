// 그랑프리 효과음: 신호음·엔진·충돌. 소리 파일 없이 Web Audio 로 합성한다.
// 오디오 잠금 해제·음소거는 송년회 퀴즈와 같은 lib/fx 를 쓴다(같은 AudioContext 를 빌림).
import { fx, sfxOn } from '../lib/fx'
import { DEMO } from '../lib/demo'

const isFrame = DEMO && window.parent !== window
const demoPhone = DEMO && !location.hash.startsWith('#/race/screen')
function ctx() {
  if (demoPhone) return null
  let a = null
  try { a = (isFrame && window.parent.__hqAudio) || window.__hqAudio } catch { a = window.__hqAudio }
  if (!a?.ctx || a.on === false || (!isFrame && !sfxOn())) return null
  if (!a.rcOut) { a.rcOut = a.ctx.createGain(); a.rcOut.gain.value = 0.8; a.rcOut.connect(a.ctx.destination) }
  return a
}
function osc(type, f, t0, dur, gain, { to = null, lp = null } = {}) {
  const a = ctx(); if (!a) return
  const c = a.ctx, t = c.currentTime + t0
  const o = c.createOscillator(), g = c.createGain()
  o.type = type; o.frequency.setValueAtTime(f, t); if (to) o.frequency.exponentialRampToValueAtTime(to, t + dur)
  g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(gain, t + 0.01); g.gain.exponentialRampToValueAtTime(0.0001, t + dur)
  let n = o
  if (lp) { const f2 = c.createBiquadFilter(); f2.type = 'lowpass'; f2.frequency.value = lp; o.connect(f2); n = f2 }
  n.connect(g).connect(a.rcOut); o.start(t); o.stop(t + dur + 0.05)
}
function noise(t0, dur, gain, { type = 'lowpass', freq = 800, to = null } = {}) {
  const a = ctx(); if (!a) return
  const c = a.ctx, t = c.currentTime + t0
  if (!a.rcNoise) { const b = c.createBuffer(1, c.sampleRate * 2, c.sampleRate), d = b.getChannelData(0); for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1; a.rcNoise = b }
  const s = c.createBufferSource(), f = c.createBiquadFilter(), g = c.createGain()
  s.buffer = a.rcNoise; f.type = type; f.frequency.setValueAtTime(freq, t); if (to) f.frequency.exponentialRampToValueAtTime(to, t + dur)
  g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(gain, t + 0.01); g.gain.exponentialRampToValueAtTime(0.0001, t + dur)
  s.connect(f).connect(g).connect(a.rcOut); s.start(t, Math.random()); s.stop(t + dur + 0.05)
}

export const sfx = {
  light() { osc('square', 740, 0, 0.16, 0.12, { lp: 3000 }) },                      // 빨간불 하나: 삑
  count(go = false) { go ? (osc('square', 1046, 0, 0.5, 0.14, { lp: 3500 }), osc('square', 523, 0, 0.5, 0.08, { lp: 2000 })) : osc('square', 523, 0, 0.18, 0.12, { lp: 3000 }) },
  // 출발: 엔진이 '부와아앙' 올라가는 소리
  roar(start = 0) {
    [[55, 1], [82, 0.6], [110, 0.35]].forEach(([f, k]) => osc('sawtooth', f, start, 1.6, 0.16 * k, { to: f * 3.2, lp: 1400 }))
    noise(start, 1.4, 0.12, { freq: 300, to: 2400 })
  },
  foul() { osc('sawtooth', 120, 0, 0.7, 0.2, { lp: 900 }); osc('sawtooth', 127, 0, 0.7, 0.16, { lp: 900 }) },    // 부정출발 부저
  chat() { osc('sine', 1320, 0, 0.06, 0.04); osc('sine', 1760, 0.05, 0.08, 0.03) },   // 채팅 도착: 톡
  // 띠로리(슬픈 트롬본): 실패·탈락·바나나
  fail(start = 0) {
    [[392, 0, 0.32], [370, 0.34, 0.32], [349, 0.68, 0.32], [330, 1.02, 0.9]].forEach(([f, t, d], i) => {
      osc('sawtooth', f, start + t, d, 0.1, { to: i === 3 ? f * 0.92 : null, lp: 1200 }); osc('square', f / 2, start + t, d, 0.04, { lp: 800 })
    })
  },
  slip(start = 0) { osc('sine', 1400, start, 0.5, 0.12, { to: 200 }); noise(start, 0.4, 0.15, { type: 'bandpass', freq: 3000, to: 400 }) },   // 쭈욱 미끄러지는 소리
  lap() { osc('triangle', 1760, 0, 0.06, 0.06) },
  tap() { osc('triangle', 1400 + Math.random() * 300, 0, 0.03, 0.05) },
  crash(start = 0) { noise(start, 0.7, 0.4, { freq: 1800, to: 200 }); osc('square', 90, start, 0.4, 0.25, { to: 40, lp: 600 }); osc('triangle', 1900, start + 0.02, 0.25, 0.08, { to: 700 }) },
  score(start = 0) { [880, 1175, 1568].forEach((f, i) => osc('triangle', f, start + i * 0.07, 0.25, 0.1)) },
  stop() { osc('square', 1568, 0, 0.08, 0.12, { lp: 4000 }); noise(0, 0.05, 0.1, { type: 'highpass', freq: 4000 }) },
  // 엔진 소리(빔, 풀악셀): set(0~1)로 회전수를 바꾸고 stop() 으로 끈다
  engine() {
    const a = ctx(); if (!a) return { set() {}, stop() {} }
    const c = a.ctx, g = c.createGain(), lp = c.createBiquadFilter()
    lp.type = 'lowpass'; lp.frequency.value = 900; g.gain.value = 0.0001
    const oscs = [1, 1.5, 2.01].map((k) => { const o = c.createOscillator(); o.type = 'sawtooth'; o.frequency.value = 50 * k; o.connect(lp); o.start(); return [o, k] })
    lp.connect(g).connect(a.rcOut)
    g.gain.exponentialRampToValueAtTime(0.09, c.currentTime + 0.3)
    return {
      set(v) { const f = 45 + 160 * Math.max(0, Math.min(1, v)); oscs.forEach(([o, k]) => o.frequency.setTargetAtTime(f * k, c.currentTime, 0.12)); lp.frequency.setTargetAtTime(600 + 1800 * v, c.currentTime, 0.15) },
      stop() { g.gain.setTargetAtTime(0.0001, c.currentTime, 0.2); oscs.forEach(([o]) => o.stop(c.currentTime + 1)) },
    }
  },
  // 송년회 퀴즈 효과음 재사용
  heartbeat: () => fx.heartbeat(), drumroll: (d) => fx.drumroll(d), epicRoll: (d) => fx.epicRoll(d),
  // 큰 팡파르(박수 소리 생성이 무거워 저가폰에서 0.5초 넘게 멈춘다) → 빔 화면만, 폰은 가벼운 팡파르
  boom: () => fx.boom(), fanfare: () => (location.hash.startsWith('#/race/screen') ? fx.bigFanfare() : (fx.fanfare(), fx.crash(0.45, 0.1))), swoosh: () => fx.swoosh(), ding: () => fx.ding(), pops: (n) => fx.rankPops(n),
}
