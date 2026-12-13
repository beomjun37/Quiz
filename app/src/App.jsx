import { lazy, Suspense, useEffect, useState } from 'react'
import Phone from './views/Phone'
import Screen from './views/Screen'
import Admin from './views/Admin'
import Sim from './views/Sim'
import Demo from './views/Demo'
import Play from './views/Play'
import { RoomChip, RoomGate, XmasDeco } from './lib/room'
import { UpdateBanner } from './lib/update'
import { ZoomLayer } from './lib/zoom'
// 브레인 악셀 레이스(#/race…): 송년회 퀴즈와 별개 게임. 따로 불러와서 기존 화면 번들에 영향이 없게 한다.
const Race = lazy(() => import('./race/Race'))

// 해시 라우터 — GitHub Pages 에서 새로고침해도 404 가 안 난다.
//   #/play    게임 고르기(진행자)
//   #/        참가자 폰      #/screen  TV·빔프로젝터      #/admin(#/host)  진행자
export default function App() {
  const [route, setRoute] = useState(location.hash.slice(1) || '/')
  useEffect(() => {
    const f = () => setRoute(location.hash.slice(1) || '/')
    addEventListener('hashchange', f); return () => removeEventListener('hashchange', f)
  }, [])
  // 예전 업무 위장 테마(엑셀·VS Code)는 없앴다: 그때 골라 둔 기억도 지운다
  useEffect(() => { try { localStorage.removeItem('hq-skin') } catch { /* noop */ } delete document.documentElement.dataset.skin }, [])
  if (route === '/race' || route.startsWith('/race/') || route.startsWith('/race?')) return <><UpdateBanner /><Suspense fallback={null}><Race route={route} /></Suspense></>
  if (route === '/play' || route.startsWith('/play?') || route === '/games') return <><UpdateBanner /><Play /></>
  const page = route.startsWith('/demo') ? <Demo /> : route.startsWith('/screen') ? <Screen /> : (route.startsWith('/admin') || route.startsWith('/host')) ? <Admin /> : route.startsWith('/sim') ? <Sim /> : <Phone />
  const isHost = route.startsWith('/admin') || route.startsWith('/host')
  const pg = isHost ? 'host' : route.startsWith('/screen') ? 'screen' : 'phone'
  return <><UpdateBanner />{pg !== 'screen' && <ZoomLayer />}<RoomGate><XmasDeco page={pg} />{isHost && <RoomChip />}{page}</RoomGate></>
}
