import { useEffect, useRef, useState } from 'react'

// 사진 누르면 전체 화면으로 크게(폰·진행자). data-zoom 이 붙은 img·canvas 아무거나.
// 문제 사진에 효과(흐림·그림자·확대)가 걸려 있으면 큰 화면에도 같은 효과 그대로(정답이 미리 보이지 않게)
export function ZoomLayer() {
  const [z, setZ] = useState(null)
  const img = useRef(null)
  useEffect(() => {
    const f = (e) => {
      const t = e.target?.closest?.('img[data-zoom], canvas[data-zoom]')
      if (!t) return
      if (t.tagName === 'CANVAS') { try { setZ({ src: t.toDataURL(), css: 'image-rendering: pixelated; width: 100vw; height: auto;' }) } catch { /* noop */ } return }
      setZ({ src: t.currentSrc || t.src, css: t.getAttribute('style') ?? '' })
    }
    document.addEventListener('click', f)
    return () => document.removeEventListener('click', f)
  }, [])
  useEffect(() => { if (img.current && z) img.current.style.cssText += ';' + z.css }, [z])
  if (!z) return null
  return <div className="img-full" onClick={() => setZ(null)}><img ref={img} src={z.src} alt="크게 보기" /><span>다시 누르면 닫혀요</span></div>
}
