# Spotify Matrix — Raspberry Pi setup

Spinning album art on a 64×64 HUB75 RGB LED matrix, driven by a Raspberry Pi
with an Adafruit RGB Matrix Bonnet.

This is my own build record. Upstream script:
[tnarla/spotify-matrix](https://github.com/tnarla/spotify-matrix).
Matrix driver: [hzeller/rpi-rgb-led-matrix](https://github.com/hzeller/rpi-rgb-led-matrix).

The point of this document is the **gotchas** — the things that cost hours and
are not in either upstream README.

---

## Hardware

| Part | Notes |
|---|---|
| Raspberry Pi 3A+ or Zero 2 W | Any 40-pin Pi **except a Pi 5** — the matrix library cannot drive the Pi 5's RP1 I/O chip |
| Adafruit RGB Matrix Bonnet (ADA3211) | Needs the E-line jumper soldered, see below |
| 64×64 HUB75 panel, 3mm pitch, 1/32 scan | Adafruit ADA4732 or a generic equivalent |
| 5V power supply, 4A minimum | Goes into the **bonnet's barrel jack**, never the Pi's 5V pin |
| microSD 16GB+, A1-rated | Brand-name. Cheap cards corrupt. |

### Bonnet: the E-line jumper (required for 64×64)

The bonnet ships configured for 32-row panels. A 64×64 panel needs one extra
row-address line. On the bottom solder jumper, bridge the **middle pad to
pad 8** with a blob of solder.

Without it: the image appears split, offset, or duplicated. Colours will be
*correct* — it is purely a row-addressing fault. If colours are wrong, look
elsewhere.

### Optional: the PWM quality mod

Soldering a short wire between **GPIO4 and GPIO18** puts the bonnet into
hardware PWM mode, which largely removes flicker. Then run with
`--hardware-mapping adafruit-hat-pwm` instead of `adafruit-hat`.

Cost: disables the Pi's own audio output. Irrelevant here.

### Power

Two valid configurations:

1. 5V supply → bonnet barrel jack → powers panel **and** Pi through the header.
2. 5V supply → bonnet barrel jack (panel), plus micro-USB → Pi separately.

Never both to the Pi at once. Never power the panel from the Pi.

---

## OS install

Use **Raspberry Pi OS Lite (64-bit)**. Not the Desktop image.

The Desktop image consumes ~150MB of a 512MB board, which is enough to get the
library compile killed by the OOM killer. This cost an entire evening the first
time round.

In Raspberry Pi Imager, before writing, open **Edit Settings** and configure:

- Hostname
- Enable SSH, password authentication
- Username and password
- WiFi SSID, password, country
- Locale and timezone

This is the whole trick to headless setup. If "Enable SSH" is not ticked, the
Pi boots and refuses connections, and the only fix is a re-flash.

### Adding a second WiFi network later

```bash
sudo nmcli device wifi connect "NetworkName" password "thepassword"
```

Stored permanently; the Pi joins whichever network it can see.

### Host key warnings

After a re-flash, or when connecting from a machine that knew an earlier
install, SSH will refuse with REMOTE HOST IDENTIFICATION HAS CHANGED. Clear it:

```bash
ssh-keygen -R <hostname>.local
```

---

## Install

Run `setup.sh` from this repo on the Pi, or follow the steps manually below.

### 1. System packages

```bash
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y git python3-dev python3-pip python3-pil cython3
```

The upgrade may drop your SSH session around the Bluetooth packages. Reconnect
and re-run `sudo apt full-upgrade -y` to finish. If anything is left
half-configured, `sudo dpkg --configure -a`.

### 2. Swap — do this before compiling

```bash
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
```

Note that Raspberry Pi OS uses **zram**, not a swapfile, by default. zram
compresses pages in RAM; it does not add real capacity, so it does not help a
memory-hungry compile. A real swapfile does.

The `fstab` line makes it survive reboots.

### 3. Matrix library

```bash
cd ~
git clone https://github.com/hzeller/rpi-rgb-led-matrix.git
cd rpi-rgb-led-matrix
export CMAKE_BUILD_PARALLEL_LEVEL=1
pip install . --break-system-packages
```

`CMAKE_BUILD_PARALLEL_LEVEL=1` is **not optional** on a 512MB board. Without
it, ninja runs four compilers in parallel, they fight over RAM, and gcc dies
with `internal compiler error: Segmentation fault`.

`--break-system-packages` is needed because Debian 13 blocks system-wide pip
installs.

Expect 20–40 minutes. Long silence is normal; the spinner is the heartbeat. If
the spinner freezes and you get `Connection closed by remote host`, that is the
OOM killer taking out both the compiler and sshd.

If you hit `Entry.__init__() missing 1 required positional argument`, that is
an apt/pip Cython version conflict — `sudo apt remove -y cython3` and retry.

### 4. Verify and note the install path

```bash
python3 -c "import rgbmatrix; print(rgbmatrix.__file__)"
```

This installs to `~/.local/lib/pythonX.YY/site-packages`, i.e. **your user's**
directory. The systemd service runs as root, which does not search there. Hence
the `Environment=PYTHONPATH=` line in the unit file. Get the path from the
command above and put it in the unit.

Also: running samples from inside the source tree fails with
`No module named 'rgbmatrix.core'`, because Python finds the local source
folder instead of the installed package. Run from elsewhere, or set PYTHONPATH
explicitly.

### 5. Test the panel before adding Spotify

```bash
cd ~/rpi-rgb-led-matrix/bindings/python/samples
sudo PYTHONPATH=/home/<user>/.local/lib/python3.13/site-packages \
  python3 pulsing-colors.py --led-rows=64 --led-cols=64 \
  --led-gpio-mapping=adafruit-hat
```

The whole panel should cycle colours. Isolate hardware problems here, before
any Spotify complexity exists.

### 6. Spotify app

At [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard):

- Create an app, **Web API** only
- Redirect URI: `http://127.0.0.1:8888/callback` — exactly this. Spotify
  rejects `localhost` by name as insecure; the loopback IP form is accepted.
- Under **User Management**, add your own Spotify account (name + the email on
  the account). Development Mode apps only authorise allowlisted users, and
  your own account is not added automatically.
- The authorising account needs **Spotify Premium**.

Keep the app. Spotify moved to roughly one app per developer in Feb 2026, so
don't casually delete and recreate.

### 7. Project

```bash
cd ~
git clone https://github.com/tnarla/spotify-matrix.git
cd spotify-matrix
python3 -m venv .venv --system-site-packages
source .venv/bin/activate
pip install -r requirements.txt
```

`--system-site-packages` lets the venv see the system-wide `rgbmatrix`.

Credentials:

```bash
cp .env.example .env
nano .env          # fill in client id and secret
chmod 600 .env
```

**Then, before first auth:**

```bash
mkdir -p .cache
chmod 777 .cache
```

This matters. The script runs under `sudo` and the matrix library drops
privileges to `daemon`, so it cannot write the token into a directory owned by
you. The symptom is brutal to diagnose: authorisation *succeeds*, the token
write fails with `Permission denied: '.cache/spotify_token.json'`, and the
script loops back to printing a new authorisation URL forever. It looks like an
OAuth problem and is not.

### 8. Authorise (one time)

The script listens on `127.0.0.1:8888` on the **Pi**, but the browser
redirect happens on **your laptop**. Bridge them with an SSH tunnel.

In a new terminal on your laptop:

```bash
ssh -L 8888:127.0.0.1:8888 <user>@<hostname>.local
```

Leave it open. In that same session:

```bash
cd ~/spotify-matrix
BROWSER=none sudo -E .venv/bin/python spotify_matrix.py \
  --rows 64 --cols 64 --chain-length 1 --parallel 1 \
  --gpio-slowdown 4 --no-hardware-pulse \
  --hardware-mapping adafruit-hat
```

`BROWSER=none` stops the Pi launching a terminal browser (w3m), which hangs on
a cookie prompt and blocks the script from ever listening for the callback.

Copy the printed URL **in full** — it is long and wraps — and open it in a
browser where you are already signed in to Spotify. The `state` parameter is
regenerated per run, so an older URL gives `state mismatch`.

Verify afterwards:

```bash
ls -la .cache/        # spotify_token.json should exist, owned by daemon
```

Once written, the refresh token persists. No more browser.

### 9. Service

Copy `spotify-matrix.service` from this repo to
`/etc/systemd/system/`, adjusting paths and the PYTHONPATH version, then:

```bash
sudo systemctl daemon-reload
sudo systemctl enable spotify-matrix
sudo systemctl start spotify-matrix
sudo systemctl status spotify-matrix
```

Live log:

```bash
sudo journalctl -u spotify-matrix -f
```

---

## Rate limiting — read this

**Default `--poll-seconds` is 2.0, which is 43,200 API calls a day and will get
you a 429.**

Left running overnight, the display silently stops. The service still shows
`active (running)`, the token still refreshes, the network is fine, and
*nothing is logged* — because the script only logs on state change. It looks
like a crash and isn't.

Diagnose with a direct call:

```bash
TOKEN=$(sudo python3 -c "import json;print(json.load(open('/home/<user>/spotify-matrix/.cache/spotify_token.json'))['access_token'])")
curl -s -o /dev/null -w "%{http_code}\n" \
  -H "Authorization: Bearer $TOKEN" \
  https://api.spotify.com/v1/me/player/currently-playing
```

| Code | Meaning |
|---|---|
| 200 | Playing, data returned — problem is downstream |
| 204 | Spotify reports nothing playing — Connect state |
| 401 | Token expired, refresh failing |
| 403 | Scope or allowlist problem |
| 429 | Rate limited |

Cooldown length:

```bash
curl -s -D - -o /dev/null -H "Authorization: Bearer $TOKEN" \
  https://api.spotify.com/v1/me/player/currently-playing | grep -i retry-after
```

**Stop the service during the cooldown** — repeated 429s can extend it.

Fix: `--poll-seconds 10` in the unit file. 8,640 calls/day, and a track change
still appears within ten seconds. Use 15 if it recurs.

---

## Flicker

HUB75 panels have no frame buffer, so the Pi redraws every row continuously.
Interruptions show as flicker. A paused, stationary disc is being redrawn just
as hard as a spinning one.

**`isolcpus=3`** reserves a CPU core for the refresh. Append ` isolcpus=3` —
leading space, no newline — to the single line in:

```
/boot/firmware/cmdline.txt
```

Not `/boot/cmdline.txt`. The library's own suggestion message names the old
path; the boot partition moved in Bookworm. Editing the old path silently does
nothing.

Verify after reboot:

```bash
grep -o isolcpus=3 /proc/cmdline
```

**The PWM mod** (GPIO4→GPIO18 + `--hardware-mapping adafruit-hat-pwm`) is the
bigger improvement. Neither is a guaranteed cure.

Also worth trying the *lowest* `--gpio-slowdown` that gives a stable image.

---

## Troubleshooting

### Half the panel stuck on one colour

HUB75 panels are driven as two halves with separate RGB lines (R1/G1/B1 and
R2/G2/B2). One half stuck means that half's colour data is not arriving.

**Check the bonnet's seating on the Pi's header first.** I replaced a panel, a
ribbon cable and a bonnet, filed two warranty claims, remapped GPIO pins in
`hardware-mapping.c` and rebuilt the library — and the actual fault was a
millimetre of header seating. Pressing the bonnet with a finger while running
changed the display between correct, blue and pink.

If finger pressure changes anything, stop looking for a bad component.

To swap-test properly: add a copy of the `adafruit-hat` entry in
`lib/hardware-mapping.c` with `p0_r1/g1/b1` and `p0_r2/g2/b2` exchanged, rebuild,
and run with that mapping. If the fault stays in the same *physical* place, it
is downstream of the Pi's pins. Note the sample scripts hardcode an allowed list
of mapping names in `samplebase.py`, so add yours there too.

### Split or offset image, correct colours

The E-line jumper. Reheat it: bead of solder on the tip, lay the flat face
across both pads, hold three seconds, feed a little fresh solder. Check no
solder reaches the third pad — bridging all three connects E to two GPIOs at
once.

### Service fails immediately with `No module named 'rgbmatrix'`

Missing `Environment=PYTHONPATH=` in the unit file. See step 4.

### Dead SD card

If the Mac says "the disk you attached was not readable", the card is gone.
Usually caused by pulling power from a running Pi. Always `sudo poweroff` first.

---

## Back up the card

Worth doing once it works. Recovering from a dead card then takes fifteen
minutes instead of an evening.

On macOS, with the card inserted:

```bash
diskutil list                      # find the disk number
diskutil unmountDisk /dev/diskN
sudo dd if=/dev/rdiskN of=~/spotify-matrix-backup.img bs=1m status=progress
```

Restore by reversing `if` and `of`. Double-check the disk number; `dd` will
cheerfully overwrite the wrong device.

---

## Soldering notes

For anyone doing this as their first soldering:

- Lead-free solder needs **~370°C**, not the 320 that tutorials suggest.
- **Leave a small bead of solder on the tip** when you go to the work. A wiped,
  dry tip barely transfers heat. The brass wool is for cleaning a dirty tip,
  not a step before every joint. This was the single thing that turned
  inconsistent results into consistent ones.
- Use the **flat face** of the tip, not the point.
- Fast getting to the work, patient once there: pads take two or three seconds
  to come up to temperature.
- Lead-free joints look matte, not shiny. Matte is fine.
- Everything is reversible. Reheat and drag excess off onto the brass wool.
