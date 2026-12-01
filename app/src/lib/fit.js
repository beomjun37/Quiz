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
  const mo = new MutationObserver(later)   // 속성(class) 변화는 보지 않아 무한 반복이 없다
  mo.observe(document.getElementById('root'), { childList: true, subtree: true, characterData: true })
  addEventListener('resize', later)
  later()
  return () => { mo.disconnect(); removeEventListener('resize', later) }
}
