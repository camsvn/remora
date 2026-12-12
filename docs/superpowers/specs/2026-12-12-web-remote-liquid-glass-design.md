# Web remote: liquid glass and a More panel that keeps Back and Home

Approved by the user on 2026-12-12 from the mockups (`assets/2026-12-12-liquid-glass-mockup.html`): "go with B".

## Why

The controls below the touchpad looked flat next to the touchpad's app-coloured glow. Opening More hid Back, Home and Play, so after pressing Settings the user had to close More before going back or home.

## Approaches considered

- **A: glass on the bottom bar only.** This is the smallest change, but once the panels and sheets are glass, the flat keys sit between glass layers and look unfinished.
- **B: glass on everything below the touchpad (chosen).** The whole lower half reads as one material, lit by the open app's colour.

## Design

- **The glow.** The open app's colour (`--app`, the same colour the touchpad uses) pools behind the lower controls as a soft, blurred glow. On the home screen it is the neutral grey. It is a little subtler than in the mockup, which is the builder's call; the user said either is fine. It fades out with the rest of the remote in non-"on" states.
- **What is glass:** Back, Home and Play, the volume bar, the More keys, Cancel in the add panel, and the bottom bar, whose open-panel marker is a glass lens.
  - Each is a translucent fill with a bright top edge and a soft shadow.
  - Pressed keys brighten and shrink as before.
  - The keys need no backdrop blur, because only the already-blurred glow sits behind them. That keeps the page light on phones.
- **Sheets (Type, Numbers).** They float as frosted glass, inset 8 px from the edges, with real backdrop blur over the dimmed remote. Their keys are a lighter glass without drop shadows. Search and "Check and add" stay solid light buttons as the primary actions.
- **Fields** (the app ID box and the Type box) look recessed: darker, with an inner shadow.
- **More layout:**
  - More opens above Back, Home and Play, which stay on screen and usable.
  - The touchpad gets shorter to make room, and the volume bar steps aside while More is open.
  - The colour keys become slim strips.
  - Back, Home and Play are the same buttons as in the main view, moved down, not copies.

## Left to the builder

The exact glow strength, the transition timing, and the small-screen (`max-height: 640px`) sizes, as long as nothing overlaps and the touchpad keeps its 150 px minimum.
