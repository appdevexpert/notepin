# NotePin website

Plain static HTML + one CSS file + one small JS file. No framework, no build step.
Deployed on Vercel as project `notepin-web` (personal scope) →
https://www.notepin.dev

Deploy from this folder:

```sh
vercel deploy --prod --yes
```

## Files

| Path | What |
|---|---|
| `index.html` | Home page |
| `changelog.html` | `/changelog` (clean URLs; `.html` redirects) |
| `privacy.html` | `/privacy` |
| `assets/site.css` | All styles. Tokens match `docs/design/source/prelude.js` |
| `assets/site.js` | PostHog config + loader + click tracking |
| `assets/app-window.webp` / `.png` | Hero screenshot (placeholder render of design screen 4.1, 2400×1520) |
| `changelog.xml` | RSS feed for the changelog |
| `appcast.xml` | Sparkle update feed (empty channel for now) |
| `llms.txt`, `robots.txt`, `sitemap.xml` | Search / AI crawler files |
| `og.png` | 1200×630 share image, rendered from `tools/og.html` |
| `icon.svg`, `favicon.ico`, `apple-touch-icon.png`, `icon-512.png` | Icons from the logo |
| `vercel.json` | Clean URLs, no trailing slash, cache + content-type headers |
| `tools/` | Source for `og.png` (not deployed, see `.vercelignore`) |

## Placeholders to fill

Every occurrence is a plain value; most have an HTML comment marker (`<!-- BUY_URL -->` etc.) on the line above.

### BUY_URL (Polar checkout) — currently `#buy` (scrolls to the price section)
- `index.html` — nav button, hero button, price-card button (3× `href="#buy"`)
- `changelog.html` — nav button
- `privacy.html` — nav button
- Optional: `index.html` JSON-LD `offers.url` currently points to `/#buy`; can stay.

```sh
grep -rn 'href="#buy"' --include=*.html .
sed -i '' 's|href="#buy"|href="https://polar.sh/…"|g' index.html changelog.html privacy.html
```

### GITHUB_URL — currently `https://github.com/appdevexpert/notepin`
- `index.html` — nav link, hero "Build it free from source", repo card, footer, JSON-LD (`Organization.sameAs`, `SoftwareSourceCode.codeRepository`, `downloadUrl`)
- `changelog.html` — nav, "Full history on GitHub Releases" (`/releases`), footer
- `privacy.html` — nav, footer
- `llms.txt` — Source code + Download lines

```sh
grep -rn 'github.com/appdevexpert/notepin' --exclude-dir=tools .
```

### DOWNLOAD_URL — currently `https://github.com/appdevexpert/notepin/releases/latest`
Not shown on the page (the design has no download button; buyers get the app via the purchase email).
- `index.html` — JSON-LD `SoftwareApplication.downloadUrl`
- `llms.txt` — "Download:" line

### POSTHOG_KEY — currently `phc_REPLACE_ME`
- `assets/site.js` line 6, the only place. While it is the placeholder (or the visitor has Do Not Track on), PostHog never loads.
- Config: US cloud (`https://us.i.posthog.com`), `person_profiles: 'identified_only'`, `capture_pageview: true`, `disable_session_recording: true`, `respect_dnt: true`.
- Custom events: `buy_clicked` with `location` = `nav` | `hero` | `price`; `github_clicked` with `location` = `nav` | `hero` | `repo` | `footer` | `changelog`. Driven by `data-track` / `data-location` attributes.
- After editing `site.js`, bump `site.js?v=1` → `?v=2` in the three HTML files (assets are cached for a year).

### CONTACT_EMAIL — currently `satya@notepin.dev`
- `index.html`, `changelog.html` — footer "Contact" mailto
- `privacy.html` — footer "Contact" mailto + the address in the "Questions" paragraph (2 places)

```sh
grep -rn 'satya@notepin.dev' .
```

### Screenshot
- Replace `assets/app-window.webp` and `assets/app-window.png` with a real screenshot of the main window (window only, no shadow, 2400×1520 or the same 1200:760 ratio). The hero shows the top 1200:564 of it, like the design.
- Then bump `?v=1` → `?v=2` on both image URLs in `index.html`, and re-render `og.png` if you want the share image to match (it embeds the same screenshot).

### LAUNCH_DATE — currently 12 January 2027
- `changelog.html` (`<time datetime>` + text, JSON-LD `dateModified`)
- `changelog.xml` (`lastBuildDate`, item `pubDate`)

### SITE_URL — currently `https://www.notepin.dev`
notepin.dev is connected in Vercel; the apex redirects to www. To move again, replace it everywhere (canonical, Open Graph, JSON-LD, sitemap, robots, feeds, llms.txt, `apple/project.yml` SUFeedURL, `License.swift`, `scripts/release.sh`). Keep the old host serving `/appcast.xml`: installed copies read their feed URL from their own build.

## Analytics

- PostHog: see POSTHOG_KEY above.
- Vercel Web Analytics: every page loads `/_vercel/insights/script.js` (deferred). It returns 404 until Web Analytics is enabled for `notepin-web` in the Vercel dashboard (Project → Analytics → Enable). Nothing else to change.

## Changelog workflow

1. Add a new `<article class="entry">` above the latest one in `changelog.html` (tags: `<span class="tag new">New</span>`, `<span class="tag">Fixed</span>`).
2. Add a matching `<item>` at the top of `changelog.xml`.
3. Add the Sparkle `<item>` to `appcast.xml`.
4. Update "Latest: 1.x" and `softwareVersion` in `index.html`, and the sitemap `lastmod`.

## Regenerating the OG image and icons

`tools/og.html` is a 1200×630 page. Screenshot it at 1200×630 with any headless Chrome (e.g. Playwright) to `og.png`.
Icons come from `icon.svg` (apple-touch-icon is the full-bleed yellow square; iOS rounds it).
