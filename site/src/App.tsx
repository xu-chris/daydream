import type { ReactNode } from 'react'
import {
  ArrowsClockwise, ChatCircleDots, ChatsCircle, ClosedCaptioning, Cursor, CursorClick, DeviceMobile,
  Ear, FileText, FlowArrow, HandPointing, LockSimple, Microphone, Notebook, PencilSimple,
  Phone, PhoneIncoming, Ruler, Screencast, Scribble, SpeakerHigh, Sparkle, SquaresFour, Terminal, Translate, Waveform,
} from '@phosphor-icons/react'
import Hero from './scenes/Hero'
import CallScene from './scenes/CallScene'
import PointScene from './scenes/PointScene'
import PrototypeScene from './scenes/PrototypeScene'
import { BoardEdit, Breadboard, Sketch } from './scenes/sketch'
import { Replay } from './Replay'
import { Download, Foot, IslandShot, Logos, Paper, WindowShot, type Logo } from './parts'

// Every chat app Daydream sets up, by the name it shows in its settings
const ASSISTANTS: Logo[] = [
  { name: 'Claude', file: 'claude' },
  { name: 'Claude Code', file: 'claude-code' },
  { name: 'Codex', file: 'codex' },
  { name: 'Cursor', file: 'cursor' },
  { name: 'VS Code', file: 'vscode' },
  { name: 'Windsurf', file: 'windsurf' },
  { name: 'Gemini CLI', file: 'gemini-cli' },
  { name: 'Cline', file: 'cline' },
  { name: 'Zed', file: 'zed' },
  { name: 'LM Studio', file: 'lmstudio' },
  { name: 'JetBrains AI Assistant', file: 'jetbrains' },
  { name: 'Kiro', file: 'kiro' },
  { name: 'GitHub Copilot CLI', file: 'copilot' },
  { name: 'Warp', file: 'warp' },
  { name: 'Cherry Studio', file: 'cherry' },
  { name: 'Goose', file: 'goose' },
  { name: 'OpenCode', file: 'opencode' },
  { name: 'Raycast', file: 'raycast' },
  { name: 'AnythingLLM', file: 'anythingllm' },
]

const MORE: { icon: ReactNode; tint: string; title: string; text: string }[] = [
  { icon: <Translate weight="fill" />, tint: '#0a84ff', title: 'German or English', text: 'Hold your calls in either language, whichever you pick in the settings.' },
  { icon: <SpeakerHigh weight="fill" />, tint: '#ff9f0a', title: 'In your Mac’s own voice', text: 'What your assistant writes back is read out word for word, in the voice you chose for your Mac.' },
  { icon: <Ear weight="fill" />, tint: '#64d2ff', title: 'Sharper ears, if you like', text: 'Download Nemotron or Whisper in the settings, and they hear you in place of the recogniser built into macOS, still on your Mac.' },
  { icon: <Screencast weight="fill" />, tint: '#30b0c7', title: 'Your screen, too', text: 'Share the screen instead of the desk when what you mean is already on it.' },
  { icon: <PhoneIncoming weight="fill" />, tint: '#34c759', title: 'It can call you', text: 'When your assistant needs you, it rings you in the notch. Pick up, or don’t.' },
  { icon: <ClosedCaptioning weight="fill" />, tint: '#5e5ce6', title: 'Read along', text: 'What you say and what you hear appears below the notch, word by word.' },
  { icon: <FileText weight="fill" />, tint: '#8e8e93', title: 'Every call on record', text: 'Finished calls are kept as transcripts on your Mac, for you and your assistant.' },
  { icon: <ArrowsClockwise weight="fill" />, tint: '#ff375f', title: 'Picks itself back up', text: 'If your assistant restarts Daydream mid-call, the call reconnects within seconds.' },
  { icon: <ChatsCircle weight="fill" />, tint: '#bf5af2', title: 'Calls belong to chats', text: 'Each call goes to the chat you picked, so the conversation and the work stay together.' },
]

/** Faint drawings in a band's background, the way a desk collects things. */
function Doodles({ items }: { items: { icon: ReactNode; x: string; y: string; size: number; turn: number }[] }) {
  return (
    <div className="doodles" aria-hidden>
      {items.map((d, i) => (
        <span key={i} style={{ left: d.x, top: d.y, fontSize: d.size, rotate: `${d.turn}deg` }}>
          {d.icon}
        </span>
      ))}
    </div>
  )
}

/** A hand-drawn ring around a word, drawn in once when the page opens. */
function Ring({ children }: { children: ReactNode }) {
  return (
    <em className="ring">
      {children}
      <svg viewBox="0 0 200 80" preserveAspectRatio="none" aria-hidden>
        <path pathLength={1} d="M118 7 C68 1 12 12 8 39 C4 66 62 77 116 73 C168 69 197 54 193 33 C189 13 146 4 82 11" />
      </svg>
    </em>
  )
}

export default function App() {
  return (
    <div className="page">
      <header className="head">
        <Doodles
          items={[
            { icon: <PencilSimple weight="light" />, x: '6%', y: '9%', size: 150, turn: -18 },
            { icon: <Waveform weight="light" />, x: '80%', y: '6%', size: 170, turn: 8 },
            { icon: <Notebook weight="light" />, x: '84%', y: '34%', size: 140, turn: 14 },
            { icon: <Scribble weight="light" />, x: '3%', y: '38%', size: 160, turn: 6 },
          ]}
        />
        <div className="head__text">
          <img className="head__icon" src="icon.png" alt="Daydream’s icon" width={168} height={168} />
          <h1>Daydream</h1>
          <p className="head__tagline">Show your AI what you mean</p>
          <p className="head__intro">
            Hold a <em className="marker">sketch</em> under your MacBook’s camera, point and say <Ring>here</Ring>. Your
            assistant sees the very spot you mean.
          </p>
          <Download />
        </div>
        {/* Beside the words on a desktop, the island alone, a little larger than life (data-ss-fill) */}
        <div className="head__scene" data-ss-fill>
          <Replay label="A call in the notch, the camera on a breadboard sketched on paper. The assistant asks what happens if the payment fails; a finger points at the cart and you say “Then back here, to the cart.”">
            <Hero />
          </Replay>
        </div>
      </header>

      <section className="band band--paper band--a">
        <Doodles
          items={[
            { icon: <Ruler weight="light" />, x: '44%', y: '8%', size: 170, turn: -24 },
            { icon: <HandPointing weight="light" />, x: '2%', y: '62%', size: 150, turn: 12 },
            { icon: <PencilSimple weight="light" />, x: '52%', y: '70%', size: 130, turn: 40 },
          ]}
        />
        <div className="band__split">
          <div className="band__words">
            <h2>Just say “here”</h2>
            <p>
              Sometimes a “here” says more than words or a pointer ever could. Point at the paper the way you would
              across a table: every “here” and “there” captures what your finger is on, so your assistant sees the very
              spot you mean.
            </p>
          </div>
          <div className="still" aria-hidden>
            <div className="still__photo">
              <Sketch finger />
            </div>
            <div className="still__card">
              <span className="still__shot">
                <Sketch finger />
                <span className="still__mark">☞1</span>
              </span>
              <span className="still__said">
                “Then back here <span className="still__ref">☞1</span>, to the cart.”
              </span>
            </div>
          </div>
        </div>
      </section>

      <section className="band band--dusk band--b">
        <Doodles
          items={[
            { icon: <FlowArrow weight="light" />, x: '6%', y: '12%', size: 160, turn: -8 },
            { icon: <Scribble weight="light" />, x: '46%', y: '64%', size: 150, turn: 14 },
          ]}
        />
        <div className="band__split band__split--flip">
          <div className="band__words">
            <h2>Rough in, clean out</h2>
            <p>
              Breadboards, flows, diagrams, a page layout: draw it the quick way, on paper. Your assistant draws it again,
              clean and digital, and asks about what it sees, like a colleague would. What if the payment fails? You
              answer by pointing.
            </p>
          </div>
          <div className="pair" aria-hidden>
            <div className="pair__paper">
              <Sketch finger={false} />
            </div>
            <svg className="pair__arrow" viewBox="0 0 120 70">
              <path d="M10 52 C34 8 84 4 106 44" />
              <path d="M106 34 L106 44 L97.5 39" />
            </svg>
            <div className="pair__board">
              <span className="pair__title">Breadboard</span>
              <Breadboard step={3} declined={false} lit="cart" />
            </div>
            <p className="pair__ask">
              <Waveform weight="bold" />
              Nice flow. What happens if the payment fails?
            </p>
          </div>
        </div>
      </section>

      <section className="band band--sage band--c">
        <Doodles
          items={[
            { icon: <DeviceMobile weight="light" />, x: '44%', y: '10%', size: 150, turn: 10 },
            { icon: <SquaresFour weight="light" />, x: '4%', y: '60%', size: 140, turn: -12 },
          ]}
        />
        <div className="band__split">
          <div className="band__words">
            <h2>From breadboard to prototype</h2>
            <p>
              When the flow is right, ask for a prototype. Your assistant builds one screen for each place on the
              breadboard, so you can click through it while you’re still on the call.
            </p>
          </div>
          <div className="band__scene" data-ss-fill>
            <Paper title="Breadboard" className="paper--large tilt--paper">
              <Breadboard step={3} declined lit="paid" />
            </Paper>
            <Replay label="Asking for a prototype from the breadboard. One screen appears for each place, and the pointer adds a flat white, pays, and gets the order number and the time it will be ready.">
              <PrototypeScene />
            </Replay>
          </div>
        </div>
      </section>

      <section className="band band--teal band--a">
        <Doodles
          items={[
            { icon: <CursorClick weight="light" />, x: '8%', y: '14%', size: 150, turn: -10 },
            { icon: <HandPointing weight="light" />, x: '48%', y: '62%', size: 150, turn: 16 },
          ]}
        />
        <div className="band__split band__split--flip">
          <div className="band__words">
            <h2>Here, there and over there</h2>
            <p>
              Say it the way you would to a colleague or a friend: “Move this here over there, and this here can go.”
              Each “here” and “there” captures the spot your pointer or finger is on, numbered in the order you said
              them, on screen as on paper.
            </p>
          </div>
          <div className="band__scene" data-ss-fill>
            <Paper title="Breadboard" className="paper--large tilt--paper">
              <BoardEdit rings={3} pins moved={false} removed={false} />
            </Paper>
            <Replay label="The pointer moves over a breadboard on screen while you say “Move this here over there, and this here can go.” Each pointing word rings the spot; then pickup time moves to the menu and the ready time is struck out.">
              <PointScene />
            </Replay>
          </div>
        </div>
      </section>

      <section className="band band--sky band--b">
        <Doodles
          items={[
            { icon: <Phone weight="light" />, x: '44%', y: '62%', size: 160, turn: -14 },
            { icon: <Microphone weight="light" />, x: '4%', y: '8%', size: 130, turn: 10 },
            { icon: <Cursor weight="light" />, x: '50%', y: '6%', size: 110, turn: 8 },
          ]}
        />
        <div className="band__split">
          <div className="band__words">
            <h2>Call from the notch</h2>
            <p>
              Click Daydream in the menu bar and pick the chat to call. The call lives around the notch, out of the way
              of your work. Ask your assistant to wait for your call, and it is listening when you ring.
            </p>
          </div>
          <div className="band__scene band__scene--peek" data-ss-fill>
            <IslandShot className="tilt tilt--notch" src="shots/welcome-set.jpg" w={812} h={336} alt="" />
            <Replay label="Clicking Daydream in the menu bar, choosing the chat “Trip to Lisbon”, and asking for a quieter hotel by the river while the chat starts looking.">
              <CallScene />
            </Replay>
          </div>
        </div>
      </section>

      <section className="band band--violet band--c">
        <Doodles
          items={[
            { icon: <ChatCircleDots weight="light" />, x: '5%', y: '14%', size: 170, turn: -10 },
            { icon: <Terminal weight="light" />, x: '80%', y: '52%', size: 150, turn: 12 },
            { icon: <Sparkle weight="light" />, x: '86%', y: '8%', size: 110, turn: 0 },
          ]}
        />
        <div className="band__center">
          <h2>With the assistant you already use</h2>
          <p>
            Daydream speaks MCP, so it works with any assistant that does. You call one of its chats, and that chat
            answers: it hears what you say and show, does the work, and talks back.
          </p>
          <Logos logos={ASSISTANTS} />
          <IslandShot
            className="tilt tilt--assistants"
            src="shots/welcome-assistant.jpg"
            w={812}
            h={544}
            alt="Daydream’s welcome: “Who is on the other end? Connect the assistant you work with.” Claude and Codex, each with a Connect button."
          />
        </div>
      </section>

      <section className="band band--more band--a">
        <div className="more__top">
          <h2>And that’s not all</h2>
          <WindowShot className="tilt tilt--more" src="shots/settings-general.jpg" w={800} h={548} alt="" />
        </div>
        <ul className="more">
          {MORE.map(item => (
            <li key={item.title}>
              <span className="more__tile" style={{ background: item.tint }}>
                {item.icon}
              </span>
              <div>
                <h3>{item.title}</h3>
                <p>{item.text}</p>
              </div>
            </li>
          ))}
        </ul>
      </section>

      <section className="card card--privacy">
        <span className="card__icon">
          <LockSimple weight="fill" />
        </span>
        <div>
          <h2>Yours, on your Mac</h2>
          <p>
            Speech is transcribed on your Mac, and replies are read out by your Mac’s own voices. What you say and
            show goes only to the chat you called. Transcripts stay in your own Library folder.
          </p>
        </div>
      </section>

      <section className="card card--download">
        <img src="icon.png" alt="" width={120} height={120} />
        <h2>Just dream and talk or draw</h2>
        <Download />
      </section>

      <Foot />
    </div>
  )
}
