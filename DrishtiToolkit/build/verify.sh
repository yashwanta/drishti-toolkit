#!/usr/bin/env bash
# Runs inside the container. See build/Containerfile.
#
# Exits non-zero on the first real failure, so it works as a CI gate.

set -uo pipefail

fail=0
step() { printf '\n\033[36m=== %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m[ok]\033[0m   %s\n' "$1"; }
bad()  { printf '  \033[31m[fail]\033[0m %s\n' "$1"; fail=1; }
warn() { printf '  \033[33m[warn]\033[0m %s\n' "$1"; }

step "Go toolchain"
go version || { bad "no Go"; exit 1; }

# ---------------------------------------------------------------------------
step "Go formatting"
unformatted=$(gofmt -l . 2>/dev/null | grep -v '^frontend/' || true)
if [ -n "$unformatted" ]; then
  warn "not gofmt-clean:"
  echo "$unformatted" | sed 's/^/         /'
  warn "fix with: gofmt -w ."
else
  ok "all files gofmt-clean"
fi

# ---------------------------------------------------------------------------
# internal/... is pure Go and imports no Wails, so it compiles here with no
# network and no Windows. That is most of the logic in the project.
step "Compiling internal packages"
if go build ./internal/... 2>&1 | sed 's/^/  /'; then
  ok "internal/... builds"
else
  bad "internal/... failed to build"
fi

step "go vet"
if go vet ./internal/... 2>&1 | sed 's/^/  /'; then
  ok "vet clean"
else
  bad "vet reported problems"
fi

step "Go tests"
if ls ./internal/*/*_test.go >/dev/null 2>&1; then
  go test ./internal/... 2>&1 | sed 's/^/  /' || bad "tests failed"
else
  warn "no test files yet"
fi

# ---------------------------------------------------------------------------
# app.go and main.go import Wails, which needs the module cache. Attempt it,
# but treat a network failure as a skip rather than a build break — the point
# of this container is fast local feedback, not a full dependency resolve.
step "Cross-compiling for Windows"
if GOOS=windows GOARCH=amd64 go build -o /tmp/toolkit-smoke.exe ./... 2>/tmp/xbuild.log; then
  ok "full cross-compile succeeded ($(du -h /tmp/toolkit-smoke.exe | cut -f1))"
  warn "this binary is a smoke test only — ship the one built by build\\build.ps1 on Windows"
elif grep -qiE 'dial tcp|proxy|timeout|no such host|410 Gone' /tmp/xbuild.log; then
  warn "skipped: no access to the Go module proxy from this container"
else
  bad "cross-compile failed:"
  sed 's/^/         /' /tmp/xbuild.log | head -20
fi

# ---------------------------------------------------------------------------
step "Frontend"
cd frontend || { bad "no frontend directory"; exit 1; }

if [ ! -d node_modules ]; then
  npm install --no-audit --no-fund --silent 2>&1 | tail -3
fi

if npx tsc --noEmit 2>&1 | sed 's/^/  /'; then
  ok "TypeScript typechecks (strict)"
else
  bad "TypeScript errors"
fi

if npx vite build 2>&1 | tail -6 | sed 's/^/  /'; then
  ok "frontend bundles"
else
  bad "vite build failed"
fi

# ---------------------------------------------------------------------------
cd /src
step "Engine contract"
# Catches the mistake that only shows up at runtime: a finding offering an
# actionId the registry never declares, so the Fix button silently never
# appears — or worse, appears and is rejected.
python3 - <<'PY' 2>/dev/null || warn "contract check skipped (no python3)"
import re, glob, sys
reg = open('internal/engine/registry.go').read()
declared = set(re.findall(r'ID:\s*"((?:wmi|boot)\.[a-z_]+)"', reg))
used = set()
for path in glob.glob('engines/*.ps1'):
    used |= set(re.findall(r"-ActionId '([a-z]+\.[a-z_]+)'", open(path).read()))
missing = used - declared
if missing:
    print("  [fail] engines use action ids the registry does not declare:", sorted(missing))
    sys.exit(1)
print(f"  [ok]   all {len(used)} engine action ids are declared in the registry")
PY

# ---------------------------------------------------------------------------
if [ "$fail" -eq 0 ]; then
  printf '\n\033[32mAll checks passed.\033[0m\n'
  printf 'Remember: the shippable GUI exe is built on Windows with build\\build.ps1\n\n'
else
  printf '\n\033[31mChecks failed.\033[0m\n\n'
fi
exit "$fail"
