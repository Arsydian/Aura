# Aura — landing site

Static marketing page for **Aura for AudioBookShelf**, hosted on Cloudflare Pages at
<https://aura.arsydian.com>.

## Structure

```
Aura-site/
├── index.html              # the whole page (self-contained CSS + JS)
├── favicon.svg             # gradient waveform mark
├── _headers                # Cloudflare Pages caching / security headers
├── assets/
│   ├── aura-logo.png       # circular app logo (transparent)
│   ├── feature-graphic.png # social/OG image
│   └── screenshots/        # iPhone 6.9" store screenshots
└── README.md
```

Everything is plain HTML/CSS/JS — no build step, no dependencies (fonts load from
Google Fonts).

## Deploy to Cloudflare Pages

**Option A — direct upload (fastest):**

1. Cloudflare dashboard → **Workers & Pages** → **Create** → **Pages** → **Upload assets**.
2. Upload the contents of this `Aura-site/` folder.
3. After it deploys, go to the project's **Custom domains** tab and add
   `aura.arsydian.com` (Cloudflare adds the CNAME automatically if the zone is on
   your account).

**Option B — Wrangler CLI:**

```bash
npm i -g wrangler
wrangler pages deploy . --project-name aura
```

Then attach the custom domain `aura.arsydian.com` in the Pages project settings.

**Option C — Git integration:** point a Pages project at this repo, set the build
output directory to the folder containing `index.html`, and leave the build command
empty (no build needed).

## Content source

Copy and features come from `../aura/store/description.md`; screenshots and the logo
come from `../aura/store/` and `../aura/assets/branding/`.
