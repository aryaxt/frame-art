# Frame Art

735 public-domain masterpieces in 4K (3840×2160), cropped to fill a Samsung Frame TV with no matte, plus a small app that sends them to your TV over Wi‑Fi.

**Browse and pick:** https://claude.ai/artifact/WznRH3G8gxGBToBJNdyhv3

## Download the art

Everything is in the [images-v1 release](https://github.com/aryaxt/frame-art/releases/tag/images-v1):

- **Zips by style** (Famous Masterpieces, Oil Paintings, Watercolors, Japanese Woodblock, Abstract & Modern). Unzip and copy to a USB stick (exFAT), plug it into the TV, and import under Art Mode › My Photos.
- **Single images** named by number (`0001.jpg` … `0804.jpg` (numbers of removed works are skipped)). [`art.json`](https://github.com/aryaxt/frame-art/releases/download/images-v1/art.json) maps each number to its artist, title and category.

## Is this legal?

Yes. Every work is in the public domain and comes from the open-access collections of the [Art Institute of Chicago](https://www.artic.edu/open-access/open-access-images), the [Cleveland Museum of Art](https://www.clevelandart.org/open-access) (CC0) and [Wikimedia Commons](https://commons.wikimedia.org/). The images are free to use for any purpose.

## The app (coming soon)

`frameart/` is a Mac and Windows app: browse the collection, pick paintings and mattes, and send them straight to your Frame. It finds the TV on your Wi‑Fi; the first time, press **Allow** on the TV. Downloads will appear under [Releases](https://github.com/aryaxt/frame-art/releases).

Run from source (Python 3.10+):

```bash
pip install -r requirements.txt
python launch.py
```

It talks to the TV with [samsungtvws](https://github.com/xchwarze/samsung-tv-ws-api), and only ever adds, shows, re-mattes or removes pictures you sent with it.
