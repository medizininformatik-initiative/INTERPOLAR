# Executed inside the PostgreSQL container with bash -eu -o pipefail.
# No row data, database names, query text or file paths leave the sampler.
shopt -s nullglob inherit_errexit
root=${PGDATA:?}
ram=$(awk '/^(anon|shmem) /{n+=$2; k++} END{if(k!=2) exit 1; printf "%.0f",n}' /sys/fs/cgroup/memory.stat) || exit 41
sql="SELECT sum(temp_bytes)::bigint, sum(pg_database_size(datname))::bigint,
            (SELECT coalesce(sum(size),0) FROM pg_ls_waldir())
     FROM pg_stat_database WHERE datid <> 0"
stats=$(psql -XwAt -v ON_ERROR_STOP=1 -U "${POSTGRES_USER:-postgres}" -d postgres -F ' ' -c "$sql") || exit 42
[[ $stats =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || exit 42
[[ -d $root/base && -r $root/base && -x $root/base && -r $root/pg_tblspc && -x $root/pg_tblspc ]] || exit 43
roots=("$root/base")
for space in "$root"/pg_tblspc/*; do
    versions=("$space"/PG_*)
    (( ${#versions[@]} > 0 )) || exit 43
    roots+=("${versions[@]}")
done
blocks=$(
    for base in "${roots[@]}"; do
        [[ -r $base && -x $base ]] || exit 43
        if [[ -d $base/pgsql_tmp ]]; then
            find "$base/pgsql_tmp" -ignore_readdir_race -type f -printf '%b\n' || exit 43
        fi
        for db in "$base"/[0-9]*; do
            find "$db" -ignore_readdir_race -maxdepth 1 -name 't[0-9]*_*' -type f -printf '%b\n' || exit 43
        done
    done | awk '{n+=$1} END{printf "%.0f",n*512}'
) || exit 43
printf '%s %s %s' "$blocks" "$ram" "$stats"
# Identify mounts only inside the container. Return a stable numeric series.
declare -A seen
for path in "${roots[@]}" "$root/pg_wal"; do
    device=$(stat -Lc %d "$path") || exit 44
    if [[ -z ${seen[$device]:-} ]]; then
        seen[$device]=1
        free=$(df -B1 --output=avail "$path" | tail -1) || exit 44
        printf ' %d' "$free"
    fi
done
printf '\n'
