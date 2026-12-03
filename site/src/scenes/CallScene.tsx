import { Bar, Stage, Window, type Act } from '../kit'
import {
  Captions, Chooser, CallStrip, Dialing, Island, NOTCH, Screen, Tiles, Words,
  callBox, chooserBox, dialBox, type BarsMode, type Chat,
} from './daydream'
import { callClock } from './clock'
import './scenes.css'

// Calling from the notch, start to finish.
//
//   0.8s  the pointer goes up to Daydream in the menu bar and clicks it; the
//         island grows out of the notch and asks whom to call
//   2.4s  it picks the chat it has been working in; the island rings
//   3.8s  the call connects and opens, as the app does for a new call
//   4.4s  you speak (your words, in blue); a beat later the voice answers
//   9.6s  the answer holds while the chat gets to work
//
// Below the island is the chat being called: its last message is the one
// that made it wait for the call. It starts below the captions' reach, so
// nothing the call shows covers it, and runs off the bottom of the stage.
//
// Real strings: the chat's title and its last two messages, the question, the
// two chats and their apps, "Just the voice", the captions. The rest is filler.

const CHATS: Chat[] = [
  { title: 'Trip to Lisbon', detail: 'Claude', target: 'chat' },
  { title: 'Landing page', detail: 'Claude Code' },
  { title: 'Just the voice', detail: 'No chat follows along.', voice: true },
]

const MINE = 'Can you find us somewhere quieter to stay, near the river?'
const THEIRS = 'Sure. I’ll look around Alfama and pick three.'
const WORK = 'Looking for hotels…'

type Mode = 'idle' | 'chooser' | 'dialing' | 'call'
type S = {
  mode: Mode
  glyph: boolean
  secs: number
  bars: BarsMode
  mine: number
  thinking: boolean
  theirs: number
  showMine: boolean
  showTheirs: boolean
  working: boolean
}

const START: S = { mode: 'idle', glyph: false, secs: 0, bars: 'quiet', mine: 0, thinking: false, theirs: 0, showMine: false, showTheirs: false, working: false }
const POSTER: S = { ...START, mode: 'call', glyph: true, secs: 7, bars: 'working', mine: 99, theirs: 99, showMine: true, showTheirs: true, working: true }

const words = (t: string) => t.split(' ').length

const script = async (a: Act<S>) => {
  const clock = callClock(a)
  const rest = a.layout === 'compact' ? { x: 300, y: 300 } : { x: 760, y: 330 }

  await a.wait(800)
  a.mark('open')
  await a.move({ at: 'glyph', x: 0.5, y: 0.55 })
  await a.click()
  a.put({ glyph: true, mode: 'chooser' })
  await a.wait(1100)

  a.mark('choose')
  await a.move({ at: 'chat', x: 0.93, y: 0.5 })
  await a.click()
  a.put({ mode: 'dialing' })
  // The pointer gets out of the way of the call
  void a.move(rest, { duration: 700 })
  await a.wait(1400)

  a.mark('connected')
  clock.start()
  a.put({ mode: 'call', bars: 'quiet' })
  await clock.wait(700)

  // You speak
  a.put({ bars: 'mic', showMine: true, mine: 1 })
  for (let i = 2; i <= words(MINE); i++) {
    await clock.wait(170)
    a.put({ mine: i })
  }
  await clock.wait(500)
  a.put({ bars: 'thinking', thinking: true })
  await clock.wait(700)

  // The voice answers
  a.mark('answer')
  a.put({ bars: 'speaking', thinking: false, showTheirs: true, theirs: 1 })
  for (let i = 2; i <= words(THEIRS); i++) {
    await clock.wait(190)
    a.put({ theirs: i })
  }
  await clock.wait(500)
  // and the chat gets to work while you listen
  a.mark('working')
  a.put({ bars: 'working', working: true })
  await clock.wait(2600)
}

function islandBox(s: S) {
  switch (s.mode) {
    case 'idle': return NOTCH
    case 'chooser': return chooserBox(2)
    case 'dialing': return dialBox()
    case 'call': return callBox(true)
  }
}

/** The chat being called: an AI chat app, its sidebar of chats, the last exchange. */
function ChatWindow({ compact, W }: { compact: boolean; W: number }) {
  const thread = (
    <div className="sc-chat">
      {!compact && (
      <div className="sc-chat__earlier">
        <span className="sc-chat__me sc-chat__me--bars">
          <Bar w={150} h={6} tone={1} />
        </span>
        <span className="sc-chat__ai">
          <Bar w="92%" h={6} tone={2} />
          <Bar w="84%" h={6} tone={2} />
          <Bar w="60%" h={6} tone={2} />
        </span>
      </div>
      )}
      <span className="sc-chat__me">Wait for my call.</span>
      <span className="sc-chat__ai sc-chat__ai--real">I’m listening. Call me from the notch whenever you’re ready.</span>
      <span className="sc-chat__composer">
        <span>Reply…</span>
      </span>
    </div>
  )
  if (compact) {
    return (
      <Window className="sc-hero__window" title="Trip to Lisbon" style={{ left: 18, top: 232, width: W - 36, height: 400 }}>
        {thread}
      </Window>
    )
  }
  return (
    <Window
      className="sc-hero__window"
      title="Trip to Lisbon"
      sidebarWidth={190}
      sidebar={
        <div className="sc-chats">
          <span className="sc-chats__new">
            <Bar w={64} h={6} tone={3} />
          </span>
          <span className="sc-chats__row" data-selected>Trip to Lisbon</span>
          {[96, 70, 112, 84, 58, 90].map((w, i) => (
            <span key={i} className="sc-chats__row">
              <Bar w={w} h={6} tone={2} />
            </span>
          ))}
        </div>
      }
      style={{ left: 120, top: 232, width: 720, height: 400 }}
    >
      {thread}
    </Window>
  )
}

export default function CallScene() {
  return (
    <Stage<S>
      width={960}
      height={500}
      compact={{ below: 720, width: 358, height: 430 }}
      initial={START}
      poster={POSTER}
      script={script}
      play="once"
      cursor={{ at: { wide: { x: 760, y: 330 }, compact: { x: 300, y: 300 } }, style: 'real' }}
      className="sc sc-call"
    >
      {(s, _rect, layout) => {
        const compact = layout === 'compact'
        // The phone column shows the same screen a little smaller, so the chooser fits
        const scale = compact ? 0.86 : 1
        const W = compact ? Math.round(358 / scale) : 960
        const cx = W / 2
        const box = islandBox(s)
        return (
          <div className="sc-scale" style={{ width: W, height: compact ? 430 / scale : 500, scale: String(scale) }}>
            <Screen width={W} glyph={s.glyph ? 'call' : 'idle'}>
              <ChatWindow compact={compact} W={W} />

              <Island cx={cx} box={box}>
                <Chooser chats={CHATS} on={s.mode === 'chooser'} />
                <Dialing on={s.mode === 'dialing'} />
                <CallStrip secs={s.secs} bars={s.bars} on={s.mode === 'call'} open />
                <Tiles camera={false} on={s.mode === 'call'} />
              </Island>

              <Captions
                cx={cx}
                top={callBox(true).h + 4}
                width={compact ? 330 : 320}
                lines={[
                  { kind: 'mine', id: 'mine', text: <Words text={MINE} count={s.mine} />, show: s.showMine },
                  { kind: 'thinking', id: 'thinking', show: s.thinking },
                  { kind: 'theirs', id: 'theirs', text: <Words text={THEIRS} count={s.theirs} />, show: s.showTheirs },
                  { kind: 'working', id: 'working', text: WORK, show: s.working },
                ]}
              />
            </Screen>
          </div>
        )
      }}
    </Stage>
  )
}
