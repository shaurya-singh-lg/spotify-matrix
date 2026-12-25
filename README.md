# spotify-matrix-pi

My build of a spinning album-art display: a 64×64 HUB75 RGB LED matrix driven
by a Raspberry Pi with an Adafruit RGB Matrix Bonnet. Album art is cropped to a
disc and spins while Spotify reports playback, stopping mid-rotation when
paused.

This repo holds the **setup and operations side** — the provisioning script,
the systemd unit, a diagnostic script, and a build record of everything that
went wrong. The display script itself is upstream:
[tnarla/spotify-matrix](https://github.com/tnarla/spotify-matrix).

## Contents

| File | Purpose |
|---|---|
| `SETUP.md` | Full build guide, including every gotcha that cost real time |
| `setup.sh` | Provisions a fresh Pi up to the interactive Spotify auth step |
| `spotify-matrix.service` | systemd unit — adjust paths before installing |
| `diagnose.sh` | Health check for when the panel stops showing anything |
| `.env.example` | Credential template |

## Quick start

On a fresh Raspberry Pi OS Lite 64-bit install:

```bash
git clone <this repo> ~/spotify-matrix-pi
cd ~/spotify-matrix-pi
./setup.sh
```

Then follow the authorisation steps it prints. `SETUP.md` has the detail.

## When it stops working

```bash
./diagnose.sh
```

The most likely answer is rate limiting. The upstream script defaults to
polling every 2 seconds, which is 43,200 API calls a day and earns a 429 within
about a day of continuous running. The failure is silent — the service stays
`active (running)`, the token keeps refreshing, and nothing is logged.

Second most likely: the bonnet's seating on the GPIO header. If pressing it
with a finger changes the display, stop looking for a faulty component.

## Hard-won notes

- Use the **Lite** image. Desktop eats enough of 512MB to get the library
  compile OOM-killed.
- `CMAKE_BUILD_PARALLEL_LEVEL=1` is mandatory on a 512MB board.
- A real swapfile, not zram.
- `.cache/` must be writable by `daemon` **before** first auth, or
  authorisation succeeds and silently loops forever.
- `isolcpus` goes in `/boot/firmware/cmdline.txt`, not `/boot/cmdline.txt`.
- Not a Pi 5 — the matrix library can't drive its I/O chip.
