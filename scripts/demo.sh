#!/usr/bin/env bash
# Build a small git repository with an example change, ready for :Newcode.
# Usage: scripts/demo.sh <new-folder> [ts|php]
set -euo pipefail

target="${1:?usage: scripts/demo.sh <new-folder> [ts|php]}"
case "${2:-ts}" in
  ts) name=login-rate-limit; start=src/auth/login.ts ;;
  php) name=ticket-reminders; start=src/Ticket.php ;;
  *) echo "demo: choose ts or php" >&2; exit 1 ;;
esac
example="$(cd "$(dirname "${BASH_SOURCE[0]}")/../examples/$name" && pwd)"

if [ -e "$target" ]; then
  echo "demo: $target already exists, choose a new folder" >&2
  exit 1
fi

mkdir -p "$target"
cd "$target"
git init --quiet
cp -R "$example/before/." .
git add .
git -c user.name=demo -c user.email=demo@example.invalid -c commit.gpgsign=false \
  commit --quiet --no-verify -m "chore: before the change"
base="$(git rev-parse HEAD)"
cp -R "$example/after/." .
mkdir -p ".newcode/$name"
sed "s/\"base\": \"[0-9a-f]*\"/\"base\": \"$base\"/" "$example/story.json" > ".newcode/$name/story.json"

if [ "$name" = ticket-reminders ]; then
  if command -v php > /dev/null && ! php -r 'exit(extension_loaded("mbstring") ? 0 : 1);'; then
    echo "Your PHP has no mbstring extension, and PHPUnit needs it. On Ubuntu or Debian:"
    echo "  sudo apt install php$(php -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')-mbstring"
    echo
  fi
  echo "The checks need PHPUnit. Install it in the demo, with one of these:"
  echo "  cd $target && composer install"
  echo "  docker run --rm -u \"\$(id -u):\$(id -g)\" -v \"$target:/app\" composer:2 install"
fi
echo "Demo ready. Now run: cd $target && nvim $start, then :Newcode"
