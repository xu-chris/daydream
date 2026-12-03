import { Fragment, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import { ChatsCircle, DotsThree, Microphone, MicrophoneSlash, Phone, PhoneDisconnect, Screencast, VideoCamera, Waveform, X } from '@phosphor-icons/react'
import { Bar } from '../kit'
import './daydream.css'

// The parts of Daydream every scene shares, drawn from the app's own sizes
// (Sources/Daydream/Island): the top of a Mac's screen with its menu bar and
// notch, and the black island that grows out of the notch.
//
// Units are macOS points, shown 1:1. The menu bar and the notch are 30 high.
// The island is one black shape whose box springs between presentations the
// way the app's does (critically damped, response 0.36s); what is inside it is
// a separate layer that fades in once the shape is most of the way there, so
// nothing in it ever stretches.

export const BAR_H = 30
export const NOTCH_W = 180

/** The app's colours (Theme in NotchShape.swift). */
export const C = {
  accept: '#33c76b',
  hangUp: '#ed453d',
  mine: '#0a7afa',
  theirs: '#3d3d3d',
}

/** A critically damped spring as a CSS linear() easing: SwiftUI's .spring(response:, dampingFraction: 1). */
function spring(response: number, ms: number, n = 40) {
  const w = (2 * Math.PI) / response
  const pts: string[] = []
  for (let i = 0; i <= n; i++) {
    const t = (i / n) * (ms / 1000)
    pts.push(i === n ? '1' : (1 - Math.exp(-w * t) * (1 + w * t)).toFixed(4))
  }
  return `linear(${pts.join(', ')})`
}
export const ISLAND_EASE = spring(0.36, 560)

// ---------------------------------------------------------------- the screen

/** Daydream's mark: the four level bars of a call (MenuBarIcon.swift). On a call it sits knocked out of a tile. */
export function Glyph({ onCall = false, size = 18 }: { onCall?: boolean; size?: number }) {
  const heights = onCall ? [4.5, 8, 11, 6.5] : [5.5, 10, 14, 8]
  const width = onCall ? 2 : 2.5
  const pitch = onCall ? 3.3 : 4.2
  const bars = heights.map((h, i) => {
    const x = 9 + (i - 1.5) * pitch - width / 2
    return <rect key={i} x={x} y={9 - h / 2} width={width} height={h} rx={width / 2} />
  })
  return (
    <svg className="dd-glyph" width={size} height={size} viewBox="0 0 18 18" aria-hidden>
      {onCall ? (
        <>
          <mask id="dd-glyph-cut">
            <rect width="18" height="18" rx="4.5" fill="#fff" />
            <g fill="#000">{bars}</g>
          </mask>
          <rect width="18" height="18" rx="4.5" fill="currentColor" mask="url(#dd-glyph-cut)" />
        </>
      ) : (
        <g fill="currentColor">{bars}</g>
      )}
    </svg>
  )
}

/** The top of a Mac's screen: wallpaper, menu bar, notch. Scenes put the island and windows inside. */
export function Screen({ width, glyph = 'idle', children }: { width: number; glyph?: 'idle' | 'call'; children?: ReactNode }) {
  return (
    <div className="dd-screen" style={{ width }}>
      <div className="dd-menubar">
        <span className="dd-menubar__menus">
          <Bar w={30} h={7} tone={2} />
          <Bar w={22} h={6} tone={3} />
          <Bar w={26} h={6} tone={3} />
          <Bar w={20} h={6} tone={3} />
        </span>
        <span className="dd-menubar__status">
          <Bar w={16} h={6} tone={3} />
          <Bar w={22} h={6} tone={3} />
          <span className="dd-menubar__item" data-target="glyph" data-on={glyph === 'call' || undefined}>
            <Glyph onCall={glyph === 'call'} />
          </span>
          {/* On a narrow screen the open island covers it, and only its last digits would peek out */}
          {width >= 430 && <span className="dd-menubar__clock">Tue 9:41</span>}
        </span>
      </div>
      {children}
    </div>
  )
}

// ---------------------------------------------------------------- the island

/** The island's size. It always grows evenly around the notch, which stays in the middle of the screen. */
export type Box = { w: number; h: number; r: number }
export const NOTCH: Box = { w: NOTCH_W, h: BAR_H, r: 9 }

/** Space between the island's edge and its top row (NotchModel.stripPadding). */
export const stripPad = (open: boolean) => 7 + (open ? 16 : 8)

/**
 * The island: a black shape and, above it, its content.
 *
 * The shape springs between boxes; when it shrinks it waits a beat, so its
 * content has faded before the edge passes. The content is not inside the
 * shape: it sits in a fixed frame centred on the notch, each item at the place
 * it has in its own presentation (`at`), so nothing in it moves while the
 * shape changes size.
 */
export const FRAME_W = 420

export function Island({ cx, box, children }: { cx: number; box: Box; children?: ReactNode }) {
  const last = useRef({ box, grow: true })
  if (last.current.box !== box) {
    const grow = box.w * box.h >= last.current.box.w * last.current.box.h
    last.current = { box, grow }
  }
  const style: CSSProperties = {
    left: cx - box.w / 2,
    width: box.w,
    height: box.h,
    borderBottomLeftRadius: box.r,
    borderBottomRightRadius: box.r,
    transitionTimingFunction: ISLAND_EASE,
    transitionDelay: last.current.grow ? '0ms' : '110ms',
  }
  return (
    <>
      <div className="dd-island" style={style} data-target="island" />
      <div className="dd-island-frame" style={{ left: cx - FRAME_W / 2, width: FRAME_W }}>
        {children}
      </div>
    </>
  )
}

/** Where `x` (from the left edge of `box`) is in the island's content frame. */
export const at = (box: Box, x = 0) => (FRAME_W - box.w) / 2 + x

/** Something in the island that fades in once the shape is mostly there, and out before it shrinks. */
export function Item({ on, children, className, style }: { on: boolean; children: ReactNode; className?: string; style?: CSSProperties }) {
  return (
    <div className={`dd-item ${className ?? ''}`} data-on={on || undefined} style={style}>
      {children}
    </div>
  )
}

/** The four bars beside the notch. Each mode moves the same calm bump differently (LevelBars.swift). */
export type BarsMode = 'quiet' | 'mic' | 'speaking' | 'thinking' | 'working'
export function LevelBars({ mode, scale = 1 }: { mode: BarsMode; scale?: number }) {
  return (
    <span className="dd-bars" data-mode={mode} style={{ scale: String(scale) }} aria-hidden>
      {[0, 1, 2, 3].map(i => (
        <span key={i} className="dd-bars__bar" style={{ ['--i' as string]: i }} />
      ))}
    </span>
  )
}

/** A small rounded control beside the notch (StripButton). */
export function StripButton({ kind, target, wide }: { kind: 'mute' | 'muted' | 'leave' | 'close' | 'camera'; target?: string; wide?: boolean }) {
  const icon = {
    mute: <Microphone weight="fill" size={13} />,
    muted: <MicrophoneSlash weight="fill" size={13} />,
    leave: <PhoneDisconnect weight="fill" size={14} />,
    close: <X weight="bold" size={12} />,
    camera: <VideoCamera weight="fill" size={13} />,
  }[kind]
  return (
    <span className="dd-strip-btn" data-kind={kind} data-wide={wide || undefined} data-target={target} data-cursor="pointer">
      {icon}
    </span>
  )
}

/** The left side of the strip during a call: a red dot, the time, the bars (CallStatus). */
export function CallStatus({ secs, bars }: { secs: number; bars: BarsMode }) {
  const m = Math.floor(secs / 60)
  const s = String(secs % 60).padStart(2, '0')
  return (
    <span className="dd-status">
      <span className="dd-status__dot" />
      <span className="dd-status__time">
        {m}:{s}
      </span>
      <LevelBars mode={bars} />
    </span>
  )
}

/** Widths of the strip's two sides during a call, as NotchModel.ears measures them. */
export const EARS = { left: 64, right: 60 }
/** Each side of the closed strip gets the wider ear's room, so the island stays centred on the notch */
const EAR = Math.max(EARS.left, EARS.right)

/** The island's box for a call: the closed strip, or open with its row of tiles (and the camera). */
export function callBox(open: boolean, preview = 0): Box {
  const pad = stripPad(open)
  const w = NOTCH_W + 8 + 2 * EAR + 2 * pad
  const h = BAR_H + (open ? 6 + 44 + (preview ? 8 + preview : 0) + 16 : 0)
  return { w, h, r: open ? 31 : 12 }
}

/** The strip during a call: status on the left of the notch, mute and leave on the right while closed. */
export function CallStrip({ secs, bars, on, open = false, muted = false }: { secs: number; bars: BarsMode; on: boolean; open?: boolean; muted?: boolean }) {
  const box = callBox(open)
  const closed = callBox(false)
  return (
    <>
      <Item on={on} className="dd-ear" style={{ left: 0, transform: `translateX(${at(box, stripPad(open))}px)`, transitionTimingFunction: ISLAND_EASE }}>
        <CallStatus secs={secs} bars={bars} />
      </Item>
      <Item on={on && !open} className="dd-ear" style={{ left: at(closed, closed.w - stripPad(false) - EARS.right) }}>
        <span className="dd-strip-row">
          <StripButton kind={muted ? 'muted' : 'mute'} />
          <StripButton kind="leave" target="leave" />
        </span>
      </Item>
      {/* The strip itself opens and closes the island */}
      <span className="dd-strip-hit" data-target="strip" data-cursor="pointer" style={{ left: at(box), width: box.w }} />
    </>
  )
}

/** Each tile is an even width, so its 16px icon sits on whole pixels; the row is centred in the island */
const TILE_W = Math.floor((callBox(true).w - 2 * stripPad(true) - 3 * 8) / 8) * 2
const TILES_W = 4 * TILE_W + 3 * 8

/** The camera picture in the open island: as wide as the tiles, 3:2 like the desk camera's view. */
export const PREVIEW = { w: callBox(true).w - 2 * stripPad(true), h: 210 }

/** The camera picture below the tiles, with the bright frame that flashes each time something is captured (CaptureFlash). */
export function CameraView({ on, shots, children }: { on: boolean; shots: number; children: ReactNode }) {
  const box = callBox(true, PREVIEW.h)
  return (
    <Item on={on} className="dd-preview" style={{ left: at(box, (box.w - PREVIEW.w) / 2), top: BAR_H + 6 + 44 + 8, width: PREVIEW.w, height: PREVIEW.h }}>
      {children}
      <span key={shots} className="dd-flash" data-lit={shots > 0 || undefined} />
    </Item>
  )
}

/** The row of tiles in the open island (TileButton): camera, screen, mute, leave. */
export function Tiles({ camera, on }: { camera: boolean; on: boolean }) {
  const box = callBox(true)
  return (
    <Item on={on} className="dd-tiles" style={{ left: at(box, (box.w - TILES_W) / 2), width: TILES_W, top: BAR_H + 6 }}>
      <span className="dd-tile" data-on={camera || undefined} data-target="camera" data-cursor="pointer">
        <VideoCamera weight="fill" size={16} />
      </span>
      <span className="dd-tile">
        <Screencast weight="fill" size={16} />
      </span>
      <span className="dd-tile" data-on>
        <Microphone weight="fill" size={16} />
      </span>
      <span className="dd-tile" data-tint data-target="leave-tile" data-cursor="pointer">
        <PhoneDisconnect weight="fill" size={16} />
      </span>
    </Item>
  )
}

// ---------------------------------------------------------------- choosing whom to call

export type Chat = { title: string; detail: string; target?: string; voice?: boolean }

export const CHOOSER_W = 372

/** Height of the chooser's island for `rows` chats plus "Just the voice" (NotchModel.chooserHeight). */
export function chooserBox(rows: number): Box {
  const h = BAR_H + 6 + 17 + 10 + rows * 44 + rows * 6 + 44 + 16
  return { w: CHOOSER_W, h, r: 31 }
}

export function Chooser({ chats, on, pressed }: { chats: Chat[]; on: boolean; pressed?: string }) {
  const box = chooserBox(chats.length - 1)
  return (
    <Item on={on} className="dd-chooser" style={{ top: BAR_H + 6, left: at(box, 23), width: CHOOSER_W - 46 }}>
      <div className="dd-chooser__title">Who do you want to call?</div>
      <div className="dd-chooser__rows">
        {chats.map(chat => (
          <span
            key={chat.title}
            className="dd-row"
            data-quiet={chat.voice || undefined}
            data-target={chat.target}
            data-cursor="pointer"
            data-pressed={pressed === chat.target || undefined}
          >
            <span className="dd-row__icon">{chat.voice ? <Waveform weight="bold" size={16} /> : <ChatsCircle weight="fill" size={16} />}</span>
            <span className="dd-row__words">
              <span className="dd-row__title">{chat.title}</span>
              <span className="dd-row__detail">{chat.detail}</span>
            </span>
            <span className="dd-row__call">
              <Phone weight="fill" size={12} />
            </span>
          </span>
        ))}
      </div>
    </Item>
  )
}

/** Each side of the ringing strip: room for "Calling…" on the left and cancel on the right. Even, so the icon never lands on a half pixel as it scales in. */
const DIAL_W = 72

export function dialBox(): Box {
  return { w: NOTCH_W + 8 + 2 * DIAL_W + 2 * stripPad(false), h: BAR_H, r: 12 }
}

/** While it rings: a pulsing green handset and "Calling…" on the left, cancel on the right. */

export function Dialing({ on }: { on: boolean }) {
  const box = dialBox()
  const pad = stripPad(false)
  return (
    <>
      <Item on={on} className="dd-ear" style={{ left: at(box, pad) }}>
        <span className="dd-dial" style={{ width: DIAL_W }}>
          <Phone weight="fill" size={12} className="dd-dial__icon" />
          <span className="dd-dial__label">Calling…</span>
        </span>
      </Item>
      <Item on={on} className="dd-ear" style={{ left: at(box, box.w - pad - 38) }}>
        <StripButton kind="leave" wide />
      </Item>
    </>
  )
}

// ---------------------------------------------------------------- what is being said

export type Line =
  | { kind: 'mine'; text: ReactNode; id: string }
  | { kind: 'theirs'; text: ReactNode; id: string }
  | { kind: 'thinking'; id: string }
  | { kind: 'working'; text: ReactNode; id: string; bars?: BarsMode }

/** The conversation hanging below the island: yours on the right in blue, the voice's in grey. */
export function Captions({ lines, top, cx, width = 300 }: { lines: (Line & { show: boolean })[]; top: number; cx: number; width?: number }) {
  return (
    <div className="dd-captions" style={{ top, left: cx - width / 2, width }}>
      {lines.map(line => (
        <div key={line.id} className="dd-caption-slot" data-show={line.show || undefined} data-kind={line.kind}>
          <div className="dd-caption-slot__inner">
            {line.kind === 'mine' || line.kind === 'theirs' ? (
              <Grow className="dd-bubble" data-kind={line.kind}>
                {line.text}
              </Grow>
            ) : line.kind === 'thinking' ? (
              <span className="dd-bubble dd-bubble--thinking" data-kind="theirs">
                <DotsThree weight="bold" size={18} />
              </span>
            ) : (
              <span className="dd-bubble dd-bubble--working">
                <LevelBars mode={line.bars ?? 'working'} scale={0.8} />
                {line.text}
              </span>
            )}
          </div>
        </div>
      ))}
    </div>
  )
}

/**
 * A bubble that grows with its words instead of jumping: its text is laid out
 * at the width it will have, and the surface eases to that size around it.
 */
function Grow({ children, className, ...rest }: { children: ReactNode; className: string } & Record<`data-${string}`, string>) {
  const inner = useRef<HTMLSpanElement>(null)
  const [size, setSize] = useState<{ w: number; h: number } | null>(null)
  useLayoutEffect(() => {
    const el = inner.current
    if (!el) return
    const w = Math.ceil(el.offsetWidth)
    const h = Math.ceil(el.offsetHeight)
    if (!size || size.w !== w || size.h !== h) setSize({ w, h })
  })
  return (
    <span className={`${className} dd-grow`} {...rest} style={size ? { width: size.w, height: size.h } : undefined}>
      <span ref={inner} className="dd-grow__text">
        {children}
      </span>
    </span>
  )
}

/** What has been said so far; each new word settles in softly where it lands (SoftReveal). */
export function Words({ text, count }: { text: string; count: number }) {
  const words = text.split(' ').slice(0, Math.max(1, count))
  return (
    <>
      {words.map((w, i) => (
        <Fragment key={i}>
          {i > 0 && ' '}
          <span className="dd-word">{w}</span>
        </Fragment>
      ))}
    </>
  )
}
