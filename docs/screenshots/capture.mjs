// Retakes the screenshots in the README from a running Vintage with the demo seed.
//
//   1. Start from an empty development database: azu db:setup, then SEED_PASSWORD=<anything> azu db:seed
//   2. Run the web process and the worker (README, "Development")
//   3. SEED_PASSWORD=<the same> node docs/screenshots/capture.mjs
//
// Take them within an hour of seeding: the seed writes its times relative to now, and the change it leaves
// under test on acme/docs is stopped after an hour. Needs Node 20 or newer and Playwright with its Chromium
// (npm install playwright && npx playwright install chromium, anywhere Node finds it). With pngquant on the
// PATH the pictures are also made smaller; without it they are left as captured.
//
// SEED_PASSWORD  the password of the seed account; read from the environment, never written here
// SEED_EMAIL     the seed account (default dev@vintage.test)
// VINTAGE_URL    where Vintage answers (default http://localhost:4000; the session cookie needs localhost or https)
//
// The script only reads pages. It signs in and posts nothing else, and it stays away from the pages that show
// a secret once (a new agent's token, setup).
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath } from "node:url";

// `require`, so a Playwright installed globally (NODE_PATH) is found as well as a local one.
const { chromium } = createRequire(import.meta.url)("playwright");

const here = path.dirname(fileURLToPath(import.meta.url));
const base = (process.env.VINTAGE_URL || "http://localhost:4000").replace(/\/+$/, "");
const email = process.env.SEED_EMAIL || "dev@vintage.test";
const password = process.env.SEED_PASSWORD;
const org = "acme";

// Reviews are found by their title: their numbers depend on the order the seed ran in.
const REVIEW = "Pin JWT verification to the key id";
const AGENT_REVIEW = "Retry failed queue jobs with backoff";

if (!password) {
  console.error("Set SEED_PASSWORD to the password the seed account was created with (azu db:seed prints it once).");
  process.exit(2);
}

// A signed-in page in one theme. theme.js reads the stored choice before the first paint.
async function open(browser, theme) {
  const context = await browser.newContext({
    viewport: { width: 1440, height: 900 },
    deviceScaleFactor: 2,
    colorScheme: theme,
    reducedMotion: "reduce",
  });
  await context.addInitScript((chosen) => {
    try { localStorage.setItem("vintage-theme", chosen); } catch (e) {}
  }, theme);
  const page = await context.newPage();
  await page.goto(`${base}/login`);
  await page.fill("#email", email);
  await page.fill("#password", password);
  await Promise.all([
    page.waitForURL((url) => !url.pathname.startsWith("/login"), { timeout: 15000 }).catch(() => {
      throw new Error(`Sign-in as ${email} was refused: is SEED_PASSWORD the one this database was seeded with?`);
    }),
    page.click('form[action="/login"] button[type="submit"]'),
  ]);
  return page;
}

// Pages keep a request open for live updates, so "network idle" never comes: wait for the page's own
// content and for the fonts instead.
async function show(page, address, selector) {
  await page.goto(address.startsWith("http") ? address : base + address, { waitUntil: "load" });
  await page.waitForSelector(selector, { state: "visible", timeout: 15000 });
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(250);
}

async function shoot(page, name) {
  const file = path.join(here, `${name}.png`);
  await page.mouse.move(0, 0);
  await page.screenshot({ path: file });
  console.log(`  ${path.relative(process.cwd(), file)}`);
  return file;
}

// The address of the open review whose title starts with `title`, read from the inbox.
async function reviewAddress(page, title) {
  await show(page, `/${org}/inbox`, ".review-row");
  const href = await page.locator(".review-row", { hasText: title }).first().getAttribute("href");
  if (!href) throw new Error(`No open review titled "${title}": was the demo seed run on an empty database?`);
  return href;
}

const browser = await chromium.launch();
const files = [];
try {
  const dark = await open(browser, "dark");
  const review = await reviewAddress(dark, REVIEW);
  const agentReview = await reviewAddress(dark, AGENT_REVIEW);

  await show(dark, `/${org}/inbox`, ".review-row");
  files.push(await shoot(dark, "inbox"));

  await show(dark, review, "details.file[open] .diff-line");
  files.push(await shoot(dark, "review"));

  // The instruction a reviewer left for the agent, under the line it is about.
  await show(dark, agentReview, "article.thread");
  await dark.locator("article.thread").first().evaluate((thread) => thread.scrollIntoView({ block: "center" }));
  await dark.waitForTimeout(250);
  files.push(await shoot(dark, "thread"));

  await show(dark, `/${org}/landing/docs`, ".pipeline");
  files.push(await shoot(dark, "landing"));

  // The list only. Selecting an agent (?agent=name) opens its token panel: not for a picture.
  await show(dark, `/${org}/settings/agents`, ".agent-row");
  files.push(await shoot(dark, "agents"));

  const light = await open(browser, "light");
  await show(light, review, "details.file[open] .diff-line");
  files.push(await shoot(light, "review-light"));
} finally {
  await browser.close();
}

if (spawnSync("pngquant", ["--version"]).status === 0) {
  spawnSync("pngquant", ["--force", "--skip-if-larger", "--strip", "--quality", "70-95", "--ext", ".png", ...files], { stdio: "inherit" });
  console.log("Made smaller with pngquant.");
} else {
  console.log("pngquant is not installed: the pictures are as captured (about four times larger than they need to be).");
}
