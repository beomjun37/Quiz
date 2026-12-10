import RacePhone from './RacePhone'
import RaceScreen from './RaceScreen'
import RaceAdmin from './RaceAdmin'
import RaceDemo from './RaceDemo'
import './race.css'

// 브레인 악셀 레이스 라우터(송년회 퀴즈와 별개)
//   #/race 참가·참관   #/race/fan 참관 바로 입장   #/race/screen 빔   #/race/admin 진행자   #/race/demo 진행 데모
export default function Race({ route }) {
  if (route.startsWith('/race/screen')) return <RaceScreen />
  if (route.startsWith('/race/admin')) return <RaceAdmin />
  if (route.startsWith('/race/demo')) return <RaceDemo />
  return <RacePhone fanOnly={route.startsWith('/race/fan')} />
}
