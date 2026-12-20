# Usage: slot-selection GENERATOR INITRD_FS_TARGET

generator=$1
initrd_fs_target=$2
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# Creates a case with a LoaderEntrySelected variable whose value is given as
# `printf %b` escapes, or without the variable if no value is given.
new_case() {
  local case_dir=$scratch/$1
  mkdir -p "$case_dir/efivars" "$case_dir/units"
  if (($# > 1)); then
    printf '\x07\x00\x00\x00%b' "$2" \
      >"$case_dir/efivars/LoaderEntrySelected-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f"
  fi
}

run_generator() {
  local case_dir=$scratch/$1
  STORE_SLOT_EFIVARS=$case_dir/efivars "$generator" "$case_dir/units" 2>"$case_dir/stderr"
}

# Escapes an ASCII string as UTF-16LE without a terminator.
utf16le() {
  local value=$1 i
  for ((i = 0; i < ${#value}; i++)); do
    printf '%s\\x00' "${value:i:1}"
  done
}
nul='\x00\x00'

expect_store() {
  local name=$1 entry=$2 partition=$3
  new_case "$name" "$(utf16le "$entry")$nul"
  run_generator "$name"
  local units=$scratch/$name/units
  [[ $(ls -A "$units") == sysroot-nix-store.mount ]]
  grep -qx "What=/dev/disk/by-partlabel/$partition" "$units/sysroot-nix-store.mount"
  grep -qx "Where=/sysroot/nix/store" "$units/sysroot-nix-store.mount"
  grep -qx "Options=ro" "$units/sysroot-nix-store.mount"
  echo "ok: $name mounts $partition"
}

expect_refusal() {
  local name=$1
  new_case "$@"
  if run_generator "$name"; then
    echo "FAIL: $name: the generator succeeded" >&2
    exit 1
  fi
  local generated
  generated=$(ls -A "$scratch/$name/units")
  if [[ -n $generated ]]; then
    echo "FAIL: $name: the generator produced units" >&2
    exit 1
  fi
  grep -q "refusing to boot" "$scratch/$name/stderr"
  echo "ok: $name refuses to boot: $(cat "$scratch/$name/stderr")"
}

grep -qx "Requires=sysroot-nix-store.mount" "$initrd_fs_target"
echo "ok: initrd-fs.target requires the store mount"

expect_store entry-a nixos-a.efi nix-store-a
expect_store entry-b nixos-b.efi nix-store-b
expect_refusal missing-variable
expect_refusal empty-value "$nul"
expect_refusal unknown-entry "$(utf16le nixos-c.efi)$nul"
expect_refusal trailing-newline "$(utf16le $'nixos-a.efi\n')$nul"
expect_refusal unterminated "$(utf16le nixos-a.efi)"
expect_refusal data-after-terminator "$(utf16le nixos-a.efi)$nul$(utf16le x)$nul"
expect_refusal truncated "$(utf16le nixos-a.efi)$nul\\x00"
