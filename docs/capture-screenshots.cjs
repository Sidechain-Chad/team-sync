// Retakes the README and help centre screenshots. See docs/help-screenshots.md
// for the full procedure (seeding, setting the theme, where Playwright lives).
//
// This repo has no Node dependency and must keep it that way, so Playwright is
// NOT installed here. Install it in a scratch directory outside the repo and
// run this script from there; `playwright` is resolved from the current
// working directory, not from this file's location:
//
//   cd <scratch dir with playwright installed>
//   node <repo>/docs/capture-screenshots.cjs light
//   node <repo>/docs/capture-screenshots.cjs dark
//
// Each run captures one theme. The theme itself comes from the demo user's
// `theme` column (set it before each run); the script only checks that the
// page actually rendered in the theme it was asked for.

const path = require("path")
const fs = require("fs")
const { chromium } = require(require.resolve("playwright", { paths: [process.cwd()] }))

const BASE_URL = process.env.BASE_URL || "http://localhost:3000"
const VIEWPORT = { width: 1440, height: 900 }
const SCALE = 2           // device scale factor: capture at 2880x1800...
const OUTPUT_WIDTH = 1100 // ...then downsample, which keeps text crisp and files small
const JPEG_QUALITY = 0.8
const REPO = path.resolve(__dirname, "..")

// Each shot is written to every path listed: the README image and the help
// centre image of the same view are the same capture.
const SHOTS = {
  light: [
    { url: "/boards/1", out: ["docs/images/board.jpg", "public/help-images/board-light.jpg"] },
    { url: "/boards/1", card: 11, out: ["docs/images/card_modal.jpg", "public/help-images/card-modal-light.jpg"] },
    { url: "/planner", out: ["docs/images/planner.jpg", "public/help-images/planner-light.jpg"] },
  ],
  dark: [
    { url: "/boards", out: ["docs/images/dark_mode.jpg"] },
    { url: "/boards/1", out: ["public/help-images/board-dark.jpg"] },
    { url: "/boards/1", card: 11, out: ["public/help-images/card-modal-dark.jpg"] },
    { url: "/planner", out: ["public/help-images/planner-dark.jpg"] },
  ],
}

// Belt and braces alongside Playwright's own `animations: "disabled"`: the
// completion toggle's pop and the auth page's drift must never land mid-frame.
const NO_MOTION_CSS = `
  *, *::before, *::after {
    animation: none !important;
    transition: none !important;
    caret-color: transparent !important;
  }
`

async function signIn(browser) {
  const context = await browser.newContext({ viewport: VIEWPORT, deviceScaleFactor: SCALE })
  const page = await context.newPage()
  await page.goto(`${BASE_URL}/users/sign_in`)
  await page.fill("#user_email", "demo@example.com")
  await page.fill("#user_password", "password")
  await Promise.all([
    page.waitForURL((url) => !url.pathname.startsWith("/users/sign_in")),
    page.click("input[type=submit], button[type=submit]"),
  ])
  const state = await context.storageState()
  await context.close()
  return state
}

// Fonts, every <img> in the document (static map included), and the network
// quiet enough that CSS background images have landed. No fixed sleeps.
async function settle(page) {
  await page.waitForLoadState("networkidle")
  await page.evaluate(async () => {
    await document.fonts.ready
    const imgs = [...document.images]
    imgs.forEach((img) => { img.loading = "eager" })
    await Promise.all(imgs.map((img) => img.complete ? null : new Promise((resolve) => {
      img.addEventListener("load", resolve, { once: true })
      img.addEventListener("error", resolve, { once: true })
    })))
    const broken = imgs.filter((img) => img.naturalWidth === 0 && img.getAttribute("src"))
    if (broken.length) throw new Error(`images failed to load: ${broken.map((i) => i.src).join(", ")}`)
  })
  await page.waitForLoadState("networkidle")
}

async function openCard(page, cardId) {
  // Opened from the board the way a user would, so the board shows behind the
  // scrim. Retried because a click can land before Turbo/Stimulus are ready.
  // Card URLs are slugged (/cards/11-book-the-launch-venue).
  const link = page.locator(`a[data-turbo-frame=modal][href^="/cards/${cardId}-"]`).first()
  const modal = page.locator("turbo-frame#modal [role=dialog]").first()
  for (let attempt = 1; attempt <= 3; attempt++) {
    await link.click()
    try {
      await modal.waitFor({ state: "visible", timeout: 5000 })
      return
    } catch (e) {
      if (attempt === 3) throw new Error(`card ${cardId} modal did not open`)
    }
  }
}

async function toJpeg(browser, png) {
  // Downsample and encode in Chromium itself, so no image tool is needed.
  const page = await browser.newPage()
  const dataUrl = await page.evaluate(async ({ src, width, quality }) => {
    const img = new Image()
    img.src = src
    await img.decode()
    const canvas = document.createElement("canvas")
    canvas.width = width
    canvas.height = Math.round(img.height * width / img.width)
    const ctx = canvas.getContext("2d")
    ctx.imageSmoothingQuality = "high"
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
    return canvas.toDataURL("image/jpeg", quality)
  }, { src: `data:image/png;base64,${png.toString("base64")}`, width: OUTPUT_WIDTH, quality: JPEG_QUALITY })
  await page.close()
  return Buffer.from(dataUrl.split(",")[1], "base64")
}

async function main() {
  const theme = process.argv[2]
  if (!SHOTS[theme]) throw new Error("usage: node capture-screenshots.cjs light|dark")

  const browser = await chromium.launch()
  const storageState = await signIn(browser)
  const context = await browser.newContext({ viewport: VIEWPORT, deviceScaleFactor: SCALE, storageState })

  for (const shot of SHOTS[theme]) {
    const page = await context.newPage()
    await page.goto(`${BASE_URL}${shot.url}`)
    await page.addStyleTag({ content: NO_MOTION_CSS })

    const rendered = await page.evaluate(() => document.documentElement.dataset.theme)
    if (rendered !== theme) throw new Error(`${shot.url} rendered data-theme="${rendered}", expected "${theme}". Set the demo user's theme first.`)

    if (shot.card) await openCard(page, shot.card)
    await settle(page)
    // No focus ring, no hover: blur whatever the click focused and park the
    // pointer in the top-left corner (bare nav bar, or the modal's scrim).
    await page.evaluate(() => document.activeElement?.blur())
    await page.mouse.move(0, 0)

    const png = await page.screenshot({ animations: "disabled", caret: "hide" })
    const jpeg = await toJpeg(browser, png)
    for (const out of shot.out) {
      fs.writeFileSync(path.join(REPO, out), jpeg)
      console.log(`${out}  ${(jpeg.length / 1024).toFixed(1)}KB`)
    }
    await page.close()
  }

  await browser.close()
}

main().catch((e) => { console.error(e); process.exit(1) })
