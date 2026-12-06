// 참가자 화면 자동 맞춤: 내용이 화면보다 길면 fit1 → fit2 → fit3 단계로 글자·간격을 줄인다(글자는 자르지 않는다).
// 화면 내용이 바뀔 때마다(문제·장면 전환) 다시 잰다.
export function startAutoFit() {
  let timer = null
  const run = () => {
    const el = document.querySelector('#root > .phone, .skin-body .phone')
    if (!el) return
    el.classList.remove('fit1', 'fit2', 'fit3')
    for (const c of ['fit1', 'fit2', 'fit3']) {
      if (el.scrollHeight <= el.clientHeight + 1) break
      el.classList.add(c)
    }
  }
  const later = () => { clearTimeout(timer); timer = setTimeout(run, 60) }
  // 타이머 숫자·카운트업처럼 자주 바뀌지만 높이에 영향 없는 변화는 무시한다(배터리·성능)
  const busy = (n) => { const el = n.nodeType === 3 ? n.parentElement : n; return !!el?.closest?.('.timer, .sub-live, .num, .rs-row, .rankswap') }
  const mo = new MutationObserver((list) => { if (list.some((m) => !busy(m.target))) later() })   // 속성(class) 변화는 보지 않아 무한 반복이 없다
  mo.observe(document.getElementById('root'), { childList: true, subtree: true, characterData: true })
  addEventListener('resize', later)
  const tick = setInterval(() => { const el = document.querySelector('#root > .phone, .skin-body .phone'); if (el && el.scrollHeight > el.clientHeight + 1 && !el.classList.contains('fit3')) run() }, 1500)
  later()
  return () => { mo.disconnect(); clearInterval(tick); removeEventListener('resize', later) }
}

// 빔 화면 자동 맞춤: 넘치면 화면 전체를 비율대로 축소(zoom)해서 한 화면에. 최소 70%
export function startScreenFit() {
  let timer = null
  const run = () => {
    const el = document.querySelector('.screen')
    if (!el) return
    // 1280×720 기준으로 짜인 화면을 큰 화면(1080p 등)에선 그만큼 키워서 꽉 차게
    const base = Math.min(1.6, Math.max(1, Math.min(innerWidth / 1280, innerHeight / 720)))
    el.style.zoom = String(base); el.style.minHeight = '0'; el.style.height = `${innerHeight / base}px`
    for (let i = 0; i < 3; i++) {
      if (el.scrollHeight <= el.clientHeight + 1) break
      const z = Math.max(0.6 * base, (parseFloat(el.style.zoom) || 1) * (el.clientHeight / el.scrollHeight) * 0.99)
      el.style.zoom = String(z); el.style.height = `${innerHeight / z}px`
    }
  }
  const busy = (n) => { const e = n.nodeType === 3 ? n.parentElement : n; return !!e?.closest?.('.screen-timer, .num, .rs-row, .rankswap') }
  const later = () => { clearTimeout(timer); timer = setTimeout(run, 80) }
  const mo = new MutationObserver((list) => { if (list.some((m) => !busy(m.target))) later() })
  mo.observe(document.getElementById('root'), { childList: true, subtree: true, characterData: true })
  addEventListener('resize', later)
  // 안전망: 1.5초마다 넘침만 확인해서 넘쳤을 때만 다시 맞춘다(평소엔 아무것도 안 함)
  const tick = setInterval(() => { const el = document.querySelector('.screen'); if (el && el.scrollHeight > el.clientHeight + 1) run() }, 1500)
  later()
  return () => { mo.disconnect(); clearInterval(tick); removeEventListener('resize', later) }
}
