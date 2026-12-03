import { useEffect, useState } from 'react'

// 데모 모드(#/screen?demo, #/?demo): 실제 서버에 붙지 않고, 미리 녹화한 화면 상태(hq_view 응답)를 단계별로 재생한다.
// 부모 페이지(#/demo)가 postMessage({ demoStep }) 로 단계를 바꾼다. 시각 값은 단계에 들어온 순간 기준으로 다시 맞춘다.
export const DEMO = /[?&]demo\b/.test(location.hash)

let data = null, step = 0, enteredAt = Date.now()
const subs = new Set()
const emit = () => subs.forEach((f) => f())
export function setDemoStep(i) { step = i; enteredAt = Date.now(); emit() }
if (DEMO) {
  addEventListener('message', (e) => { if (e.origin === location.origin && Number.isInteger(e.data?.demoStep)) setDemoStep(e.data.demoStep) })
  const m = location.hash.match(/[?&]step=(\d+)/); if (m) step = +m[1]
}
export async function loadDemo() {
  if (!data) { data = (await import('../demo/demo.json')).default; emit() }
  return data
}

const ISO = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/
function shift(v, d) {
  if (typeof v === 'string') return ISO.test(v) ? new Date(Date.parse(v) + d).toISOString() : v
  if (Array.isArray(v)) return v.map((x) => shift(x, d))
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, shift(x, d)]))
  return v
}
function current(role) {
  const s = data?.steps?.[step]
  if (!s?.[role]) return null
  const v = shift(s[role], enteredAt - Date.parse(s[role].server_now))
  v._for = role === 'phone' ? 'demo' : null
  return v
}

// useView 대신 쓰는 데모용 훅
export function useDemoView(playerId) {
  const role = playerId ? 'phone' : 'screen'
  const [view, setView] = useState(() => current(role))
  useEffect(() => {
    const f = () => setView(current(role))
    subs.add(f); loadDemo().then(f)
    return () => subs.delete(f)
  }, [role])
  return { view, error: null, refetch: async () => view }
}

// 데모에서는 서버 호출을 하지 않는다(버튼을 눌러도 실제 게임에 영향 없음)
export async function demoRpc(fn) {
  if (fn === 'hq_image') return null
  return { ok: true }
}
