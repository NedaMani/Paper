#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$SCRIPT_DIR"

LOG_DIR="$SCRIPT_DIR/.cache/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/setup-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

log()  { printf '[setup] %s\n' "$*"; }
warn() { printf '[setup][warn] %s\n' "$*" >&2; }
die()  { printf '[setup][error] %s\n' "$*" >&2; exit 1; }

download_with_retry() {
  local dest="$1"
  local desc="$2"
  shift 2
  local urls=("$@")

  command -v curl >/dev/null 2>&1 || die "curl is required to download $desc."
  mkdir -p "$(dirname "$dest")"

  if [[ -s "$dest" ]]; then
    log "Using cached ${desc}: $dest"
    return 0
  fi

  local part="${dest}.part"
  local max_retries=3
  local backoff=2
  local url attempt delay rc
  local errors=()

  for url in "${urls[@]}"; do
    [[ -n "$url" ]] || continue
    rm -f "$part"
    delay="$backoff"
    for ((attempt = 1; attempt <= max_retries; attempt++)); do
      if (( attempt > 1 )); then
        log "Retrying $desc ($url) in ${delay}s (attempt $attempt/$max_retries)..."
        sleep "$delay"
        delay=$((delay * 2))
      else
        log "Downloading $desc from $url..."
      fi

      local curl_args=(
        --fail --location --silent --show-error
        --connect-timeout 20
        --speed-time 30
        --speed-limit 1024
        --max-time 300
        --output "$part"
      )
      if [[ -s "$part" ]]; then
        curl_args+=(--continue-at -)
      fi

      if curl "${curl_args[@]}" "$url"; then
        if [[ -s "$part" ]]; then
          mv -f "$part" "$dest"
          return 0
        fi
        rm -f "$part"
        errors+=("$url [attempt $attempt/$max_retries]: downloaded file was empty (0 bytes)")
        warn "Download attempt failed for $desc ($url, attempt $attempt/$max_retries): empty file"
      else
        rc=$?
        if (( rc == 33 )); then
          rm -f "$part"
        fi
        errors+=("$url [attempt $attempt/$max_retries]: curl exited with code $rc")
        warn "Download attempt failed for $desc ($url, attempt $attempt/$max_retries): curl exited with code $rc"
      fi
    done
  done

  rm -f "$part"
  printf '[setup][error] Failed to download %s after exhausting all retries:\n' "$desc" >&2
  local err
  for err in "${errors[@]}"; do
    printf '  - %s\n' "$err" >&2
  done
  die "Check internet connectivity, proxy/firewall, or TLS certificates and re-run ./setup.sh."
}

run_privileged() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    die "Elevated privileges are required to run: $* (sudo not found)."
  fi
}

prepend_path() {
  local dir="$1"
  if [[ -d "$dir" ]] && [[ ":$PATH:" != *":$dir:"* ]]; then
    export PATH="$dir:$PATH"
  fi
}

persist_path_block() {
  local marker_start="# >>> paper-setup >>>"
  local marker_end="# <<< paper-setup <<<"
  local lines=("$@")
  local profile
  local targets=()

  if [[ "$OS_NAME" == "Darwin" ]]; then
    targets=("$HOME/.zprofile" "$HOME/.bash_profile")
  else
    targets=("$HOME/.bashrc" "$HOME/.profile")
  fi

  for profile in "${targets[@]}"; do
    [[ -e "$profile" ]] || : > "$profile"
    if grep -Fq "$marker_start" "$profile" 2>/dev/null; then
      continue
    fi
    {
      printf '\n%s\n' "$marker_start"
      for line in "${lines[@]}"; do
        printf '%s\n' "$line"
      done
      printf '%s\n' "$marker_end"
    } >> "$profile"
  done
}

node_meets_min() {
  command -v node >/dev/null 2>&1 || return 1
  local raw major minor patch
  raw="$(node --version 2>/dev/null | sed 's/^v//')"
  IFS='.' read -r major minor patch <<< "${raw%%-*}"
  major="${major:-0}"; minor="${minor:-0}"; patch="${patch:-0}"
  if (( major > 22 )); then return 0; fi
  if (( major == 22 && minor >= 20 )); then return 0; fi
  return 1
}

perl_modules_ok() {
  command -v perl >/dev/null 2>&1 || return 1
  perl -MYAML::Tiny -MFile::HomeDir -MUnicode::GCString -e 1 >/dev/null 2>&1
}

OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"

case "$ARCH_NAME" in
  x86_64|amd64|arm64|aarch64) ;;
  *) die "Unsupported CPU architecture: $ARCH_NAME" ;;
esac

log "Starting Paper environment bootstrap ($OS_NAME / $ARCH_NAME)"
log "Repository root: $SCRIPT_DIR"
log "Log file: $LOG_FILE"

prepend_path "$HOME/.local/bin"
prepend_path "$HOME/.cargo/bin"

install_macos() {
  local brew_bin=""
  if command -v brew >/dev/null 2>&1; then
    brew_bin="$(command -v brew)"
  elif [[ -x /opt/homebrew/bin/brew ]]; then
    brew_bin="/opt/homebrew/bin/brew"
  elif [[ -x /usr/local/bin/brew ]]; then
    brew_bin="/usr/local/bin/brew"
  else
    log "Installing Homebrew..."
    local brew_installer="$SCRIPT_DIR/.cache/homebrew-install.sh"
    download_with_retry "$brew_installer" "Homebrew installer" "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
    NONINTERACTIVE=1 /bin/bash "$brew_installer"
    if [[ -x /opt/homebrew/bin/brew ]]; then
      brew_bin="/opt/homebrew/bin/brew"
    elif [[ -x /usr/local/bin/brew ]]; then
      brew_bin="/usr/local/bin/brew"
    else
      die "Homebrew installation completed, but brew binary was not found."
    fi
  fi

  eval "$("$brew_bin" shellenv)"
  local brew_prefix
  brew_prefix="$("$brew_bin" --prefix)"

  prepend_path "/Library/TeX/texbin"
  if ! command -v xelatex >/dev/null 2>&1 || ! command -v latexmk >/dev/null 2>&1 || ! command -v biber >/dev/null 2>&1 || ! command -v chktex >/dev/null 2>&1 || ! command -v latexindent >/dev/null 2>&1; then
    log "Installing MacTeX (mactex-no-gui)..."
    "$brew_bin" install --cask mactex-no-gui
    if [[ -x /usr/libexec/path_helper ]]; then
      eval "$(/usr/libexec/path_helper -s)"
    fi
    prepend_path "/Library/TeX/texbin"
  else
    log "Existing TeX distribution detected ($(command -v xelatex))."
  fi

  if ! command -v inkscape >/dev/null 2>&1; then
    if [[ ! -d /Applications/Inkscape.app ]]; then
      log "Installing Inkscape..."
      "$brew_bin" install --cask inkscape
    fi
    if [[ -x /Applications/Inkscape.app/Contents/MacOS/inkscape ]]; then
      mkdir -p "$HOME/.local/bin"
      ln -sf /Applications/Inkscape.app/Contents/MacOS/inkscape "$HOME/.local/bin/inkscape"
    fi
  fi

  local formulas=(poppler ghostscript pandoc ripgrep perl cpanminus uv)
  local missing_formulas=()
  local f
  for f in "${formulas[@]}"; do
    if ! "$brew_bin" list --formula "$f" >/dev/null 2>&1; then
      missing_formulas+=("$f")
    fi
  done
  if (( ${#missing_formulas[@]} > 0 )); then
    log "Installing Homebrew packages: ${missing_formulas[*]}"
    "$brew_bin" install "${missing_formulas[@]}"
  fi

  if ! node_meets_min || ! command -v npm >/dev/null 2>&1 || ! command -v npx >/dev/null 2>&1; then
    local node_formula="node@24"
    if ! "$brew_bin" info "$node_formula" >/dev/null 2>&1; then
      node_formula="node@22"
    fi
    log "Installing Node.js LTS ($node_formula)..."
    "$brew_bin" install "$node_formula"
    "$brew_bin" link --overwrite --force "$node_formula" >/dev/null 2>&1 || true
    prepend_path "$brew_prefix/opt/$node_formula/bin"
  fi

  prepend_path "$brew_prefix/bin"
  if ! perl_modules_ok; then
    log "Installing Perl modules required by latexindent..."
    cpanm --notest YAML::Tiny File::HomeDir Unicode::GCString
  fi

  persist_path_block \
    "eval \"\$(\"$brew_bin\" shellenv)\"" \
    'export PATH="$HOME/.local/bin:/Library/TeX/texbin:$PATH"'
}

install_ubuntu_debian() {
  local apt_pkgs=(
    curl ca-certificates gnupg git perl
    texlive-full chktex latexindent
    libyaml-tiny-perl libfile-homedir-perl libunicode-linebreak-perl liblog-dispatch-perl
    pandoc poppler-utils ghostscript inkscape ripgrep
  )
  local missing=()
  local p
  for p in "${apt_pkgs[@]}"; do
    if ! dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed"; then
      missing+=("$p")
    fi
  done

  if (( ${#missing[@]} > 0 )); then
    log "Installing Debian/Ubuntu packages (${#missing[@]} packages)..."
    run_privileged apt-get update
    run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
  else
    log "All Debian/Ubuntu TeX and utility packages are already installed."
  fi

  if ! node_meets_min || ! command -v npm >/dev/null 2>&1 || ! command -v npx >/dev/null 2>&1; then
    log "Installing Node.js LTS via NodeSource..."
    local nodesource_script="$SCRIPT_DIR/.cache/nodesource-setup-lts.sh"
    download_with_retry "$nodesource_script" "NodeSource setup script" "https://deb.nodesource.com/setup_lts.x"
    run_privileged bash "$nodesource_script"
    run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs
  fi
}

install_fedora() {
  local dnf_pkgs=(
    curl ca-certificates git perl
    texlive-scheme-full texlive-chktex texlive-latexindent
    perl-YAML-Tiny perl-File-HomeDir perl-Unicode-LineBreak
    pandoc-cli poppler-utils ghostscript inkscape ripgrep
    nodejs nodejs-npm
  )
  local missing=()
  local p
  for p in "${dnf_pkgs[@]}"; do
    if ! rpm -q "$p" >/dev/null 2>&1; then
      missing+=("$p")
    fi
  done

  if (( ${#missing[@]} > 0 )); then
    log "Installing Fedora packages (${#missing[@]} packages)..."
    run_privileged dnf install -y "${missing[@]}"
  else
    log "All Fedora TeX and utility packages are already installed."
  fi

  if ! node_meets_min; then
    local alt_pkg=""
    for candidate in nodejs24 nodejs22; do
      if dnf list --available "$candidate" >/dev/null 2>&1; then
        alt_pkg="$candidate"
        break
      fi
    done
    if [[ -n "$alt_pkg" ]]; then
      log "Installing newer Fedora Node.js package ($alt_pkg)..."
      run_privileged dnf install -y "$alt_pkg" "${alt_pkg}-npm" || run_privileged dnf install -y "$alt_pkg"
    fi
  fi

  if ! node_meets_min; then
    die "Installed Node.js ($(node --version 2>/dev/null || echo none)) is older than >=22.20.0. Please install Node.js LTS >=22.20.0 and rerun."
  fi
}

install_arch() {
  local pac_pkgs=(
    curl ca-certificates git perl
    texlive-meta texlive-langarabic texlive-binextra
    chktex biber perl-yaml-tiny perl-file-homedir perl-unicode-linebreak
    pandoc-cli poppler ghostscript inkscape ripgrep
  )
  log "Ensuring Arch Linux packages..."
  run_privileged pacman -S --needed --noconfirm "${pac_pkgs[@]}"

  if ! node_meets_min || ! command -v npm >/dev/null 2>&1 || ! command -v npx >/dev/null 2>&1; then
    local node_pkg="nodejs"
    local candidate
    for candidate in nodejs-lts-krypton nodejs-lts-jod nodejs; do
      if pacman -Si "$candidate" >/dev/null 2>&1; then
        node_pkg="$candidate"
        break
      fi
    done
    log "Installing Node.js ($node_pkg) and npm..."
    run_privileged pacman -S --needed --noconfirm "$node_pkg" npm
  fi
}

case "$OS_NAME" in
  Darwin)
    install_macos
    ;;
  Linux)
    [[ -r /etc/os-release ]] || die "Cannot detect Linux distribution (/etc/os-release missing)."
    # shellcheck disable=SC1091
    . /etc/os-release
    distro_id="${ID:-}"
    distro_like=" ${ID_LIKE:-} "
    if [[ "$distro_id" == "ubuntu" || "$distro_id" == "debian" || "$distro_like" == *" ubuntu "* || "$distro_like" == *" debian "* ]]; then
      install_ubuntu_debian
    elif [[ "$distro_id" == "fedora" || "$distro_like" == *" fedora "* ]]; then
      install_fedora
    elif [[ "$distro_id" == "arch" || "$distro_like" == *" arch "* ]]; then
      install_arch
    else
      die "Unsupported Linux distribution '${distro_id}'. Supported: Ubuntu, Debian, Fedora, Arch Linux."
    fi
    persist_path_block 'export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"'
    ;;
  *)
    die "Unsupported OS '$OS_NAME'. Use setup.ps1 on Windows 11."
    ;;
esac

if ! command -v uv >/dev/null 2>&1; then
  log "Installing uv..."
  uv_installer="$SCRIPT_DIR/.cache/uv-install.sh"
  download_with_retry "$uv_installer" "uv installer script" "https://astral.sh/uv/install.sh"
  sh "$uv_installer"
  prepend_path "$HOME/.local/bin"
  prepend_path "$HOME/.cargo/bin"
fi
command -v uv >/dev/null 2>&1 || die "uv installation failed or is not on PATH."

[[ -f "$SCRIPT_DIR/.python-version" ]] || die "Missing .python-version in repository root."
PYTHON_VERSION="$(tr -d '[:space:]' < "$SCRIPT_DIR/.python-version")"
log "Ensuring Python $PYTHON_VERSION via uv..."
uv python install "$PYTHON_VERSION"

log "Syncing Python environment from uv.lock (group: pdf)..."
uv sync --frozen --group pdf

log "Initializing Marker PDF models (CPU fallback compatible)..."
uv run --no-sync python -c "
from marker.ocr.indra import IndraRecognitionPredictor
from marker.models import create_model_dict

indra = IndraRecognitionPredictor(math=True)
_ = indra.engine
models = create_model_dict(load_indra=True, no_server=True)
print('Initialized Marker Indra ONNX models cleanly.')
"

log "Restoring agent skills from skills-lock.json..."
npx --yes skills install --frozen-lockfile
npx --yes skills install --frozen-lockfile -a claude-code

log "Running environment verification..."
uv run --no-sync python "$SCRIPT_DIR/scripts/verify_env.py"

log "Bootstrap complete!"
printf '\nSummary:\n'
printf '  - TeX engine: %s\n' "$(command -v xelatex)"
printf '  - Latexmk:    %s\n' "$(command -v latexmk)"
printf '  - uv:         %s\n' "$(command -v uv)"
printf '  - Node.js:    %s (%s)\n' "$(command -v node)" "$(node --version)"
printf '  - Python env: %s/.venv\n' "$SCRIPT_DIR"
printf '  - PDF output: %s/build/main.pdf\n' "$SCRIPT_DIR"
printf '  - Setup log:  %s\n' "$LOG_FILE"
printf '\nNext steps:\n'
printf '  - Build paper: latexmk\n'
printf '  - Open your preferred AI agent harness in this directory.\n'
