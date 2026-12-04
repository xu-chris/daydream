import { useEffect, useRef, useState, type ReactNode } from 'react'
import { DownloadSimple } from '@phosphor-icons/react'
import { useReducedMotion } from './kit/reduced-motion'

// Set by the Pages workflow from the latest release; absent while developing
export const VERSION = import.meta.env.VITE_DAYDREAM_VERSION as string | undefined

/** The download, and where to go once it's done. */
export function Download({ start = true }: { start?: boolean }) {
  return (
    <div className="download">
      <a className="download__button" href="./Daydream.dmg" download>
        <span className="download__label">
          <DownloadSimple weight="bold" />
          Download
        </span>
        <em>{VERSION ? `Version ${VERSION} for Mac` : 'For Mac'}</em>
      </a>
      {start && (
        <a className="download__start" href="getting-started.html">
          Getting started
        </a>
      )}
      <p className="download__needs">Requires macOS 26 Tahoe or later and an assistant like Claude Code, Codex or Cursor.</p>
    </div>
  )
}

/**
 * A picture of Daydream's island, taken from the app. The pictures are taken
 * at twice their size on a grey ground, square at the top where the island
 * meets the screen's edge. The island ends three pixels above the picture's
 * foot and its corners are continuous curves about 70 pixels deep, so the
 * foot is cut off and the corners rounded just inside the island's own.
 */
export function IslandShot({ src, w, h, alt, className }: { src: string; w: number; h: number; alt: string; className?: string }) {
  const corner = 70
  const tall = h - 3
  const x = `${(corner / w) * 100}%`
  const y = `${(corner / tall) * 100}%`
  return (
    <img
      className={`shot shot--island ${className ?? ''}`}
      src={src}
      width={w / 2}
      height={tall / 2}
      alt={alt}
      loading="lazy"
      style={{
        aspectRatio: `${w} / ${tall}`,
        objectFit: 'cover',
        objectPosition: 'top',
        borderRadius: `0 0 ${x} ${x} / 0 0 ${y} ${y}`,
      }}
    />
  )
}

/** A picture of one of Daydream's windows, taken from the app. */
export function WindowShot({ src, w, h, alt, className }: { src: string; w: number; h: number; alt: string; className?: string }) {
  return <img className={`shot shot--window ${className ?? ''}`} src={src} width={w} height={h} alt={alt} loading="lazy" />
}

/** A white card with a small title, like a window the assistant drew into. */
export function Paper({ title, children, className }: { title: string; children: ReactNode; className?: string }) {
  return (
    <div className={`paper ${className ?? ''}`}>
      <span className="paper__title">{title}</span>
      {children}
    </div>
  )
}

/** The bar along the top of every page: the name, and where else to go. */
export function Bar({ children }: { children?: ReactNode }) {
  return (
    <nav className="bar" aria-label="Daydream">
      <a className="bar__home" href="./">
        <img src="icon.png" alt="" width={40} height={40} />
        Daydream
      </a>
      {children}
    </nav>
  )
}

/** The page's foot, shared by every page. */
export function Foot() {
  return (
    <footer className="foot">
      <img src="icon.png" alt="" width={40} height={40} />
      <p>Daydream for macOS</p>
      <nav className="foot__links" aria-label="More">
        <a href="getting-started.html">Getting started</a>
        <a href="policies.html">Policies</a>
      </nav>
      <p className="foot__made">
        Created with <span role="img" aria-label="love">💙</span> by <a href="https://chrisxu.me">Chris Xu</a>
      </p>
    </footer>
  )
}

/**
 * One thing Daydream does: the words on one side; on the other, a panel in
 * which a large view of it lies back and runs off the edge, with the detail
 * the words explain in front. With `notch`, the view is the island, hanging
 * from the panel's top edge as it hangs from the notch.
 */
export function Feature({
  flip = false, notch = false, title, words, backdrop, inset, caption,
}: {
  flip?: boolean
  notch?: boolean
  title: string
  words: ReactNode
  backdrop?: ReactNode
  inset: ReactNode
  caption?: string
}) {
  return (
    <section className={`section feature${flip ? ' feature--flip' : ''}`}>
      <div className="feature__words">
        <h2>{title}</h2>
        <p className="feature__text">{words}</p>
      </div>
      <div className={`panel feature__stage${notch ? ' feature__stage--notch' : ''}`}>
        {backdrop && (
          <div className="feature__backdrop" aria-hidden>
            {backdrop}
          </div>
        )}
        <div className="feature__inset" data-ss-fill>
          {inset}
          {caption && <p className="feature__caption">{caption}</p>}
        </div>
      </div>
    </section>
  )
}

export type Slide = { content: ReactNode; caption: string; seconds: number }

/**
 * A few views of one thing, one at a time, with a dot for each. While in
 * view it moves on by itself, each view staying as long as it needs; once
 * the visitor picks a dot, it stays where they put it. A view is mounted
 * afresh when it comes up, so a scene in it plays from the start.
 */
export function Slides({ slides, label }: { slides: Slide[]; label: string }) {
  const [index, setIndex] = useState(0)
  const [chosen, setChosen] = useState(false)
  const [visible, setVisible] = useState(false)
  const [held, setHeld] = useState(false)
  const reduced = useReducedMotion()
  const root = useRef<HTMLDivElement>(null)

  useEffect(() => {
    const node = root.current
    if (!node) return
    const watch = new IntersectionObserver(([entry]) => setVisible(entry.isIntersecting), { threshold: 0.5 })
    watch.observe(node)
    return () => watch.disconnect()
  }, [])

  useEffect(() => {
    if (chosen || held || !visible || reduced) return
    const next = window.setTimeout(() => setIndex(i => (i + 1) % slides.length), slides[index].seconds * 1000)
    return () => window.clearTimeout(next)
  }, [index, chosen, held, visible, reduced, slides])

  return (
    <div
      ref={root}
      className="slides"
      role="group"
      aria-roledescription="carousel"
      aria-label={label}
      onPointerEnter={() => setHeld(true)}
      onPointerLeave={() => setHeld(false)}
      onFocus={() => setHeld(true)}
      onBlur={() => setHeld(false)}
    >
      <div className="slides__view">
        <div key={index} className="slides__slide">
          {slides[index].content}
        </div>
      </div>
      <p className="feature__caption" aria-live="polite">
        {slides[index].caption}
      </p>
      <div className="slides__dots">
        {slides.map((slide, i) => (
          <button
            key={i}
            type="button"
            className="slides__dot"
            aria-label={slide.caption}
            aria-current={i === index ? 'true' : undefined}
            onClick={() => {
              setChosen(true)
              setIndex(i)
            }}
          />
        ))}
      </div>
    </div>
  )
}

export type Logo = { name: string; file: string }

/** The assistants Daydream sets up, each by its own mark and name. */
export function Logos({ logos }: { logos: Logo[] }) {
  const row = (hidden: boolean) => (
    <ul aria-hidden={hidden || undefined} aria-label={hidden ? undefined : 'Assistants Daydream sets up'}>
      {logos.map(logo => (
        <li key={logo.file}>
          <img src={`logos/${logo.file}.svg`} alt="" width={24} height={24} />
          {logo.name}
        </li>
      ))}
    </ul>
  )
  // The row twice over, so that it can drift without an end
  return (
    <div className="logos">
      {row(false)}
      {row(true)}
    </div>
  )
}
