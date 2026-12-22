Help me upload art to my Samsung Frame TV over Wi-Fi. Work step by step, tell me what you're doing, and stop to ask me if anything is unclear.

**The art:** about 800 pictures (public-domain paintings, plus original AI-generated works labelled `AI`), 3840x2160 JPEGs with no matte. The current list, which grows over time, is here. Download it as `catalog.json`:
https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/catalog%2Fcatalog.json?alt=media

- `art` is the list. Each entry has `id` (e.g. `"0042"`), `a` (artist, or `AI · <style>`), `t` (title), `c` (number of its category in `categories`) and `f`, the path `Category/Artist - Title.jpg` (`AI Generated/Title.jpg` for AI works).
- Full-size image, first choice: `https://github.com/aryaxt/frame-art/releases/download/images-v1/<id>.jpg`. If that gives a 404, use `https://firebasestorage.googleapis.com/v0/b/frame-art-app.firebasestorage.app/o/images%2F<id>.jpg?alt=media`.
- `zips` lists zips by category, each with its `url`. They unzip to `Frame Art/<Category>/Artist - Title.jpg`. An entry's `z` is the position of its zip in that list, counting from 0. The newest works may have no `z`: get those one by one.

**0. Make sure Python is installed**
The TV tools need Python 3.9 or newer. Check first, and install it yourself if it's missing or too old, without asking me to do it by hand:
- Check with `python3 --version` (on Windows, also try `py --version` and `python --version`). Ignore the Windows Store stub that only opens the Microsoft Store.
- **macOS:** if Homebrew is installed (`brew --version`), run `brew install python`. If not, download the latest macOS installer from https://www.python.org/downloads/ and install it with `sudo installer -pkg <file>.pkg -target /`. That asks for my Mac password once: tell me it's coming. Don't install Homebrew just for this.
- **Windows:** run `winget install -e --id Python.Python.3.12 --accept-package-agreements --accept-source-agreements`. If winget isn't available, download the 64-bit installer from https://www.python.org/downloads/windows/ and run it with `/quiet InstallAllUsers=0 PrependPath=1`. Then open a new terminal so the new `python`/`py` command is found.
- **Linux:** use the system package manager, e.g. `sudo apt install -y python3 python3-venv python3-pip`.
- Check again that the version is 3.9 or newer, and that `python3 -m venv` works (on Linux it may need the `python3-venv` package). Tell me which Python you're using.
- Only install Python itself this way. Everything else goes into the project's virtual environment (step 3).

**1. Get the images**
- Make a working folder, e.g. `~/FrameArt`, and download `catalog.json` into it.
- If I've given you picks (lines of `Category/Artist - Title.jpg`), match each line to the entry in `catalog.json` whose `f` equals it, and download only those `<id>.jpg` files into `~/FrameArt/images/`. Keep the `f` path next to each id so you can report names to me.
- If I want whole categories or everything, download the matching zips and unzip them into the working folder instead.
- Use `curl -L --fail --retry 3`, a few files at a time. If downloads keep failing, stop and tell me.

**2. Ask me what to upload**
Ask me which pictures I want before you upload anything. My answer will be one of:
- "everything";
- one or more category names;
- a list I copied from the gallery, one `Category/Artist - Title.jpg` per line. Match those lines to `catalog.json` exactly.

Tell me how many files that is and roughly how many MB, and wait for my OK.

**3. Find and pair with the TV**
- Create a virtual environment in the working folder (`python3 -m venv .venv`, or `py -m venv .venv` on Windows) and install `samsungtvws[async,encrypted]` into it (https://github.com/xchwarze/samsung-tv-ws-api).
- Find the TV: look for a device on the local network that answers `http://<ip>:8001/api/v2/` with JSON where `device.FrameTVSupport` is `"true"`. Scan my subnet (port 8001 open), or ask me for the TV's IP. On the TV it's under Settings > General > Network > Network Status.
- If there is more than one Frame, show me each `device.name` and model, and ask which one.
- Connect with `SamsungTVWS(host=IP, port=8002, token_file="frame.token", name="FrameArtUploader", timeout=90)`.
- The first time, the TV shows an Allow prompt. Tell me to accept it with the remote, then check that `tv.art().supported()` is True.

**4. Upload**
- Matte IDs are `<style>_<colour>`, for example `modern_apricot` or `shadowbox_black`, or `none`.
  - Styles: modernthin, modern, modernwide, flexible, shadowbox.
  - Colours: black, neutral, antique, warm, polar, sand, seafoam, sage, burgandy, navy, apricot, byzantine, lavender, redorange, skyblue, turquoise.
  - Check them against `tv.art().get_matte_list()`.
- Use the matte I list next to a file (`| matte: ...`), or else my default matte, or else `none`.
- For each chosen file, call `tv.art().upload(data, file_type="JPEG", matte=<matte>, portrait_matte=<matte>)`.
- If the TV rejects a matte on upload, upload with `none` and then call `tv.art().change_matte(content_id, <matte>)`.
- After every successful upload, save the returned content ID in a JSON log (`uploaded.json`, `Category/Artist - Title.jpg` path to content ID). Skip anything already in the log, so the script can be re-run and resume where it stopped.
- On an error, wait 5 seconds, reconnect, and retry up to 3 times. If 5 files in a row fail, stop and tell me: the TV's storage is probably full.
- Run it in the background and give me progress updates. Each image takes roughly 5–20 seconds.

**5. Set up the TV**
- If I named a picture to show first, call `tv.art().select_image(content_id, category="MY-C0002", show=True)` and turn Art Mode on with `tv.art().set_artmode(True)`.
- If I asked for a slideshow, call `tv.art().set_slideshow_status(duration=<minutes>, type=<True for shuffle>, category=2)`. Category 2 is My Photos. Then confirm it with `get_slideshow_status()`.
- Tell me how many were uploaded and list any that failed.

**6. Later**
Keep `uploaded.json`. When I ask, use it to:
- show a different picture now (`select_image`);
- change the matte on one or all pictures (`change_matte`);
- change the slideshow;
- remove pictures I uploaded (`delete_list`).

Only upload to my TV, and don't delete anything on it unless I ask. If I later ask you to remove uploaded pictures, delete only the content IDs in `uploaded.json`.
