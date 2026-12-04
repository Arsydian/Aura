---
name: Neural Expressive
colors:
  surface: '#131313'
  surface-dim: '#131313'
  surface-bright: '#393939'
  surface-container-lowest: '#0e0e0e'
  surface-container-low: '#1b1b1b'
  surface-container: '#1f1f1f'
  surface-container-high: '#2a2a2a'
  surface-container-highest: '#353535'
  on-surface: '#e2e2e2'
  on-surface-variant: '#cfc4c5'
  inverse-surface: '#e2e2e2'
  inverse-on-surface: '#303030'
  outline: '#988e90'
  outline-variant: '#4c4546'
  surface-tint: '#c6c6c6'
  primary: '#c6c6c6'
  on-primary: '#303030'
  primary-container: '#000000'
  on-primary-container: '#757575'
  inverse-primary: '#5e5e5e'
  secondary: '#c6c6c6'
  on-secondary: '#2f3131'
  secondary-container: '#454747'
  on-secondary-container: '#b5b5b5'
  tertiary: '#c6c6c6'
  on-tertiary: '#303030'
  tertiary-container: '#000000'
  on-tertiary-container: '#757575'
  error: '#ffb4ab'
  on-error: '#690005'
  error-container: '#93000a'
  on-error-container: '#ffdad6'
  primary-fixed: '#e2e2e2'
  primary-fixed-dim: '#c6c6c6'
  on-primary-fixed: '#1b1b1b'
  on-primary-fixed-variant: '#474747'
  secondary-fixed: '#e2e2e2'
  secondary-fixed-dim: '#c6c6c6'
  on-secondary-fixed: '#1a1c1c'
  on-secondary-fixed-variant: '#454747'
  tertiary-fixed: '#e2e2e2'
  tertiary-fixed-dim: '#c6c6c6'
  on-tertiary-fixed: '#1b1b1b'
  on-tertiary-fixed-variant: '#474747'
  background: '#131313'
  on-background: '#e2e2e2'
  surface-variant: '#353535'
  gemini-cyan: '#00F0FF'
  gemini-purple: '#BF5AF2'
  gemini-pink: '#FF2D55'
  silver-text: '#E2E8F0'
  frosted-obsidian: rgba(18, 18, 18, 0.7)
typography:
  headline-xl:
    fontFamily: Inter
    fontSize: 48px
    fontWeight: '700'
    lineHeight: 56px
    letterSpacing: -0.02em
  headline-lg:
    fontFamily: Inter
    fontSize: 32px
    fontWeight: '600'
    lineHeight: 40px
    letterSpacing: -0.01em
  headline-lg-mobile:
    fontFamily: Inter
    fontSize: 28px
    fontWeight: '600'
    lineHeight: 36px
  body-lg:
    fontFamily: Inter
    fontSize: 18px
    fontWeight: '400'
    lineHeight: 28px
  body-md:
    fontFamily: Inter
    fontSize: 16px
    fontWeight: '400'
    lineHeight: 24px
  label-md:
    fontFamily: Inter
    fontSize: 14px
    fontWeight: '500'
    lineHeight: 20px
    letterSpacing: 0.05em
  label-sm:
    fontFamily: Inter
    fontSize: 12px
    fontWeight: '600'
    lineHeight: 16px
    letterSpacing: 0.08em
rounded:
  sm: 0.5rem
  DEFAULT: 1rem
  md: 1.5rem
  lg: 2rem
  xl: 3rem
  full: 9999px
spacing:
  unit: 8px
  margin-mobile: 24px
  margin-desktop: 64px
  gutter: 16px
  container-radius: 32px
---

## Brand & Style

This design system is a "Neural Expressive" framework tailored for a premium, immersive audiobook experience. The brand personality is **mysterious, rhythmic, and alive**, moving away from static utility toward a feeling of a breathing digital organism. It caters to "deep-focus" listeners who value high-fidelity aesthetics and sensory immersion.

The visual style is a sophisticated blend of **Glassmorphism** and **Organic Minimalism**. It utilizes a "Deep Canvas" approach where content exists in a vast, dark space, accented by ethereal, iridescent energy. The UI doesn't just display information; it reacts with liquid physics and radial energy, mimicking the cadence of human speech and storytelling.

**Core Principles:**
- **The Living Organism:** Interfaces should feel soft and adaptive, avoiding harsh transitions or rigid structures.
- **Spectrum as Signal:** Color is used not as decoration, but as an indicator of "neural activity" (AI processing) and atmospheric mood.
- **Sensory Immersion:** Every interaction should feel tactile, using motion to bridge the gap between digital interface and physical sensation.

## Colors

The palette is optimized for **OLED efficiency** and visual comfort during long listening sessions. The foundational surface is "Deep Canvas" true black, which eliminates edge boundaries on modern mobile devices.

### Key Palettes:
- **Primary (Deep Canvas):** `#000000` (Pure Black). Used for all base backgrounds to provide infinite depth.
- **Typography (Silver-White):** `#E2E8F0`. A soft, metallic off-white designed specifically to eliminate the "halo" effect and visual vibration common with pure white text on black.
- **Accents (Gemini Glow):** A dynamic, iridescent gradient system.
  - *Cyan to Purple:* Used for active AI processing and playback states.
  - *Pink to Cyan:* Used for notifications and high-importance interactions.
- **Surfaces (Frosted Obsidian):** Translucent layers (`rgba(18, 18, 18, 0.7)`) with high backdrop-blur (30px+) to create a glass-like depth that preserves the underlying context.

Gradients must always have "Sharp Leading Edges" at the point of focus, transitioning into "Diffused Tails" that fade into the black canvas.

## Typography

This system uses **Inter** exclusively for its neutral, highly legible characteristics. Against a true black background, the typography must be clear and rhythmic without being aggressive.

### Functional Roles:
- **Narrative Display:** Large headlines (`headline-xl`) should be used sparingly for book titles or AI greetings, often paired with a subtle "shimmer" effect.
- **Reading Hierarchy:** Body text uses a generous line-height (1.5x) to prevent eye strain.
- **Metadata Labels:** Uppercase labels with increased letter spacing are used for secondary information (e.g., chapter numbers, time remaining) to differentiate from the primary narrative.

**Anti-Haloing Strategy:** Never use "Pure White" (#FFFFFF). Always use the defined Silver-White palette. On headers, apply a slightly lower font weight (500-600) than standard light-mode designs to account for the visual "bleed" of bright text on black.

## Layout & Spacing

The layout philosophy is **Generative Fluidity**. Rather than a rigid grid, elements are treated as "responsive containers" that expand and contract based on the audiobook's metadata or AI state.

- **The Canvas:** 12-column grid for desktop, 4-column for mobile.
- **Safe Margins:** A generous 24px margin on mobile ensures that the "Deep Canvas" feel is maintained and content doesn't feel cramped against device edges.
- **Fluidity:** Layouts are centered around a vertical axis. Components like the playback bar or book details should appear to "float" within the black void.
- **Negative Space:** Use at least 2x the standard padding between primary sections to emphasize the "Ethereal" brand quality. Space is a first-class citizen, used to define the boundaries of the "Gemini Glow."

## Elevation & Depth

Depth is not communicated through shadows (which are invisible on true black) but through **Translucency, Blur, and Glow**.

- **Z-Index 0 (Deep Canvas):** The base black layer.
- **Z-Index 1 (Environmental Aura):** Dynamic, colored blurs that sit behind content, synchronized with book cover art or AI voice ripples. These have a blur radius of 60px to 120px.
- **Z-Index 2 (Frosted Obsidian):** Floating containers with a 30px backdrop-blur and a 0.5px "Silver" inner border. This creates a physical sense of glass.
- **Z-Index 3 (Active Controls):** Primary playback buttons and high-contrast text that sit "above the glass."

**Motion as Depth:** When elements move, they should use "Shared Element Transitions." For example, a book cover expanding from a list into a full player view should feel like it is morphing through liquid, not simply scaling.

## Shapes

The shape language is inspired by Google's "Neural Expressive" heritage—**strictly circular and organic**.

- **Primary Motif:** The circle. Used for buttons, progress indicators, and avatar frames.
- **Container Radius:** Extremely high (32px or fully rounded). Sharp corners are strictly prohibited as they break the "organism" metaphor.
- **Liquid Morphing:** In motion, shapes should be "amorphous." A playback button might stretch slightly (elasticity) before completing a transition.
- **The Sparkle:** A ubiquitous 4-pointed star shape used sparingly as a brand signifier for AI-powered features.

## Components

### Buttons
- **Primary:** Fully rounded (pill), "Frosted Obsidian" base with a subtle "Gemini Glow" inner glow.
- **Secondary:** Transparent with a 1px Silver-White stroke.
- **Interaction:** On press, buttons emit a "Radial Ripple" that expands from the point of contact.

### Playback Scrubbers
- The scrub-head is a glowing circle. The "Liquid Physics" application means the progress bar should have a slight "elastic" pull when the user scrubs rapidly.
- Behind the progress bar, a faint "Voice Wave" ripple follows the narrator's volume.

### Cards & Containers
- Cards have no drop shadows. Instead, they use a `0.5px` border of `rgba(226, 232, 240, 0.2)` to define their edges against the black background.
- Backgrounds must always use the "Frosted Obsidian" translucency.

### Input Fields
- Underlined or ghost-style inputs only. When focused, the bottom border transforms into a "Gemini Glow" gradient line that pulses slightly.

### Chips & Tags
- Small, fully rounded capsules. Use low-opacity versions of the secondary colors (e.g., Purple at 15% opacity) to categorize genres without distracting from the primary cover art.