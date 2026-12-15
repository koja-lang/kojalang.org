#!/bin/sh
# Installs the Koja compiler and the koja-lsp language server.
#
#   curl -fsSL https://get.kojalang.org | sh              The newest release
#   curl -fsSL https://get.kojalang.org | sh -s -- 0.21   The newest 0.21.x
#
# The script puts koja and koja-lsp in $KOJA_HOME/bin. KOJA_HOME
# defaults to ~/.koja. The script does not use sudo. To upgrade, run
# it again. To uninstall, remove ~/.koja and the line in the shell
# profile.
#
# If that directory is not on PATH, the script adds one line to the
# shell profile and names the file. Set KOJA_NO_MODIFY_PATH=1 to stop
# that. The script then prints the line to add.
#
# All the work is in main, which the last line calls. A download that
# stops early then runs nothing.

set -eu

CATALOG="https://releases.kojalang.org"
DOWNLOADS="https://github.com/koja-lang/koja/releases/download"
DOCS="https://kojalang.org/install/"

fail() {
  echo "install.sh: $*" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || fail "$1 is not installed. Install $1, then run the script again."
}

# Only HTTPS, on the first request and on each redirect.
fetch() {
  curl --proto '=https' --tlsv1.2 -fsSL "$@"
}

# Prints the platform name the release tarballs use. Linux reports
# arm64 as aarch64.
platform() {
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  arch="$(uname -m)"
  case "$os-$arch" in
    darwin-arm64 | linux-x86_64)
      echo "$os-$arch"
      ;;
    linux-aarch64 | linux-arm64)
      echo "linux-arm64"
      ;;
    *)
      fail "there is no prebuilt Koja for $os-$arch. To build from source, see $DOCS#building-from-source"
      ;;
  esac
}

# Prints the newest release, or the newest release that matches a
# version such as 0.21 or 0.21.3.
resolve_version() {
  if [ -z "$1" ]; then
    fetch "$CATALOG/latest" || fail "could not read $CATALOG/latest"
  else
    fetch "$CATALOG/resolve/$1" 2>/dev/null ||
      fail "no Koja release matches $1. See $CATALOG/versions for the list."
  fi
}

# Checks the tarball in the current directory against its sidecar.
verify_checksum() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 -c "$1" >/dev/null
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum -c "$1" >/dev/null
  else
    fail "shasum or sha256sum is necessary to check the download"
  fi
}

# Prints the profile that the shell of the user reads, or nothing for
# a shell the script does not know.
profile_file() {
  case "$(basename "${SHELL:-}")" in
    zsh)
      echo "${ZDOTDIR:-$HOME}/.zshrc"
      ;;
    bash)
      # A terminal on macOS starts a login shell, which does not read
      # .bashrc.
      if [ "$(uname -s)" = "Darwin" ]; then
        echo "$HOME/.bash_profile"
      else
        echo "$HOME/.bashrc"
      fi
      ;;
    fish)
      echo "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"
      ;;
  esac
}

# Prints the line that puts a directory first on PATH, in the syntax
# of the profile. A directory under the home directory starts with
# $HOME.
path_line() {
  dir="$1"
  case "$dir" in
    "$HOME"/*) dir="\$HOME${dir#"$HOME"}" ;;
  esac
  case "$2" in
    *.fish) echo "set -gx PATH \"$dir\" \$PATH" ;;
    *) echo "export PATH=\"$dir:\$PATH\"" ;;
  esac
}

show_path_line() {
  echo
  echo "$1 is not on your PATH. Add this line to your shell profile:"
  echo
  echo "  $2"
}

# Says so when the install directory is on PATH but a koja in an
# earlier directory hides the new one.
show_shadow() {
  active="$(command -v koja || true)"
  if [ -n "$active" ] && [ "$active" != "$1/koja" ]; then
    echo
    echo "A different koja is first on your PATH: $active"
  fi
}

# A script cannot change the PATH of the terminal that started it. A
# login shell reads the profile again.
show_restart() {
  echo
  echo "To use koja in this terminal, run this command:"
  echo
  echo "  exec \$SHELL -l"
}

# Puts the install directory on PATH for new shells. The script adds
# one line to the shell profile. If KOJA_NO_MODIFY_PATH is set, or the
# shell is not known, or the profile is not writable, the script
# prints the line.
setup_path() {
  case ":$PATH:" in
    *":$1:"*)
      show_shadow "$1"
      return 0
      ;;
  esac

  profile="$(profile_file)"
  line="$(path_line "$1" "$profile")"
  if [ -n "${KOJA_NO_MODIFY_PATH:-}" ] || [ -z "$profile" ]; then
    show_path_line "$1" "$line"
    return 0
  fi

  if [ -f "$profile" ] && grep -Fqx -- "$line" "$profile"; then
    echo
    echo "$profile already puts $1 on your PATH."
    show_restart
    return 0
  fi

  if mkdir -p "$(dirname "$profile")" 2>/dev/null &&
    printf '\n# Koja\n%s\n' "$line" 2>/dev/null >>"$profile"; then
    echo
    echo "Added $1 to your PATH in $profile."
    show_restart
  else
    show_path_line "$1" "$line"
  fi
}

main() {
  [ "$#" -le 1 ] || fail "usage: install.sh [VERSION]"
  query="${1:-}"
  query="${query#v}"
  case "$query" in
    *[!0-9.]*) fail "$query is not a version. Use a form such as 0.21 or 0.21.3." ;;
  esac

  need curl
  need tar
  need uname
  need mktemp

  target="$(platform)"
  version="$(resolve_version "$query")"
  name="koja-v$version-$target"
  url="$DOWNLOADS/v$version/$name.tar.gz"
  bin_dir="${KOJA_HOME:-$HOME/.koja}/bin"

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT

  echo "Downloading Koja $version for $target..."
  fetch -o "$tmp/$name.tar.gz" "$url" || fail "could not download $url"
  fetch -o "$tmp/$name.tar.gz.sha256" "$url.sha256" || fail "could not download $url.sha256"
  (cd "$tmp" && verify_checksum "$name.tar.gz.sha256") ||
    fail "the checksum of $name.tar.gz is not correct. Nothing was installed."
  tar -xzf "$tmp/$name.tar.gz" -C "$tmp"

  # Remove the old file first. An open koja-lsp keeps its copy, and
  # the new file does not write over a program that runs.
  mkdir -p "$bin_dir"
  for binary in koja koja-lsp; do
    rm -f "$bin_dir/$binary"
    cp "$tmp/$name/$binary" "$bin_dir/$binary"
    chmod 755 "$bin_dir/$binary"
  done

  "$bin_dir/koja" --version >/dev/null 2>&1 ||
    fail "the installed koja does not run on this machine. See $DOCS"

  echo "Installed Koja $version in $bin_dir"

  setup_path "$bin_dir"
}

main "$@"
