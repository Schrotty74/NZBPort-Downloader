#!/bin/zsh
set -eu
PROJECT_DIR="${0:A:h:h}"
GO_VERSION=1.27.5
GO_SHA256=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0
GO_ROOT="$PROJECT_DIR/Build/Go/$GO_VERSION"
GO_TOOL="$GO_ROOT/go/bin/go"
HELPER_OUTPUT="$1"
LICENSE_OUTPUT="$2"

if [[ ! -x "$GO_TOOL" ]]; then
    mkdir -p "$GO_ROOT"
    staged="$(mktemp -d "$GO_ROOT/download.XXXXXX")"
    trap 'rm -rf "$staged"' EXIT
    curl -fsSL "https://go.dev/dl/go$GO_VERSION.darwin-arm64.tar.gz" -o "$staged/toolchain.tar.gz"
    printf '%s  %s\n' "$GO_SHA256" "$staged/toolchain.tar.gz" | shasum -a 256 -c -
    tar -xzf "$staged/toolchain.tar.gz" -C "$staged"
    mv "$staged/go" "$GO_ROOT/go"
fi

export GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 GOTOOLCHAIN=local GOENV=off GOWORK=off
export GOCACHE="$PROJECT_DIR/Build/Go/cache" GOMODCACHE="$PROJECT_DIR/Build/Go/modules"
cd "$PROJECT_DIR/Helpers/NNTPDirectSearch"
"$GO_TOOL" build -mod=readonly -trimpath -ldflags '-s -w' -o "$HELPER_OUTPUT" .
module_licenses="$("$GO_TOOL" list -mod=readonly -m -f '{{if not .Main}}{{.Path}}{{"\t"}}{{.Dir}}{{end}}' all)"
{
    printf 'Go %s\n\n' "$GO_VERSION"
    cat "$GO_ROOT/go/LICENSE"
    while IFS=$'\t' read -r module directory; do
        [[ -n "$module" && -n "$directory" ]] || continue
        printf '\n\n%s\n\n' "$module"
        cat "$directory/LICENSE"
        if [[ -f "$directory/PATENTS" ]]; then
            printf '\n'
            cat "$directory/PATENTS"
        fi
    done <<< "$module_licenses"
} > "$LICENSE_OUTPUT"

# The build cache grows with every build; removing it only makes the next helper build slower.
rm -rf "$GOCACHE"
