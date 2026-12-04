import type { ReactNode } from 'react'
import { Camera, Microphone, PhoneCall } from '@phosphor-icons/react'
import { Bar, Download, Foot, IslandShot } from './parts'

/** One step: its number and what to do on one side, what Daydream shows you then on the other. */
function Step({ n, title, children, shots }: { n: number; title: string; children: ReactNode; shots: ReactNode }) {
  return (
    <section className="section step">
      <div>
        <p className="step__number">
          <span className="visually-hidden">Step </span>
          {n}
        </p>
        <h2>{title}</h2>
        {children}
      </div>
      <div className="step__shots">{shots}</div>
    </section>
  )
}

/** A panel with Daydream's island hanging from its top edge, as the island hangs from the notch. */
function Notch({ children }: { children: ReactNode }) {
  return <div className="panel panel--notch">{children}</div>
}

const TIPS: { title: string; text: string }[] = [
  { title: 'German or English', text: 'Pick the language you speak under Settings › General. Daydream hears one language at a time.' },
  { title: 'Sharper ears', text: 'Under Who hears you, download Nemotron, which hears you live, or Whisper, the most accurate. Both run on your Mac.' },
  { title: 'Cut in', text: 'With Let me interrupt on, the voice stops as soon as you start to speak, as a person would.' },
  { title: 'A voice you like', text: 'Settings › Voice reads replies in your Mac’s own voice, or in a German and an English voice you choose.' },
  { title: 'Any other MCP client', text: 'Settings › Assistants lists the rest. Copy Entry gives you what to paste into your client’s MCP settings.' },
  { title: 'Ask for a call', text: 'Ask your assistant to call you when it’s done or needs you. Daydream rings in the notch.' },
]

export default function GettingStarted() {
  return (
    <div className="page">
      <header className="start-head">
        <Bar>
          <a className="bar__download" href="./Daydream.dmg" download>
            Download
          </a>
        </Bar>
        <h1>Getting started</h1>
        <p className="head__intro">
          From the download to your first call in a few minutes: what Daydream asks of you, and why.
        </p>
      </header>

      <main>
        <Step
          n={1}
          title="Install Daydream"
          shots={<Notch><IslandShot src="shots/welcome-hello.jpg" w={812} h={356} alt="Daydream’s welcome around the notch: “Hello. I’m Daydream. Call your AI assistant and talk things through.”" /></Notch>}
        >
          <p className="step__text">
            Open <strong>Daydream.dmg</strong>, drag Daydream into your Applications folder and open it from there. It
            says hello around the notch, and from then on lives in the menu bar.
          </p>
          <p className="step__text">It needs macOS 26 Tahoe or later.</p>
        </Step>

        <Step
          n={2}
          title="Let it hear you"
          shots={
            <>
              <Notch>
                <IslandShot src="shots/welcome-voice.jpg" w={812} h={336} alt="“First, your voice. I listen while we are on a call. What you say is turned into text here on your Mac.” Buttons: Later, Allow Microphone." />
              </Notch>
              <Notch>
                <IslandShot src="shots/welcome-camera.jpg" w={812} h={336} alt="“Sketches and paper. With the camera I see what you draw and point at, only while we are on a call.” Buttons: Later, Allow Camera." />
              </Notch>
            </>
          }
        >
          <p className="step__text">
            Allow the <strong>microphone</strong>. Daydream listens only while you’re on a call, and turns what you say
            into text right on your Mac.
          </p>
          <p className="step__text">
            Allow the <strong>camera</strong> when you’d like to show paper. It’s on only during a call, and you can
            allow it later.
          </p>
        </Step>

        <Step
          n={3}
          title="Connect your assistant"
          shots={<Notch><IslandShot src="shots/welcome-assistant.jpg" w={812} h={544} alt="“Who is on the other end? Connect the assistant you work with.” Claude and Codex, each with a Connect button." /></Notch>}
        >
          <p className="step__text">
            Daydream lists the assistants it finds on your Mac: Claude, Claude Code, Codex, Cursor and more. Click{' '}
            <strong>Connect</strong> beside yours, then restart it if it was open, so it picks Daydream up.
          </p>
          <p className="step__text">
            Using another app? Any assistant that speaks MCP works; you’ll find its entry under Settings › Assistants.
          </p>
        </Step>

        <Step
          n={4}
          title="Make your first call"
          shots={<Notch><IslandShot src="shots/welcome-set.jpg" w={812} h={336} alt="“You’re set. I live in the menu bar. Click my icon to call, or try it right now.” Buttons: Done, Try a Call." /></Notch>}
        >
          <p className="step__text">
            In your assistant’s chat, ask it to <strong>wait for your call</strong>. The chat then shows up in
            Daydream’s menu: click Daydream’s icon in the menu bar and pick it.
          </p>
          <p className="step__text">
            It works the other way round too: ask your assistant to call you, and Daydream rings in the notch.
          </p>
        </Step>

        <Step
          n={5}
          title="Talk, sketch, point"
          shots={
            <div className="panel step__panel">
            <div className="paper step__card">
              <span className="paper__title">On a call</span>
              <ul className="step__list">
                <li>
                  <Microphone />
                  Talk as you would to a colleague. The island shows when it’s your turn.
                </li>
                <li>
                  <Camera />
                  Hold paper under the camera, point and say “here”.
                </li>
                <li>
                  <PhoneCall />
                  To hang up, click the red phone in the island.
                </li>
              </ul>
            </div>
            </div>
          }
        >
          <p className="step__text">
            Say what you mean the way you would across a table. Every “here” and “there” sends your assistant a picture
            of the spot you mean, on paper or on screen, and it talks it through with you while it works.
          </p>
        </Step>

        <section className="section tips-band">
          <h2>A few things to try</h2>
          <ul className="tips">
            {TIPS.map(tip => (
              <li key={tip.title}>
                <h3>{tip.title}</h3>
                <p>{tip.text}</p>
              </li>
            ))}
          </ul>
        </section>

        <section className="section closing">
          <img src="icon.png" alt="" width={128} height={128} />
          <h2>Download Daydream</h2>
          <Download start={false} />
        </section>
      </main>

      <Foot />
    </div>
  )
}
