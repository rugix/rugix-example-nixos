# Runs the store slot generator against synthetic LoaderEntrySelected values.
#
# Usage: slot-selection GENERATOR

generator=$1
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# Runs the generator with a LoaderEntrySelected variable whose UTF-16LE value is
# given as raw bytes, or without the variable if no bytes are given.
run_generator() {
  local case_dir=$scratch/$1
  mkdir -p "$case_dir/efivars" "$case_dir/units"
  if (($# > 1)); then
    printf '\x07\x00\x00\x00%b' "$2" \
      >"$case_dir/efivars/LoaderEntrySelected-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f"
  fi
  STORE_SLOT_EFIVARS=$case_dir/efivars "$generator" "$case_dir/units" 2>"$case_dir/stderr"
}

utf16le() {
  local value=$1 i
  for ((i = 0; i < ${#value}; i++)); do
    printf '%s\\x00' "${value:i:1}"
  done
  printf '\\x00\\x00'
}

expect_store() {
  local name=$1 entry=$2 partition=$3
  run_generator "$name" "$(utf16le "$entry")"
  local units=$scratch/$name/units
  grep -qx "What=/dev/disk/by-partlabel/$partition" "$units/sysroot-nix-store.mount"
  grep -qx "Where=/sysroot/nix/store" "$units/sysroot-nix-store.mount"
  grep -qx "Options=ro" "$units/sysroot-nix-store.mount"
  [[ $(readlink "$units/initrd-fs.target.requires/sysroot-nix-store.mount") == ../sysroot-nix-store.mount ]]
  echo "ok: $name mounts $partition"
}

expect_refusal() {
  local name=$1
  shift
  if run_generator "$name" "$@"; then
    echo "FAIL: $name: the generator succeeded" >&2
    exit 1
  fi
  if [[ -n $(ls -A "$scratch/$name/units") ]]; then
    echo "FAIL: $name: the generator produced units" >&2
    exit 1
  fi
  grep -q "refusing to boot" "$scratch/$name/stderr"
  echo "ok: $name refuses to boot: $(cat "$scratch/$name/stderr")"
}

expect_store entry-a nixos-a.efi nix-store-a
expect_store entry-b nixos-b.efi nix-store-b
expect_refusal missing-variable
expect_refusal empty-value ""
expect_refusal only-terminator '\x00\x00'
expect_refusal unknown-entry "$(utf16le nixos-c.efi)"
expect_refusal trailing-newline "$(utf16le $'nixos-a.efi\n')"
