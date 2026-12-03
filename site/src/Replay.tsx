import { useState, type ReactNode } from 'react'
import { ArrowCounterClockwise } from '@phosphor-icons/react'

/**
 * A scene that plays once when it comes into view, with a button to watch it
 * again: starting it over is mounting it afresh.
 */
export function Replay({ children, label }: { children: ReactNode; label: string }) {
  const [take, setTake] = useState(0)
  return (
    <figure className="replay" aria-label={label}>
      <div key={take}>{children}</div>
      <button type="button" className="replay__button" onClick={() => setTake(t => t + 1)}>
        <ArrowCounterClockwise weight="bold" size={13} />
        Replay
      </button>
    </figure>
  )
}
