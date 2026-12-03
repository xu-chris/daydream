import type { ReactNode } from 'react'
import { Bar, Stage, Window, type Act } from '../kit'
import {
  CameraView, Captions, CallStrip, Island, PREVIEW, Screen, Tiles, Words,
  callBox, type BarsMode,
} from './daydream'
import { Breadboard, Sketch, type Place } from './sketch'
import { callClock } from './clock'
import './scenes.css'

// The hero: what Daydream is for. A breadboard sketched on paper lies under
// the MacBook's desk camera; the assistant draws it again, clean, asks about
// what it sees, and you answer the way you would across a table: a finger on
// the paper and "here".
//
//   0.7s  a call is on in the notch; the pointer opens it
//   1.6s  it turns the camera on: the island shows the sketch on paper
//   2.5s  the assistant looks, and draws the breadboard on the right,
//         place by place, on its own
//   4.9s  it asks about what it sees, the cart lit: what if the payment fails?
//   6.9s  a finger comes in and rests on "Cart"; at "here" the picture is
//         captured (the frame flashes) and lands in the chat
//   9.1s  the voice answers, and the declined payment is drawn back to the cart
//
// Real strings: the captions, the two windows' titles, the message the chat
// receives and the breadboard itself. Everything else is filler.

const ASK = 'Nice flow. What happens if the payment fails?'
const MINE = 'Then back here, to the cart.'
const HERE = 3 // "here" is the third word
const THEIRS = 'Got it: a declined payment goes back to the cart.'
const DRAWING = 'Drawing your breadboard…'
const ADDING = 'Adding it to the breadboard…'

type S = {
  open: boolean
  camera: boolean
  seen: boolean
  drawn: number
  drawing: boolean
  lit?: Place
  ask: number
  showAsk: boolean
  finger: boolean
  shots: number
  mine: number
  showMine: boolean
  heard: boolean
  thinking: boolean
  theirs: number
  showTheirs: boolean
  adding: boolean
  declined: boolean
  secs: number
  bars: BarsMode
}

const START: S = {
  open: false, camera: false, seen: false, drawn: 0, drawing: false, lit: undefined, ask: 0, showAsk: false,
  finger: false, shots: 0, mine: 0, showMine: false, heard: false, thinking: false, theirs: 0, showTheirs: false,
  adding: false, declined: false, secs: 41, bars: 'quiet',
}
const POSTER: S = {
  ...START, open: true, camera: true, seen: true, drawn: 3, finger: true, mine: 99, showMine: true, heard: true,
  theirs: 99, showTheirs: true, adding: true, declined: true, secs: 52, bars: 'working',
}

const words = (t: string) => t.split(' ').length

const script = async (a: Act<S>) => {
  const clock = callClock(a, START.secs)
  const rest = a.layout === 'compact' ? { x: 330, y: 440 } : { x: 560, y: 470 }
  clock.start()

  await clock.wait(700)
  a.mark('open')
  await a.move({ at: 'strip', x: 0.22, y: 0.5 })
  await a.click()
  a.put({ open: true })
  await clock.wait(900)

  a.mark('camera')
  await a.move({ at: 'camera', x: 0.5, y: 0.55 })
  await a.click()
  a.put({ camera: true })
  void a.move(rest, { duration: 800 })
  await clock.wait(900)

  // The assistant looks at the paper and draws it again, place by place
  a.mark('drawing')
  a.put({ seen: true, drawing: true, bars: 'working' })
  await clock.wait(500)
  for (let step = 1; step <= 3; step++) {
    a.put({ drawn: step })
    await clock.wait(550)
  }
  await clock.wait(250)

  // and asks about what it sees
  a.mark('ask')
  a.put({ drawing: false, bars: 'speaking', showAsk: true, ask: 1, lit: 'cart' })
  for (let i = 2; i <= words(ASK); i++) {
    await clock.wait(190)
    a.put({ ask: i })
  }
  await clock.wait(450)

  // You answer with a finger on the paper; "here" captures the picture
  a.mark('point')
  a.put({ bars: 'quiet', finger: true })
  await clock.wait(650)
  a.put({ bars: 'mic', showMine: true, mine: 1 })
  for (let i = 2; i <= words(MINE); i++) {
    await clock.wait(200)
    a.put(i === HERE ? { mine: i, shots: 1 } : { mine: i })
    if (i === HERE) a.mark('here')
  }
  await clock.wait(450)
  // What you said and pointed at reaches the chat
  a.put({ heard: true, showAsk: false, bars: 'thinking', thinking: true })
  await clock.wait(700)

  // The voice answers, and the breadboard gets the way back
  a.mark('answer')
  a.put({ bars: 'speaking', thinking: false, showTheirs: true, theirs: 1 })
  for (let i = 2; i <= words(THEIRS); i++) {
    await clock.wait(180)
    a.put({ theirs: i })
  }
  await clock.wait(350)
  a.mark('adding')
  a.put({ bars: 'working', adding: true, lit: undefined })
  await clock.wait(500)
  a.put({ declined: true })
  await clock.wait(1800)
}

/** A card the chat receives from the call: a picture from the camera, and what was said with it. */
function Received({ on, finger, children }: { on: boolean; finger: boolean; children: ReactNode }) {
  return (
    <div className="sc-heard" data-on={on || undefined}>
      <div className="sc-heard__inner">
        <span className="sc-heard__card">
          <span className="sc-heard__shot">
            <Sketch finger={finger} />
            {finger && <span className="sc-heard__mark">☞1</span>}
          </span>
          <span className="sc-heard__said">{children}</span>
        </span>
      </div>
    </div>
  )
}

/** The chat the call belongs to: it sees the paper, then your answer with the spot you pointed at. */
function Chat({ seen, heard }: { seen: boolean; heard: boolean }) {
  return (
    <Window className="sc-hero__window" title="Café ordering" style={{ left: 24, top: 54, width: 264, height: 520 }}>
      <div className="sc-chat">
        <span className="sc-chat__ai">
          <Bar w="94%" h={6} tone={2} />
          <Bar w="62%" h={6} tone={2} />
        </span>
        <div className="sc-heard sc-seen" data-on={seen || undefined}>
          <div className="sc-heard__inner">
            <span className="sc-seen__row">
              <span className="sc-seen__thumb">
                <Sketch finger={false} />
              </span>
              Looked at your desk
            </span>
          </div>
        </div>
        <Received on={heard} finger>
          “Then back here <span className="sc-heard__ref">☞1</span>, to the cart.”
        </Received>
      </div>
    </Window>
  )
}

/** Where the assistant draws: the breadboard, set clean, the place it asks about lit. */
function Board({ drawn, declined, lit }: { drawn: number; declined: boolean; lit?: Place }) {
  return (
    <Window className="sc-hero__window" title="Breadboard" style={{ left: 672, top: 54, width: 264, height: 520 }}>
      <div className="sc-board">
        <Breadboard step={drawn} declined={declined} lit={lit} />
      </div>
    </Window>
  )
}

export default function Hero() {
  return (
    <Stage<S>
      width={960}
      height={500}
      compact={{ below: 720, width: 358, height: 400 }}
      initial={START}
      poster={POSTER}
      script={script}
      play="once"
      cursor={{ at: { wide: { x: 560, y: 470 }, compact: { x: 330, y: 440 } }, style: 'real' }}
      className="sc sc-hero"
    >
      {(s, _rect, layout) => {
        const compact = layout === 'compact'
        // The phone column shows the island alone, a little smaller
        const scale = compact ? 0.86 : 1
        const W = compact ? Math.round(358 / scale) : 960
        const cx = W / 2
        const box = callBox(s.open, s.camera ? PREVIEW.h : 0)
        return (
          <div className="sc-scale" style={{ width: W, height: compact ? 400 / scale : 500, scale: String(scale) }}>
            <Screen width={W} glyph="call">
              {!compact && <Chat seen={s.seen} heard={s.heard} />}
              {!compact && <Board drawn={s.drawn} declined={s.declined} lit={s.lit} />}

              <Island cx={cx} box={box}>
                <CallStrip secs={s.secs} bars={s.bars} on open={s.open} />
                <Tiles camera={s.camera} on={s.open} />
                <CameraView on={s.camera} shots={s.shots}>
                  <Sketch finger={s.finger} />
                </CameraView>
              </Island>

              <Captions
                cx={cx}
                top={box.h + 4}
                width={compact ? 330 : 320}
                lines={[
                  { kind: 'working', id: 'drawing', text: DRAWING, show: s.drawing },
                  { kind: 'theirs', id: 'ask', text: <Words text={ASK} count={s.ask} />, show: s.showAsk },
                  { kind: 'mine', id: 'mine', text: <Words text={MINE} count={s.mine} />, show: s.showMine },
                  { kind: 'thinking', id: 'thinking', show: s.thinking },
                  { kind: 'theirs', id: 'theirs', text: <Words text={THEIRS} count={s.theirs} />, show: s.showTheirs },
                  { kind: 'working', id: 'adding', text: ADDING, show: s.adding },
                ]}
              />
            </Screen>
          </div>
        )
      }}
    </Stage>
  )
}
