# systemd-boot records the entry it booted in the LoaderEntrySelected EFI
# variable. The UKI does not depend on the boot group, so this entry is the only
# record of which store partition belongs to the running system. A missing or
# malformed variable or an unknown entry produces no mount unit, which stops the
# boot.

normal_dir=$1
efivars=${STORE_SLOT_EFIVARS:-/sys/firmware/efi/efivars}
variable=$efivars/LoaderEntrySelected-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f

fail() {
  local message="store-slot-generator: $1, refusing to boot"
  # Generators run before journald. The kernel log at error priority reaches
  # the console.
  if [[ -w /dev/kmsg ]]; then
    echo "<3>$message" >/dev/kmsg
  else
    echo "$message" >&2
  fi
  exit 1
}

if [[ ! -e $variable ]]; then
  fail "LoaderEntrySelected is not set"
fi

# The value follows a 4-byte attribute header and is a UTF-16LE string whose
# only NUL is the terminator at its end.
size=$(stat --format=%s "$variable") || fail "LoaderEntrySelected is unreadable"
if ((size % 2 != 0)); then
  fail "LoaderEntrySelected has a truncated UTF-16 value"
fi
if ((size < 6)); then
  fail "LoaderEntrySelected is not NUL-terminated"
fi
units=$(od --endian=little -An -v -tu2 -w2 -j4 "$variable") ||
  fail "LoaderEntrySelected is unreadable"
mapfile -t code_units <<<"$units"
if ((${code_units[-1]} != 0)); then
  fail "LoaderEntrySelected is not NUL-terminated"
fi
escaped=""
for code_unit in "${code_units[@]:0:${#code_units[@]}-1}"; do
  if ((code_unit == 0)); then
    fail "LoaderEntrySelected has data after its terminator"
  fi
  printf -v escaped '%s\\u%04x' "$escaped" "$code_unit"
done
printf -v entry '%b' "$escaped"

case $entry in
  nixos-a.efi) partition=nix-store-a ;;
  nixos-b.efi) partition=nix-store-b ;;
  "") fail "LoaderEntrySelected is empty" ;;
  *) fail "LoaderEntrySelected names unknown boot entry ${entry@Q}" ;;
esac

# initrd-fs.target requires this unit; see ab-layout.nix.
cat >"$normal_dir/sysroot-nix-store.mount" <<EOF
[Unit]
Description=Nix store of boot entry $entry
Before=initrd-fs.target

[Mount]
What=/dev/disk/by-partlabel/$partition
Where=/sysroot/nix/store
Type=squashfs
Options=ro
EOF
