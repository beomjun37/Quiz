import { useEffect, useState } from 'react'
import { rpc } from './supabase'

// 선물·경품 사진. key('p:3' 경품 / 'a:1' 시상 등수)와 ver(바뀐 시각)로 한 번만 받아 두고 다시 쓴다.
const cache = new Map()
export function useGiftImg(key, ver) {
  const id = ver ? `${key}@${ver}` : null
  const [src, setSrc] = useState(() => (id ? cache.get(id) ?? null : null))
  useEffect(() => {
    if (!id) { setSrc(null); return }
    if (cache.has(id)) { setSrc(cache.get(id)); return }
    let dead = false
    rpc('hq_gift', { p_key: key }).then((d) => { if (d) cache.set(id, d); if (!dead) setSrc(d ?? null) }).catch(() => {})
    return () => { dead = true }
  }, [id]) // eslint-disable-line
  return src
}
export function GiftImg({ k, ver, className = '', alt = '' }) {
  const src = useGiftImg(k, ver)
  return src ? <img className={`gift-img ${className}`} src={src} alt={alt} data-zoom="1" /> : null
}

// 고른 사진을 긴 변 700px JPEG 로 줄인다(선물 사진은 이 정도면 빔에서도 충분)
export async function shrinkGift(file) {
  const bmp = await createImageBitmap(file)
  const k = Math.min(1, 700 / Math.max(bmp.width, bmp.height))
  const c = document.createElement('canvas')
  c.width = Math.round(bmp.width * k); c.height = Math.round(bmp.height * k)
  c.getContext('2d').drawImage(bmp, 0, 0, c.width, c.height)
  return c.toDataURL('image/jpeg', 0.8)
}
