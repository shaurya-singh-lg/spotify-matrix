#!/usr/bin/env bash
#
# Provision a Raspberry Pi for the Spotify matrix display.
#
# Gets everything to the point of the one-time Spotify authorisation, which has
# to be done interactively. See SETUP.md for that step and for the reasoning
# behind the odd-looking bits in here.
#
# Assumes: Raspberry Pi OS Lite 64-bit, fresh install, run as a normal user
# with sudo. Safe to re-run.
#
# Usage:  ./setup.sh

set -euo pipefail

USER_HOME="$HOME"
MATRIX_DIR="$USER_HOME/rpi-rgb-led-matrix"
PROJECT_DIR="$USER_HOME/spotify-matrix"
SWAPFILE="/swapfile"
SWAP_SIZE="2G"

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33m!!  %s\033[0m\n' "$*"; }

if [[ $EUID -eq 0 ]]; then
  echo "Run this as your normal user, not root. It will sudo where needed." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
log "System packages"
# ---------------------------------------------------------------------------

sudo apt update
sudo apt full-upgrade -y
sudo apt install -y git python3-dev python3-pip python3-pil cython3 curl

# ---------------------------------------------------------------------------
log "Swap"
# ---------------------------------------------------------------------------
# Raspberry Pi OS ships zram, which compresses pages in RAM and so does not add
# real capacity. A 512MB board needs a genuine swapfile or the matrix library
# compile gets OOM-killed, taking sshd with it.

if swapon --show=NAME --noheadings | grep -qx "$SWAPFILE"; then
  log "Swapfile already active, skipping"
else
  sudo fallocate -l "$SWAP_SIZE" "$SWAPFILE"
  sudo chmod 600 "$SWAPFILE"
  sudo mkswap "$SWAPFILE"
  sudo swapon "$SWAPFILE"
fi

if ! grep -q "^$SWAPFILE " /etc/fstab; then
  echo "$SWAPFILE none swap sw 0 0" | sudo tee -a /etc/fstab >/dev/null
  log "Added swapfile to /etc/fstab"
fi

free -h

# ---------------------------------------------------------------------------
log "Matrix library (this takes 20-40 minutes — long silence is normal)"
# ---------------------------------------------------------------------------

if [[ -d "$MATRIX_DIR" ]]; then
  log "Library already cloned, pulling"
  git -C "$MATRIX_DIR" pull --ff-only || warn "Pull failed, continuing with local copy"
else
  git clone https://github.com/hzeller/rpi-rgb-led-matrix.git "$MATRIX_DIR"
fi

cd "$MATRIX_DIR"

# Single-threaded. Four parallel compilers on 512MB segfault.
export CMAKE_BUILD_PARALLEL_LEVEL=1
pip install . --break-system-packages

# ---------------------------------------------------------------------------
log "Verifying the bindings"
# ---------------------------------------------------------------------------

cd "$USER_HOME"
RGBMATRIX_PATH="$(python3 -c 'import rgbmatrix, os; print(os.path.dirname(os.path.dirname(rgbmatrix.__file__)))')"
log "rgbmatrix installed at: $RGBMATRIX_PATH"
log "Put this in the unit file as Environment=PYTHONPATH=$RGBMATRIX_PATH"

# ---------------------------------------------------------------------------
log "Project"
# ---------------------------------------------------------------------------

if [[ -d "$PROJECT_DIR" ]]; then
  log "Project already cloned, pulling"
  git -C "$PROJECT_DIR" pull --ff-only || warn "Pull failed, continuing with local copy"
else
  git clone https://github.com/tnarla/spotify-matrix.git "$PROJECT_DIR"
fi

cd "$PROJECT_DIR"

if [[ ! -d .venv ]]; then
  python3 -m venv .venv --system-site-packages
fi
./.venv/bin/pip install -r requirements.txt

# ---------------------------------------------------------------------------
log "Credentials and token cache"
# ---------------------------------------------------------------------------

if [[ ! -f .env ]]; then
  cp .env.example .env 2>/dev/null || cat > .env <<'EOF'
SPOTIFY_CLIENT_ID=
SPOTIFY_CLIENT_SECRET=
SPOTIFY_REDIRECT_URI=http://127.0.0.1:8888/callback
EOF
  warn "Created .env — fill in your client ID and secret before authorising"
fi
chmod 600 .env

# The script runs under sudo and the matrix library drops privileges to
# 'daemon', so it cannot write the token into a directory owned by you.
# Without this, authorisation succeeds and then loops forever.
mkdir -p .cache
chmod 777 .cache

# ---------------------------------------------------------------------------
log "Panel smoke test"
# ---------------------------------------------------------------------------

cat <<EOF

Run this to confirm the hardware works before going further:

  cd $MATRIX_DIR/bindings/python/samples
  sudo PYTHONPATH=$RGBMATRIX_PATH python3 pulsing-colors.py \\
    --led-rows=64 --led-cols=64 --led-gpio-mapping=adafruit-hat

The whole panel should cycle colours. If half of it is stuck on one colour,
check the bonnet's seating on the header before suspecting any component.

EOF

# ---------------------------------------------------------------------------
log "Next: authorise Spotify (one time, interactive)"
# ---------------------------------------------------------------------------

cat <<EOF

1. Fill in $PROJECT_DIR/.env with your client ID and secret.

2. From your laptop, open a tunnel so the OAuth callback can reach the Pi:

     ssh -L 8888:127.0.0.1:8888 $USER@\$(hostname).local

3. In that same session:

     cd $PROJECT_DIR
     BROWSER=none sudo -E .venv/bin/python spotify_matrix.py \\
       --rows 64 --cols 64 --chain-length 1 --parallel 1 \\
       --gpio-slowdown 4 --no-hardware-pulse \\
       --hardware-mapping adafruit-hat --poll-seconds 10

4. Copy the printed URL in full and open it in a browser where you are already
   signed in to Spotify. Approve.

5. Confirm the token was written:

     ls -la $PROJECT_DIR/.cache/

6. Install the service:

     sudo cp spotify-matrix.service /etc/systemd/system/
     sudo nano /etc/systemd/system/spotify-matrix.service   # check paths
     sudo systemctl daemon-reload
     sudo systemctl enable --now spotify-matrix

See SETUP.md for everything that can go wrong at each step.

EOF

log "Done"
