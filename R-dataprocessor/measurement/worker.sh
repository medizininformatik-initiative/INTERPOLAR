# Executed inside the R container with bash -eu -o pipefail.
ram=$(awk '/^(anon|shmem) /{n+=$2; k++} END{if(k!=2) exit 1; printf "%.0f",n}' /sys/fs/cgroup/memory.stat) || exit 41

# Docker bind mounts can lose a directory while find is walking it.
# Discard the entire failed scan, including any partial block counts.
scan_files() {
    find /src/outputLocal /src/outputGlobal "$TMPDIR" -ignore_readdir_race -type f \
        \( -path '*/.work/*' -o -name '.batch-*' \) -printf 'w %b\n' -o \
        -type f -path "$TMPDIR/*" -printf 'r %b\n' -o -type f -printf 'o %b\n' |
        awk '{n[$1]+=$2} END{printf "%.0f %.0f %.0f",512*n["w"],512*n["r"],512*n["o"]}'
}

for delay in 0 0.1 0.3 0.6; do
    if [[ $delay != 0 ]]; then sleep "$delay"; fi
    if sizes=$(scan_files); then
        printf '%s %s\n' "$sizes" "$ram"
        exit 0
    fi
done
exit 45
