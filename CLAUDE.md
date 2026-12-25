# Frame Art

Public-domain paintings, plus a clearly labelled AI Generated section, as 4K images for the Samsung Frame TV, plus two ways to use them:

1. **The gallery**: a public website, basically the web version of the app, where anyone can browse, download, or get the app.
   https://frame-art-app.web.app (Firebase Hosting, project `frame-art-app`). It used to be a claude.ai artifact (slug `f2ea67fd-8889-4cbe-9374-234932ebe404`), which now only says it moved: `gallery/moved.html`.
2. **The Frame Art app** (Mac and Windows): a small local app that sends paintings, and your own photos, straight to the TV over Wi‑Fi.

## Every change goes to every platform

Frame Art ships on several platforms: the **gallery website**, **Mac**, **Windows**, **iOS** (iPhone, iPad, iPhone Duo) and, later, **Android**. Any change to the catalog, the paintings, where images are hosted, a feature, a wording or the look must be made on all of them in the same piece of work, or listed as a follow-up for each one left out. Before calling a change done, go through this list and say for each platform: updated, not affected, or still to do.

- Catalog and images: one shared source, the catalog on Firebase Storage (`tools/publish_catalog.py`). iOS and the Mac/Windows app (1.3.1 and later) load the list, categories and previews from it, so **adding art needs no app release**. Never hardcode the list, category names or counts in a client. The gallery website loads it too, so it needs deploying only when the page itself changes.
- UI and wording: the gallery (`gallery/page.html`), the desktop app (`frameart/ui/`) and the mobile apps are separate code, so a change has to be made in each.
- Branding (colours, fonts, icon) is shared. Change the tokens everywhere at once.

## Layout

| Path | What it is |
|---|---|
| `frameart/server.py` | The app: local web server on 127.0.0.1 (ports 47810–47819), per-launch key, job queue, own-photo upload. Opens a native window with pywebview. |
| `frameart/tv.py` | Talking to the TV: discovery, pairing, upload, show, matte, slideshow, delete. |
| `frameart/ui/` | The app's page (`index.html`, `app.js`, `app.css`), `catalog.json` (offline copy of the catalog, written by `publish_catalog.py`), and previews `t/<id>.jpg` (560×315). |
| `frameart/catalog.py` | Loads the online catalog at start and every 6 hours, keeps the last good copy, falls back to the one inside the app. |
| `gallery/page.html` | The gallery page template. The `__NAME__` placeholders are filled in at build time. |
| `gallery/site.json` | The site's address and Google Analytics id (empty turns visit counting off). |
| `gallery/categories.json` | Category names, in index order. The only place they are listed: add new ones at the end. |
| `gallery/covers.json` | The picture on each category's filter tile, by category name. Optional: a category that isn't listed shows its first work. |
| `gallery/upload-prompt.md` | Instructions copied by the gallery's "Use Claude Code?" option, for people who send art with an AI assistant. |
| `gallery/art.json`, `gallery/previews/` | The gallery's painting list (it has a `z` zip index field) and 800×450 previews. |
| `tools/build_gallery.py` | Builds the website into `firebase/site/`. |
| `tools/fetch_paintings.py` | Downloads candidates from Wikimedia Commons, applies the fit rule, writes 3840×2160 JPEGs. |
| `tools/add_ai_art.py` | Adds new AI art in one step: fits, checks, numbers, previews, list, publish. |
| `tools/smoke_app.py` | Run by the build: starts the packaged app and fails the build if it can't load the online catalog. |
| `tools/build_zips.py` | Builds the download zips for a category from `gallery/art.json`. |
| `tools/validate_images.py` | Checks images before they're added. Run it on every new batch. |
| `FrameArt.spec`, `.github/workflows/build-app.yml` | The app build (PyInstaller) and the GitHub Action that makes the downloads. |

`art.json` entries: `id` ("0001"…, 4 digits, never reused), `a` artist, `t` title, `c` category index, `f` file path `Category/Artist - Title.jpg`.
Categories (by index) are in `gallery/categories.json`.
AI works: ids from 2001, `a` is `AI · <Style>`, `f` is `AI Generated/<Title>.jpg`. Paintings continue from the highest id below 2001.

## Where things are hosted

- **Full-size images**: GitHub release `images-v1` on aryaxt/frame-art. Each painting is `<id>.jpg`, plus category zips (`Oil-Paintings-part-01-of-09.zip` …) and `art.json`. URL pattern: `https://github.com/aryaxt/frame-art/releases/download/images-v1/<file>`.
- **Who loads what**: every client gets full-size images from GitHub, so downloads never add to the Google bill. Firebase serves only the list and the small previews. It also keeps a copy of each full image, used by the apps only when GitHub fails: don't delete those, and don't point a client at them first.
- **App downloads**: release `app-v1`: `Frame-Art-Mac-Apple-chip.dmg`, `Frame-Art-Mac-Intel.dmg`, `Frame-Art-Windows.exe`. The gallery links to these exact names, so keep them stable and replace the files in place (`--clobber`).
- **The gallery**: Firebase Hosting, from `firebase/site/`. Visits are counted in Google Analytics; app and picture downloads are the events `app_download` and `art_download`. GitHub also counts app downloads per file, but replacing a file resets its count.

## Rules for adding paintings

- **Public domain only.** The artist died before 1956 (life + 70 years). Sources are Wikimedia Commons, via Wikidata, and museum open-access collections. Never use Samsung Art Store images (licensed).
- **Fit rule.** Source width ≥ 3000 px and aspect ratio between 1.45 and 2.2. Centre-crop to 16:9, then resize to exactly 3840×2160, JPEG quality 92, no matte. `fetch_paintings.py` enforces this.
- **Trim stray edges**: run `python3 -I tools/trim_edges.py report <folder> edges.json`, then `fix <folder> edges.json`. Museum scans often include a strip of frame, mount, paper or canvas edge that the centre crop leaves behind. Anything needing more than 10% from a side is listed as "needs review": trim it by hand or drop it.
- **Validate before adding**: `python3 -I tools/validate_images.py <folder>` must report every file OK (exact size, JPEG, RGB, not blank).
- **Then look at every image** (contact sheets help) and drop:
  - bad crops (heads or key parts cut off);
  - scans that show a frame, a wall or a page;
  - text or manuscript pages, sketches that are nearly blank, and photos of objects;
  - duplicates of works already in the collection (the same print often appears under two titles, e.g. "Great Wave" / "Under the Wave off Kanagawa");
  - two separate works joined into one image (paired portraits, recto/verso pages, triptychs with white gaps, screens stacked in two rows);
  - fan paintings, ovals or objects shown on a background, and black-and-white photos of colour paintings.
- On folding screens, straight vertical lines are usually panel seams, part of the work: don't trim those.
- New ids continue from the highest existing painting id (below 2001). Removed ids are never reused.

## Rules for AI-generated art

- Only in the **AI Generated** category, and always labelled `AI · <Style>`. Never mix it into the painting categories or name a real artist, in the label or in the prompt.
- Original work only: never feed someone's picture into the model or copy one. A liked reference is for mood.
- **No repeats.** Look at each batch side by side with what's already there and drop near-duplicates. Variety is the point.
- Same technical rules: exactly 3840×2160, `validate_images.py`, then look at every image at a decent size. Drop anything with a border, wall, canvas edge, signature, watermark or garbled lettering.

## Publishing a change

- **New AI art, the short way**: generate, look at every image, write `new.json`, then `python3 -I tools/add_ai_art.py <folder>` on a machine with `gh` and `gcloud` signed in, and commit. It uploads the full images to GitHub, then the list and previews to Firebase, and the apps and the website update by themselves. These works have no `z` (not in a zip yet), which every client handles.
- **The website** needs deploying only when the page itself changes: `python3 -I tools/build_gallery.py`, then `firebase deploy --only hosting` from `firebase/`. The bucket needs `firebase/cors.json` applied once: `gcloud storage buckets update gs://frame-art-app.firebasestorage.app --cors-file=firebase/cors.json`.

Do all of the steps below that apply; skipping one leaves the gallery, app and downloads out of step.

- **New or removed art** (no app release needed):
  1. Add the JPEGs to the `images-v1` release (`gh release upload images-v1 <id>.jpg …`) and rebuild the affected zips.
  2. Update `gallery/art.json` (with `z`) and, for new zips, `gallery/zips.meta.json` (add at the end; `z` is an index into it).
  3. Add previews: `gallery/previews/<id>.jpg` at 800×450 and `frameart/ui/t/<id>.jpg` at 560×315.
  4. Update the count in `gallery/upload-prompt.md`, `README.md` and the release notes.
  5. Run `python3 -I tools/publish_catalog.py <folder with the new JPEGs>` (needs `gcloud` signed in). Every app picks the change up by itself.
- **Gallery change**: edit `gallery/page.html`, then build and deploy the website as above.
- **App change**:
  1. Edit `frameart/`.
  2. Bump `VERSION` in `server.py` and `CFBundleShortVersionString` in `FrameArt.spec`.
  3. Bump the `?v=` on `app.css` and `app.js` in `ui/index.html`, or the app window keeps showing the old page.
  4. Push, then run `gh workflow run build-app.yml -f release=app-v1`.
  5. Download the new dmg and test it before telling anyone it's out. Check `frameart.log` has no "catalog refresh failed": the offline copy inside the app hides a broken connection.
- **UI that exists in both**: the gallery (`gallery/page.html`) and the app (`frameart/ui/`) are separate pages. A UI change that should appear in both has to be made in both.

## Running and testing the app

- Catalog tests: `python3 -m unittest discover tests`. `FRAMEART_CATALOG_URL` points the app at a different catalog.

- From source: `pip install -r requirements.txt`, then `python -m frameart.server`. Set `FRAMEART_NO_BROWSER=1` for no window: it prints the URL with the key.
- The API needs the `X-Key` header. Use `/api/state`, `/api/scan`, `/api/pair`, `/api/add`, `/api/show`, `/api/matte`, `/api/own/upload?name=&fit=fill|fit&show=1` (raw body), and `/api/own/show|remove`.
- State lives in `~/Library/Application Support/Frame Art/` (Windows: `%APPDATA%\Frame Art`): `state.json` (TV, uploaded ids per TV IP, known TVs, own photos), `frameart.log`, the image cache, and `own/` previews.
- Always confirm on the real TV with `get_current()` rather than trusting a toast.
- **Clean up after tests**: remove test photos you uploaded, and put a painting back on screen.

## Samsung Frame TV quirks (samsungtvws)

- Uses port 8002 (secure WebSocket). The first connection from a new client name makes the TV ask the user to press **Allow** with the remote.
- Uploading a file is two-stage: a WebSocket message, then the TV opens a separate raw socket for the bytes. This is why a web page can't upload; only a local app can.
- `select_image(content_id, category="MY-C0002", show=True)`: without `category`, the TV doesn't switch.
- Matte ids are `style_colour`, e.g. `modern_warm`, or `none`.
- My Photos shows an upload date, not a title. There's no field for a painting's name.
- **Discovery**: SSDP sent several times, plus a /24 scan of ports 8001 and 8002, plus TVs seen before. A TV counts as a Frame if `http://<ip>:8001/api/v2/` reports `FrameTVSupport: true`. A TV that is fully off doesn't answer; Art Mode is fine.
- The TV handles one art request at a time, so `Frame` serialises calls with a lock.

## Gallery notes

- Visitor selections ("picks") live in each visitor's own browser (localStorage), not on a server.
- The page detects the visitor's machine (Mac Apple chip, Mac Intel, Windows, phone) to pick the right download. Phones get the "download, then SmartThings" path.
- Keep it mobile-friendly: check at 375 px wide (one-row bottom bar, picture tiles for the types, and the type button that stays on top, swipe in the viewer).

## Style

- Plain, friendly wording for non-technical people. Short text and no jargon.
- The app is not code-signed yet, so the first launch needs the security-warning steps. Mac: System Settings › Privacy & Security › Open Anyway. Windows: More info › Run anyway.
- Never delete anything on someone's TV unless they ask.

## Future ideas (not started)

- **Paid app.** People already pay for Frame art: Samsung's Art Store subscription (about $5 a month) and 4K art packs on Etsy. The paintings are public domain, so they can't be exclusive. What people would pay for is the convenience: one-click sending, curation, mattes and your own photos. One model is a few-dollar one-time Mac/Windows app, with the free gallery as the funnel. That would need code signing (Apple Developer, $99 a year) and a payment and licence check.
- **AI-generated art in a chosen style** (watercolour, oil, abstract, a mood or colour). It could set the product apart, since every image would be unique. But every image costs money to generate, so it needs either a paid tier or a per-image limit. Output must still pass the same rules: exactly 3840×2160, checked by `validate_images.py` and reviewed by eye.
