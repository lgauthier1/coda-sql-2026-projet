#!/usr/bin/env bash
# =====================================================================
# Runs the automatic checks of the project in a throwaway postgres:18
# container (nothing is kept, no volume). Same command locally and in CI.
#
#   bash .verif/verifier.sh            # checks the current repository
#   bash .verif/verifier.sh <dir> [csv]
#
# Without Docker: VERIF_SANS_DOCKER=1 uses the PostgreSQL server given by
# the PG* variables (PGHOST, PGPORT, PGUSER...).
# =====================================================================
set -euo pipefail
# Windows (Git Bash, MSYS2): do not rewrite /verif, /depots... into Windows
# paths in docker arguments (it mangles "-v a:/b:ro" and creates ".verif;C").
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'
# Absolute host path; on Windows "C:/Users/..." (pwd -W), which docker understands.
hostdir() { (cd "$1" && { pwd -W 2>/dev/null || pwd; }); }
HERE="$(hostdir "$(dirname "${BASH_SOURCE[0]}")")"
REPO="$(hostdir "${1:-$HERE/..}")"
CSV="${2:-}"
IMAGE="${VERIF_IMAGE:-postgres:18}"
# Mounted under its own name: the report title and the CSV line use it.
NAME="$(basename "$REPO")"

if [ "${VERIF_SANS_DOCKER:-0}" = "1" ]; then
    exec bash "$HERE/verif.sh" "$REPO" "$CSV"
fi

command -v docker >/dev/null || { echo "Docker est nécessaire (ou VERIF_SANS_DOCKER=1)."; exit 2; }

cid=$(docker run -d --rm \
        -e POSTGRES_HOST_AUTH_METHOD=trust \
        -v "$REPO":"/depots/$NAME":ro \
        -v "$HERE":/verif:ro \
        "$IMAGE")
trap 'docker stop "$cid" >/dev/null 2>&1 || true' EXIT

# Wait for the final server (TCP is only opened once initialisation is over)
for _ in $(seq 1 60); do
    if docker exec "$cid" psql -X -q -U postgres -h 127.0.0.1 -d postgres -c 'SELECT 1' >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

tmpcsv=""
[ -n "$CSV" ] && tmpcsv="/tmp/resultat.csv"
docker exec -e PGUSER=postgres -e PGHOST=127.0.0.1 "$cid" bash /verif/verif.sh "/depots/$NAME" $tmpcsv
if [ -n "$CSV" ]; then
    docker exec "$cid" cat /tmp/resultat.csv >> "$CSV"
fi
