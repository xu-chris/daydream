import { Stage, Window, type Act } from '../kit'
import { Captions, CallStrip, Island, Screen, Words, callBox, type BarsMode } from './daydream'
import { BoardEdit } from './sketch'
import { callClock } from './clock'
import './scenes.css'

// Pointing the way you would with a colleague, on screen: the screen is
// shared, and every "here" and "there" rings where the pointer is and
// captures that spot, numbered in the order you said them.
//
//   0.6s  the pointer goes to "Pickup time" in the cart: "Move this here…"
//   2.0s  to the top of the menu: "…over there,"
//   3.2s  to "Ready at": "and this here can go."
//   5.4s  the voice answers; pickup time moves to the menu and "Ready at" goes
//
// Real strings: the captions and the breadboard.

const MINE = 'Move this here over there, and this here can go.'
const THEIRS = 'Got it: pickup time first, and no ready time.'
const WORK = 'Updating the breadboard…'

type S = {
  secs: number
  bars: BarsMode
  mine: number
  showMine: boolean
  thinking: boolean
  theirs: number
  showTheirs: boolean
  working: boolean
  rings: number
  pins: boolean
  moved: boolean
  removed: boolean
}

const START: S = {
  secs: 104, bars: 'quiet', mine: 0, showMine: false, thinking: false, theirs: 0, showTheirs: false,
  working: false, rings: 0, pins: false, moved: false, removed: false,
}
const POSTER: S = {
  ...START, secs: 113, theirs: 99, showTheirs: true, working: true, moved: true, removed: true,
}

const W = 440
const H = 420

const script = async (a: Act<S>) => {
  const clock = callClock(a, START.secs)
  clock.start()
  // Says words `from` to `to` of what you say, a beat apart; a pointing word rings
  let said = 0
  const say = async (to: number, ring?: number) => {
    while (said < to) {
      said++
      a.put(said === to && ring ? { showMine: true, bars: 'mic', mine: said, rings: ring, pins: true } : { showMine: true, bars: 'mic', mine: said })
      await clock.wait(200)
    }
  }

  await clock.wait(600)
  a.mark('this')
  await a.move({ at: 'bb-pickup', x: 0.5, y: 0.55 }, { duration: 700 })
  await say(3, 1) // "Move this here"
  a.mark('there')
  await a.move({ at: 'bb-slot', x: 0.5, y: 0.5 }, { duration: 600 })
  await say(5, 2) // "over there,"
  a.mark('gone')
  await a.move({ at: 'bb-ready', x: 0.5, y: 0.55 }, { duration: 650 })
  await say(8, 3) // "and this here"
  await say(10) // "can go."
  await clock.wait(400)

  a.put({ bars: 'thinking', thinking: true })
  await clock.wait(700)
  a.mark('answer')
  a.put({ bars: 'speaking', thinking: false, showTheirs: true, theirs: 1 })
  for (let i = 2; i <= THEIRS.split(' ').length; i++) {
    await clock.wait(190)
    a.put({ theirs: i })
  }
  await clock.wait(300)

  // The board changes the way you pointed; the marks have done their job
  a.mark('working')
  a.put({ bars: 'working', working: true, showMine: false, pins: false })
  await clock.wait(500)
  a.put({ moved: true })
  await clock.wait(600)
  a.put({ removed: true })
  await clock.wait(1800)
}

export default function PointScene() {
  return (
    <Stage<S>
      width={W}
      height={H}
      initial={START}
      poster={POSTER}
      script={script}
      play="once"
      cursor={{ at: { x: 380, y: 380 }, style: 'real' }}
      className="sc sc-point"
    >
      {s => {
        const cx = W / 2
        return (
          <Screen width={W} glyph="call">
            <Window className="sc-hero__window" title="Breadboard" style={{ left: 20, top: 132, width: W - 40, height: 340 }}>
              <div className="sc-board sc-board--edit">
                <BoardEdit rings={s.rings} pins={s.pins} moved={s.moved} removed={s.removed} />
              </div>
            </Window>

            <Island cx={cx} box={callBox(false)}>
              <CallStrip secs={s.secs} bars={s.bars} on />
            </Island>

            <Captions
              cx={cx}
              top={callBox(false).h + 4}
              width={340}
              lines={[
                { kind: 'mine', id: 'mine', text: <Words text={MINE} count={s.mine} />, show: s.showMine },
                { kind: 'thinking', id: 'thinking', show: s.thinking },
                { kind: 'theirs', id: 'theirs', text: <Words text={THEIRS} count={s.theirs} />, show: s.showTheirs },
                { kind: 'working', id: 'working', text: WORK, show: s.working },
              ]}
            />
          </Screen>
        )
      }}
    </Stage>
  )
}
