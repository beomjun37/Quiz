import { useEffect, useState } from 'react'
import Phone from './views/Phone'
import Screen from './views/Screen'
import Admin from './views/Admin'
import Sim from './views/Sim'
import Demo from './views/Demo'
import { UpdateBanner } from './lib/update'

// 해시 라우터 — GitHub Pages 에서 새로고침해도 404 가 안 난다.
//   #/        참가자 폰      #/screen  TV·빔프로젝터      #/admin(#/host)  진행자
export default function App() {
  const [route, setRoute] = useState(location.hash.slice(1) || '/')
  useEffect(() => {
    const f = () => setRoute(location.hash.slice(1) || '/')
    addEventListener('hashchange', f); return () => removeEventListener('hashchange', f)
  }, [])
  // 예전 업무 위장 테마(엑셀·VS Code)는 없앴다: 그때 골라 둔 기억도 지운다
  useEffect(() => { try { localStorage.removeItem('hq-skin') } catch { /* noop */ } delete document.documentElement.dataset.skin }, [])
  const page = route.startsWith('/demo') ? <Demo /> : route.startsWith('/screen') ? <Screen /> : (route.startsWith('/admin') || route.startsWith('/host')) ? <Admin /> : route.startsWith('/sim') ? <Sim /> : <Phone />
  return <><UpdateBanner />{page}</>
}
