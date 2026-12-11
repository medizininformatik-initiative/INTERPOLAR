# Executed inside the R container with bash -eu -o pipefail.
ram=$(awk '/^(anon|shmem) /{n+=$2; k++} END{if(k!=2) exit 1; printf "%.0f",n}' /sys/fs/cgroup/memory.stat) || exit 41
# Only emit category and allocated blocks. Never emit filenames.
sizes=$(find /src/outputLocal /src/outputGlobal "$TMPDIR" -ignore_readdir_race -type f \
    \( -path '*/.work/*' -o -name '.batch-*' \) -printf 'w %b\n' -o \
    -type f -path "$TMPDIR/*" -printf 'r %b\n' -o -type f -printf 'o %b\n' |
    awk '{n[$1]+=$2} END{printf "%.0f %.0f %.0f",512*n["w"],512*n["r"],512*n["o"]}') || exit 45
printf '%s %s\n' "$sizes" "$ram"
