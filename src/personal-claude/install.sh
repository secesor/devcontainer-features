#!/bin/sh
# Build-time, as root. Only drops the post-create helper in place.
set -eu
install -d /usr/local/share/personal-claude
printf '%s' "${HOMEREPO:-}" > /usr/local/share/personal-claude/home-repo
cat > /usr/local/share/personal-claude/post-create.sh <<'SCRIPT'
#!/bin/sh
# Idempotent. Runs as the remote user (postCreateCommand).
set -eu

MOUNT_HOME=/home/vscode                      # where the feature's mounts point
CLAUDE_DIR="$MOUNT_HOME/.claude"
GH_DIR="$MOUNT_HOME/.config/gh"

as_root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }

# 1. Remote user is not 'vscode' (node, root, ...): expose the mounts in its home.
if [ "$HOME" != "$MOUNT_HOME" ]; then
  mkdir -p "$HOME/.config"
  [ -e "$HOME/.claude" ]    || [ -L "$HOME/.claude" ]    || ln -s "$CLAUDE_DIR" "$HOME/.claude"
  [ -e "$HOME/.config/gh" ] || [ -L "$HOME/.config/gh" ] || ln -s "$GH_DIR" "$HOME/.config/gh"
fi

# 2. gh volume: fresh named volumes are root-owned (the dir doesn't exist in the image).
#    Recursive only on the gh dir; the parent ~/.config (created by Docker, root-owned) non-recursively.
if [ -d "$GH_DIR" ] && [ "$(stat -c %u "$GH_DIR")" != "$(id -u)" ]; then
  as_root chown -R "$(id -u):$(id -g)" "$GH_DIR"
fi
PARENT="$(dirname "$GH_DIR")"
if [ -d "$PARENT" ] && [ "$(stat -c %u "$PARENT")" != "$(id -u)" ]; then
  as_root chown "$(id -u):$(id -g)" "$PARENT"
fi

# 3. Claude volume: fresh named volumes are root-owned too. Same fix as gh (it is a volume, not a host dir).
if [ -d "$CLAUDE_DIR" ] && [ "$(stat -c %u "$CLAUDE_DIR")" != "$(id -u)" ]; then
  as_root chown -R "$(id -u):$(id -g)" "$CLAUDE_DIR"
fi
if [ -w "$CLAUDE_DIR" ] && [ ! -s "$CLAUDE_DIR/.claude.json" ]; then
  echo '{}' > "$CLAUDE_DIR/.claude.json"       # seed; never overwrite existing content
fi

# 4. Optional Home Repo (disabled unless the homeRepo option is set). Shared NON-secret config comes from git.
#    ASSUMED layout (adjust to your repo): CLAUDE.md and skills/ at the repo root.
HOME_REPO="$(cat /usr/local/share/personal-claude/home-repo 2>/dev/null || true)"
if [ -n "$HOME_REPO" ]; then
  HR_DIR="$HOME/home"
  if [ ! -d "$HR_DIR/.git" ]; then
    # Needs gh to be logged in: on a new host run `gh auth login`, then re-run this script.
    gh repo clone "$HOME_REPO" "$HR_DIR" 2>/dev/null \
      || echo "personal-claude: could not clone $HOME_REPO (run 'gh auth login', then re-run this script)." >&2
  else
    git -C "$HR_DIR" pull --ff-only || echo "personal-claude: home repo pull failed, using local copy." >&2
  fi
  for item in CLAUDE.md skills; do
    if [ -e "$HR_DIR/$item" ] && [ ! -e "$CLAUDE_DIR/$item" ] && [ ! -L "$CLAUDE_DIR/$item" ]; then
      ln -s "$HR_DIR/$item" "$CLAUDE_DIR/$item"
    fi
  done
fi
SCRIPT
chmod 0755 /usr/local/share/personal-claude/post-create.sh
