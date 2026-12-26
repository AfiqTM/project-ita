# Auto-attendance server (free, Cloudflare Workers)

iOS apps can't wake up at an exact minute, so this tiny server does the submitting. Every minute it checks
the schedule the app sent; when a session's random moment arrives it signs in to iTa'leem with your token,
opens the attendance page and presses "Submit attendance" (status Present).

## Set up (about 5 minutes, no card needed)
1. Make a free account at cloudflare.com, install Node.js, then in this `Server` folder:
   - `npx wrangler login`
   - `npx wrangler kv namespace create STORE`  -> copy the `id` into `wrangler.toml`
   - `npx wrangler secret put ACCESS_KEY`      -> type any long random password
   - `npx wrangler deploy`                     -> prints your `https://italeem-auto-attendance.<you>.workers.dev`
2. In the app: Others > Auto Attendance > turn it on > paste that address and the same access key > Test connection.
3. Tick your subjects.

## Noticeboard (AI)
The app's Noticeboard uses a 3-tier AI chain:
1. **Primary (online): Gemini 2.5 Flash** via Google AI Studio (`GEMINI_API_KEY` secret).
   - Text announcements (`POST /classify`) are **batched** into 1 Gemini call per refresh and cached in KV (`ai:v1:<hash>`) for 14 days so shared class announcements cost 0 extra calls.
   - Screenshots (`POST /classify-image`) send the compressed image directly to Gemini 2.5 Flash so it reads WhatsApp group titles, reply bubbles, circled dates, and Manglish natively.
2. **Server fallback: Cloudflare Workers AI** (`@cf/meta/llama-3.3-70b-instruct-fp8-fast`, free daily allowance) when `GEMINI_API_KEY` is missing, rate-limited (429), or errors.
3. **On-device fallback (in the iOS app)**: **Apple Foundation Models** (iPhone 15 Pro / 16+ on iOS 26+) → built-in keyword reader (`DailyRules`).

To enable Gemini 2.5 Flash:
1. Get a free API key at https://aistudio.google.com/apikey
2. In this `Server` folder, run:
   - `npx wrangler secret put GEMINI_API_KEY` -> paste the key
   - `npx wrangler deploy`

## Good to know
- The server stores your Moodle token (and private token) so it can sign in for you. Deploy your own copy; don't share the key.
- Moodle allows one auto-login key per 6 minutes. If you open the Website tab at the same moment the server signs in, the server just retries next minute until the window ends (+10 min).
- The Submit link only exists while the lecturer has the session open. If it isn't there the job retries, then shows "Failed" with the reason in the app. Sessions that need a password are not supported.
- Written without access to the live site: if a submission fails, the message shown under the subject (Schedule) says what the page looked like. Send me that and I'll adjust the parser.
