// A breadboard sketched on paper (Ryan Singer's notation: places underlined,
// what you can do there listed below, arrows to where it leads), seen from
// above by the desk camera, and the finger that points at it. Drawn in a
// 300×200 box (the camera's 3:2), so the same picture serves the live view in
// the island and the still the chat receives. Below it, the clean breadboard
// the assistant draws from it.

/**
 * A hand pointing up, its fingertip at (116, 24): after the silhouette of
 * Phosphor's HandPointing (MIT), with the little finger's knuckle added, so
 * the curled fingers are three beside the index finger, plus the thumb.
 */
const HAND = 'M96 152 V44 A20 20 0 0 1 136 44 V100 A20 20 0 0 1 176 100 V116 A20 20 0 0 1 216 116 V134 A16 16 0 0 1 248 134 V156 C248 202 210 236 160 236 C112 236 82 210 42.68 142 A20 20 0 0 1 77.32 122 L96 152 Z'

/** Where the fingertip rests: on "Cart", the place a failed payment goes back to. */
const TIP = { x: 161, y: 38 }

export function Sketch({ finger, className }: { finger: boolean; className?: string }) {
  return (
    <svg className={`sk ${className ?? ''}`} viewBox="0 0 300 200" preserveAspectRatio="xMidYMid slice" aria-hidden>
      <defs>
        <linearGradient id="sk-desk" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#d7cfc4" />
          <stop offset="1" stopColor="#c4baad" />
        </linearGradient>
        <filter id="sk-soft" x="-20%" y="-20%" width="140%" height="140%">
          <feGaussianBlur stdDeviation="4" />
        </filter>
        <filter id="sk-shadow" x="-30%" y="-30%" width="160%" height="160%">
          <feGaussianBlur stdDeviation="9" />
        </filter>
      </defs>
      <rect width="300" height="200" fill="url(#sk-desk)" />

      {/* The paper, a little askew, and the breadboard on it */}
      <g transform="rotate(-3 150 100)">
        <rect x="46" y="18" width="208" height="172" rx="2" fill="#000" opacity="0.12" filter="url(#sk-soft)" transform="translate(2 4)" />
        <rect x="46" y="16" width="208" height="172" rx="2" fill="#fbfaf7" />
        <g className="sk-hand-text" fill="#2d2d31">
          <text x="62" y="42" fontSize="17">Menu</text>
          <text x="64" y="64" fontSize="13.5">items</text>
          <text x="64" y="82" fontSize="13.5">+ add</text>
          <text x="152" y="42" fontSize="17">Cart</text>
          <text x="154" y="64" fontSize="13.5">items</text>
          <text x="154" y="82" fontSize="13.5">Pay</text>
          <text x="62" y="146" fontSize="17">Paid</text>
          <text x="64" y="166" fontSize="13.5">order #</text>
          <text x="64" y="183" fontSize="13.5">ready at</text>
        </g>
        <g fill="none" stroke="#2d2d31" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
          {/* places are underlined */}
          <path d="M60 47 q20 -1.5 40 0.5 M150 47 q18 1 37 -0.5 M60 151 q17 -1 35 0.5" />
          {/* + add leads to the cart */}
          <path d="M98 78 q24 0 28 -18 q4 -16 20 -19" />
          <path d="M139 36 l7 5 l-8 3.5" />
          {/* Pay leads to paid */}
          <path d="M158 87 q-2 30 -28 42 q-14 6 -28 8" />
          <path d="M109 133 l-7 4 l7.5 3.5" />
        </g>
      </g>

      {/* The hand, coming in from the bottom right out of a sleeve */}
      <g transform={`translate(${TIP.x} ${TIP.y}) rotate(-30)`}>
        <g className="sk-hand" data-on={finger || undefined}>
          <g transform="scale(0.36) translate(-116 -24)">
            <g opacity="0.2" filter="url(#sk-shadow)" transform="translate(14 18)">
              <rect x="96" y="200" width="150" height="420" rx="30" />
              <path d={HAND} />
            </g>
            <rect x="96" y="200" width="150" height="420" rx="30" fill="#59627a" />
            <path d={HAND} fill="#f0c3a0" stroke="#c48a63" strokeWidth="5" strokeLinejoin="round" />
            <rect x="104" y="30" width="24" height="30" rx="12" fill="#f8dccb" />
          </g>
        </g>
      </g>
    </svg>
  )
}

/**
 * The breadboard the assistant draws from the sketch: the same places and
 * arrows, set clean. `step` is how much of it is drawn; `declined` adds the
 * answer to its question, pointed at on the paper: a failed payment goes back
 * to the cart.
 */
export type Place = 'menu' | 'cart' | 'paid'
const PLACE_BOX: Record<Place, { x: number; y: number; width: number; height: number }> = {
  menu: { x: 0, y: 4, width: 96, height: 72 },
  cart: { x: 122, y: 4, width: 58, height: 72 },
  paid: { x: 0, y: 128, width: 96, height: 72 },
}

export function Breadboard({ step, declined, lit }: { step: number; declined: boolean; lit?: Place }) {
  return (
    <svg className="bb" viewBox="0 0 228 202" aria-hidden>
      {(Object.keys(PLACE_BOX) as Place[]).map(p => (
        <rect key={p} className="bb-lit" data-on={lit === p || undefined} rx="7" {...PLACE_BOX[p]} />
      ))}
      <g className="bb-in" data-on={step >= 1 || undefined}>
        <text className="bb-place" x="6" y="22">Menu</text>
        <path className="bb-rule" d="M6 29 h50" />
        <text x="6" y="50">Items</text>
        <text x="6" y="68">Add to order</text>
      </g>
      <g className="bb-in" data-on={step >= 2 || undefined}>
        <path className="bb-arrow" pathLength={1} d="M86 64 C106 64 104 18 122 18" />
        <path className="bb-head" d="M116 13.5 l7 4.5 l-7 4.5" />
        <text className="bb-place" x="128" y="22">Cart</text>
        <path className="bb-rule" d="M128 29 h40" />
        <text x="128" y="50">Items</text>
        <text x="128" y="68">Pay</text>
      </g>
      <g className="bb-in" data-on={step >= 3 || undefined}>
        <path className="bb-arrow" pathLength={1} d="M140 74 C140 112 82 98 46 124" />
        <path className="bb-head" d="M48 117.5 l-4 8 l8.5 -0.5" />
        <text className="bb-place" x="6" y="146">Paid</text>
        <path className="bb-rule" d="M6 153 h36" />
        <text x="6" y="174">Order number</text>
        <text x="6" y="192">Ready at</text>
      </g>
      <g className="bb-in bb-answer" data-on={declined || undefined}>
        <path className="bb-arrow" pathLength={1} d="M156 64 C198 64 200 18 168 18" />
        <path className="bb-head" d="M174 13.5 l-7 4.5 l7 4.5" />
        <text className="bb-note" x="226" y="88" textAnchor="end">
          declined <tspan className="bb-ref">☞1</tspan>
        </text>
      </g>
    </svg>
  )
}

/** Where each pointing word landed in the edit scene, in the board's own units: the pointer, and its ring. */
export const SPOTS = [
  { x: 160, y: 64 }, // "this here": pickup time, in the cart
  { x: 40, y: 46 }, // "over there": the top of the menu
  { x: 29, y: 206 }, // "this here": ready at, in paid
]

/** The numbered mark each one leaves, in the margin beside what it pointed at, so it covers no words. */
const PINS = [
  { x: 119, y: 64 },
  { x: -5, y: 46 },
  { x: -5, y: 206 },
]

/**
 * The breadboard being edited by pointing at it on screen: each "here" and
 * "there" rings where the pointer is and leaves a numbered spot; then pickup
 * time moves from the cart to the top of the menu, and "Ready at" goes.
 */
export function BoardEdit({ rings, pins, moved, removed }: { rings: number; pins: boolean; moved: boolean; removed: boolean }) {
  return (
    <svg className="bb bb--edit" viewBox="-14 0 242 222" aria-hidden>
      <defs>
        <filter id="bb-ring-shadow" x="-50%" y="-50%" width="200%" height="200%">
          <feDropShadow dx="0" dy="0" stdDeviation="0.8" floodColor="#000" floodOpacity="0.45" />
        </filter>
      </defs>

      {/* Menu */}
      <text className="bb-place" x="6" y="22">Menu</text>
      <path className="bb-rule" d="M6 29 h50" />
      <rect data-target="bb-slot" x="2" y="38" width="76" height="16" fill="transparent" />
      <g className="bb-shift" data-down={moved || undefined}>
        <text x="6" y="50">Items</text>
        <text x="6" y="68">Add to order</text>
      </g>
      <g className="bb-swap" data-on={!moved || undefined}>
        <path className="bb-line" d="M86 64 C106 64 104 18 122 18" />
      </g>
      <g className="bb-swap" data-on={moved || undefined}>
        <path className="bb-line" d="M86 82 C108 82 104 18 122 18" />
      </g>
      <path className="bb-line" d="M116 13.5 l7 4.5 l-7 4.5" />

      {/* Cart */}
      <text className="bb-place" x="128" y="22">Cart</text>
      <path className="bb-rule" d="M128 29 h40" />
      <text x="128" y="50">Items</text>
      <g className="bb-move" data-moved={moved || undefined}>
        <text data-target="bb-pickup" x="128" y="68">Pickup time</text>
      </g>
      <g className="bb-shift bb-shift--up" data-up={moved || undefined}>
        <text x="128" y="86">Pay</text>
      </g>
      <g className="bb-swap" data-on={!moved || undefined}>
        <path className="bb-line" d="M140 92 C140 130 82 116 46 142" />
      </g>
      <g className="bb-swap" data-on={moved || undefined}>
        <path className="bb-line" d="M140 74 C140 124 82 116 46 142" />
      </g>
      <path className="bb-line" d="M48 135.5 l-4 8 l8.5 -0.5" />

      {/* Paid */}
      <text className="bb-place" x="6" y="164">Paid</text>
      <path className="bb-rule" d="M6 171 h36" />
      <text x="6" y="192">Order number</text>
      <g className="bb-gone" data-gone={removed || undefined}>
        <text data-target="bb-ready" x="6" y="210">Ready at</text>
        <path className="bb-strike" pathLength={1} d="M3 206 h52" />
      </g>

      {/* The rings each pointing word makes, and the numbered spots it leaves */}
      {SPOTS.slice(0, rings).map((p, i) => (
        <g key={i}>
          <g className="bb-pin" data-on={pins || undefined} transform={`translate(${PINS[i].x} ${PINS[i].y})`}>
            <circle r="6.5" />
            <text y="2.9" textAnchor="middle">{i + 1}</text>
          </g>
          <g transform={`translate(${p.x} ${p.y})`}>
            <circle className="bb-ring" r="32" filter="url(#bb-ring-shadow)" />
            <circle className="bb-ring bb-ring--late" r="32" filter="url(#bb-ring-shadow)" />
          </g>
        </g>
      ))}
    </svg>
  )
}
