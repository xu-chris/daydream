import { Check } from '@phosphor-icons/react'
import { Stage, Window, type Act } from '../kit'
import { Captions, CallStrip, Island, Screen, Words, callBox, type BarsMode } from './daydream'
import { Breadboard, type Place } from './sketch'
import { callClock } from './clock'
import './scenes.css'

// The next step of the same session: once the breadboard is right, a
// prototype straight from it. One screen for each place, and the
// breadboard's arrows are the buttons that lead between them.
//
//   0.6s  you ask for a prototype
//   3.0s  the voice says what it will make; the prototype appears, the menu
//         lit on the breadboard beside it
//   5.2s  the pointer adds a flat white: the cart slides in, the cart lit
//   6.6s  it pays: the paid screen with the order number and the ready time
//
// Real strings: the captions, both windows' titles and every word on the
// prototype's screens, which are the breadboard's own.

const MINE = 'Can you make a prototype from this?'
const THEIRS = 'Sure: one screen for each place.'
const WORK = 'Building the prototype…'

const SCREENS: Place[] = ['menu', 'cart', 'paid']

type S = {
  secs: number
  bars: BarsMode
  mine: number
  showMine: boolean
  thinking: boolean
  theirs: number
  showTheirs: boolean
  working: boolean
  built: boolean
  screen: number
  pressed?: 'add' | 'pay'
}

const START: S = {
  secs: 187, bars: 'quiet', mine: 0, showMine: false, thinking: false, theirs: 0, showTheirs: false,
  working: false, built: false, screen: 0, pressed: undefined,
}
const POSTER: S = { ...START, secs: 196, built: true, screen: 2 }

const W = 440
const H = 420

const script = async (a: Act<S>) => {
  const clock = callClock(a, START.secs)
  clock.start()

  await clock.wait(600)
  a.mark('ask')
  a.put({ bars: 'mic', showMine: true, mine: 1 })
  for (let i = 2; i <= MINE.split(' ').length; i++) {
    await clock.wait(200)
    a.put({ mine: i })
  }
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

  // The prototype is built from the breadboard while the call goes on
  a.mark('build')
  a.put({ bars: 'working', working: true })
  await clock.wait(1100)
  // it appears as the captions make way for it
  a.put({ built: true, showMine: false, showTheirs: false, working: false, bars: 'quiet' })
  await clock.wait(900)

  // and you click through it: the breadboard's arrows are its buttons
  a.mark('add')
  await a.move({ at: 'proto-add', x: 0.5, y: 0.5 }, { duration: 700 })
  await a.click()
  a.put({ pressed: 'add' })
  await clock.wait(140)
  a.put({ pressed: undefined, screen: 1 })
  await clock.wait(700)

  a.mark('pay')
  await a.move({ at: 'proto-pay', x: 0.5, y: 0.5 }, { duration: 600 })
  await a.click()
  a.put({ pressed: 'pay' })
  await clock.wait(140)
  a.put({ pressed: undefined, screen: 2 })
  void a.move({ x: 400, y: 404 }, { duration: 800 })
  await clock.wait(2000)
}

/** One screen of the prototype for each place on the breadboard, side by side; the current one slides into view. */
function Prototype({ screen, pressed }: { screen: number; pressed?: 'add' | 'pay' }) {
  return (
    <div className="sc-proto__viewport">
      <div className="sc-proto__track" style={{ translate: `${-screen * 100}% 0` }}>
        <section className="sc-proto__screen" aria-hidden={screen !== 0}>
          <h4>Menu</h4>
          <ul className="sc-proto__items">
            <li>
              <span>Flat white<em>3.20</em></span>
              <span className="sc-proto__add" data-target="proto-add" data-pressed={pressed === 'add' || undefined}>Add</span>
            </li>
            <li>
              <span>Croissant<em>2.80</em></span>
              <span className="sc-proto__add">Add</span>
            </li>
            <li>
              <span>Cortado<em>2.90</em></span>
              <span className="sc-proto__add">Add</span>
            </li>
          </ul>
        </section>
        <section className="sc-proto__screen" aria-hidden={screen !== 1}>
          <h4>Cart</h4>
          <ul className="sc-proto__items">
            <li>
              <span>Flat white<em>1 ×</em></span>
              <b>3.20</b>
            </li>
          </ul>
          <span className="sc-proto__pay" data-target="proto-pay" data-pressed={pressed === 'pay' || undefined}>Pay 3.20</span>
        </section>
        <section className="sc-proto__screen sc-proto__screen--paid" aria-hidden={screen !== 2}>
          <span className="sc-proto__check">
            <Check weight="bold" />
          </span>
          <h4>Paid</h4>
          <dl>
            <dt>Order number</dt>
            <dd>42</dd>
            <dt>Ready at</dt>
            <dd>9:55</dd>
          </dl>
        </section>
      </div>
    </div>
  )
}

export default function PrototypeScene() {
  return (
    <Stage<S>
      width={W}
      height={H}
      initial={START}
      poster={POSTER}
      script={script}
      play="once"
      cursor={{ at: { x: 400, y: 404 }, style: 'real' }}
      className="sc sc-proto"
    >
      {s => {
        const cx = W / 2
        return (
          <Screen width={W} glyph="call">
            <Window className="sc-hero__window" title="Breadboard" style={{ left: 14, top: 132, width: 200, height: 210 }}>
              <div className="sc-board sc-board--small">
                <Breadboard step={3} declined lit={s.built ? SCREENS[s.screen] : undefined} />
              </div>
            </Window>
            <Window
              className="sc-hero__window sc-proto__window"
              data-on={s.built || undefined}
              title="Prototype"
              style={{ left: 226, top: 108, width: 200, height: 292 }}
            >
              <Prototype screen={s.screen} pressed={s.pressed} />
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
