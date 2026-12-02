// 사용법: node tools/loadtest.mjs [인원=70] [문제수=4]
// 실제 Supabase 에 가상 참가자를 넣고 관리 API(api.supabase.com, 토큰 필요)로 단계를 넘긴다. 행사 중에는 돌리지 말 것. 끝나면 이름이 "부하"로 시작하는 참가자를 지운다.
// 70명 동시 접속 부하 테스트: 참가자 70명(각자 Realtime 소켓 + 2초 폴링) + 진행은 관리 API로 단계 진행
import { createRequire } from 'module'
const require = createRequire(new URL('../package.json', import.meta.url))
const { createClient } = require('@supabase/supabase-js')
import { readFileSync } from 'fs'
import { execSync } from 'child_process'
const env = Object.fromEntries(readFileSync(new URL('../.env', import.meta.url), 'utf8').split('\n').filter(l => l.includes('=')).map(l => l.split(/=(.*)/s).slice(0, 2)))
const SB_URL = env.VITE_SUPABASE_URL, KEY = env.VITE_SUPABASE_PUBLISHABLE_KEY
const N = +(process.argv[2] || 70), QN = +(process.argv[3] || 4)
const sql = (q) => JSON.parse(execSync(`curl -s https://api.supabase.com/v1/projects/utcuijyyjmwfuvrczocx/database/query -H "Authorization: Bearer x" -H "Content-Type: application/json" --data-binary @-`, { input: JSON.stringify({ query: q }) }).toString())
const lat = {}, errs = {}, seen = []
const rec = (k, ms) => (lat[k] ??= []).push(ms)
const err = (k, m) => { const key = `${k}: ${String(m).slice(0, 60)}`; errs[key] = (errs[key] ?? 0) + 1 }
async function call(c, fn, args) {
  const t = performance.now()
  for (let a = 0; a < 3; a++) {
    const { data, error } = await c.rpc(fn, args)
    if (!error) { rec(fn, performance.now() - t); return data }
    if (!/fetch|network|timeout|5\d\d|connection/i.test(error.message) || a === 2) { err(fn, error.message); return null }
  }
}
const pct = (a, p) => { const s = [...a].sort((x, y) => x - y); return Math.round(s[Math.min(s.length - 1, Math.floor(s.length * p))]) }
let stateChangedAt = null, curKey = ''
const players = []
console.log(`참가자 ${N}명 입장 시작 (5초 안에 몰려 들어옴)`)
await Promise.all(Array.from({ length: N }, async (_, i) => {
  await new Promise(r => setTimeout(r, Math.random() * 5000))
  const c = createClient(SB_URL, KEY, { auth: { persistSession: false } })
  const j = await call(c, 'hq_join', { p_name: `부하${i + 1}` })
  const id = j?.id ?? j?.player?.id ?? (typeof j === 'string' ? j : null)
  const p = { c, id, answered: new Set(), lastKey: '' }
  players.push(p)
  const look = async () => {
    const v = await call(c, 'hq_view', { p_player: id })
    if (!v) return
    const k = `${v.phase}:${v.qi}`
    if (k !== p.lastKey) { p.lastKey = k; if (k === curKey && stateChangedAt) seen.push(performance.now() - stateChangedAt) }
    if (v.phase === 'q' && !p.answered.has(v.qi)) {
      p.answered.add(v.qi)
      const n = v.question?.type === 'ox' ? 2 : (v.question?.opts?.length || 4)
      setTimeout(() => call(c, 'hq_answer', { p_player: id, p_choice: Math.floor(Math.random() * n) }), (String(v.question?.q).startsWith('초성') ? 5500 : 800) + Math.random() * 7000)
    }
  }
  let live = false, tick = 0
  c.channel(`hq_state:${i}`).on('postgres_changes', { event: '*', schema: 'public', table: 'hq_state' }, () => setTimeout(look, Math.random() * 400)).subscribe((st) => { live = st === 'SUBSCRIBED' })
  p.timer = setInterval(() => { tick++; if (!live || tick % 2 === 0) look() }, 2000)
  look()
}))
console.log('입장 완료:', sql('select count(*) from hq_players')[0].count, '명')
const t0 = performance.now()
for (let q = 0; q < QN; q++) {
  const s = sql(`select hq_open_q(); select phase||':'||qi k from hq_state`)[0].k
  curKey = s; stateChangedAt = performance.now(); console.log('문제 열림', s)
  await new Promise(r => setTimeout(r, 14000))
  const a = sql(`select count(*) from hq_answers where qi = (select qi from hq_state)`)[0].count
  const r = sql(`select hq_reveal(); select phase||':'||qi k from hq_state`)[0].k
  curKey = r; stateChangedAt = performance.now(); console.log(`  제출 ${a}/${N} → 정답 공개`, r)
  await new Promise(r => setTimeout(r, 6000))
}
const total = (performance.now() - t0) / 1000
players.forEach(p => { clearInterval(p.timer); p.c.removeAllChannels() })
console.log('\n=== 결과 ===')
for (const [k, a] of Object.entries(lat)) console.log(`${k.padEnd(10)} 호출 ${String(a.length).padStart(5)}회 · 중간 ${pct(a, .5)}ms · 95% ${pct(a, .95)}ms · 최대 ${pct(a, 1)}ms · 초당 ${(a.length / total).toFixed(1)}회`)
console.log(`화면 전환 반영(진행자 누른 뒤 폰에 뜨기까지): 중간 ${pct(seen, .5)}ms · 95% ${pct(seen, .95)}ms · 최대 ${pct(seen, 1)}ms (${seen.length}건)`)
console.log('오류:', Object.keys(errs).length ? errs : '없음')
process.exit(0)
