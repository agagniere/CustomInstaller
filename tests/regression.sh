#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
make_command=${MAKE:-make}
temporary_root=$(mktemp -d "${TMPDIR:-/tmp}/custom-installer-tests.XXXXXX")
trap 'rm -rf "$temporary_root"' EXIT HUP INT TERM

fail() {
	printf 'not ok - %s\n' "$1" >&2
	exit 1
}

pass() {
	printf 'ok - %s\n' "$1"
}

new_sandbox() {
	sandbox="$temporary_root/$1"
	mkdir -p "$sandbox"
	cp "$project_dir/Makefile" "$sandbox/Makefile"
	cp -R "$project_dir/kickstart" "$project_dir/grub" "$sandbox/"
}

password_hash=$(openssl passwd -6 -salt TestSalt secret)
if command -v sha256sum > /dev/null 2>&1; then
	sha_sum='sha256sum'
else
	sha_sum='shasum --algorithm 256'
fi

if "$make_command" -C "$project_dir" --no-print-directory check/credentials > /dev/null 2>&1; then
	fail 'missing credentials are rejected'
fi
pass 'missing credentials are rejected'

if "$make_command" -C "$project_dir" --no-print-directory check/credentials Password=plaintext RootPassword=plaintext > /dev/null 2>&1; then
	fail 'plaintext credentials are rejected'
fi
pass 'plaintext credentials are rejected'

"$make_command" -C "$project_dir" --no-print-directory check/credentials Password="$password_hash" RootPassword="$password_hash" > /dev/null || fail 'command-line SHA-512 hashes are accepted'
pass 'command-line SHA-512 hashes are accepted'

new_sandbox iso-guard
if "$make_command" -C "$sandbox" --no-print-directory iso > /dev/null 2>&1; then
	fail 'ISO build requires credentials before downloading'
fi
if find "$sandbox" -type f -name '*.iso' | grep . > /dev/null; then
	fail 'ISO guard does not create downloads'
fi
pass 'ISO build requires credentials before downloading'

new_sandbox phony-raw-help
touch "$sandbox/raw_help"
"$make_command" -C "$sandbox" --no-print-directory raw_help > "$sandbox/output" || fail 'raw_help runs with a same-named file'
grep -F 'Usage:' "$sandbox/output" > /dev/null || fail 'raw_help is not blocked by a same-named file'
pass 'raw_help runs despite a same-named file'

new_sandbox phony-check-fat
mkdir -p "$sandbox/check"
touch "$sandbox/check/fat"
"$make_command" -C "$sandbox" --no-print-directory check/fat MAKE_FAT=custom-installer-missing-fat-tool MKDIR_FAT=true CP_FAT=true > "$sandbox/output" 2>&1 || fail 'check/fat runs with a same-named file'
grep -F 'Missing dependency' "$sandbox/output" > /dev/null || fail 'check/fat is not blocked by a same-named file'
grep -F 'custom-installer-missing-fat-tool' "$sandbox/output" > /dev/null || fail 'check/fat checks the configured FAT tool'
pass 'check/fat runs despite a same-named file'

new_sandbox rendering
"$make_command" -C "$sandbox" --no-print-directory evaluate Password="$password_hash" RootPassword="$password_hash" > /dev/null || fail 'valid templates render'
grep -F "rootpw --iscrypted '$password_hash'" "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'command-line hash renders literally'
grep -F 'keyboard --xlayouts=us' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'keyboard syntax renders'
grep -F '%ksappend /run/install/repo/kickstart/common.cfg' "$sandbox/generated/kickstart/entry_desktop.cfg" > /dev/null || fail 'shards render'
pass 'valid templates render with literal credentials'

if "$make_command" -C "$sandbox" --no-print-directory --always-make evaluate Password="$password_hash" RootPassword="$password_hash" ENVSUBST=false > /dev/null 2>&1; then
	fail 'template renderer failures propagate'
fi
if find "$sandbox/generated/kickstart" -type f \( -name '*.tmp' -o -name '*.tmp.new' \) | grep . > /dev/null; then
	fail 'failed rendering leaves temporary files'
fi
grep -F "rootpw --iscrypted '$password_hash'" "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'failed rendering preserves prior output'
pass 'template failures propagate without damaging outputs'

new_sandbox invalid-shard
printf '%%shard does_not_exist\n' >> "$sandbox/kickstart/entry_minimal.cfg"
if "$make_command" -C "$sandbox" --no-print-directory evaluate Password="$password_hash" RootPassword="$password_hash" > "$sandbox/output" 2>&1; then
	fail 'missing shard reference is rejected'
fi
grep -F 'missing shard does_not_exist (expected kickstart/does_not_exist.cfg)' "$sandbox/output" > /dev/null || fail 'missing shard error is actionable'
pass 'missing shard reference is rejected'

new_sandbox invalid-default
"$make_command" -C "$sandbox" --no-print-directory evaluate grub/config Password="$password_hash" RootPassword="$password_hash" > /dev/null || fail 'initial default validation build'
entries_config="$sandbox/generated/grub/entries.cfg"
cp "$entries_config" "$sandbox/entries.before"
if "$make_command" -C "$sandbox" --no-print-directory grub/config Password="$password_hash" RootPassword="$password_hash" DefaultEntry=does_not_exist > "$sandbox/output" 2>&1; then
	fail 'unknown DefaultEntry is rejected'
fi
grep -F "DefaultEntry 'does_not_exist' does not match any GRUB menu ID" "$sandbox/output" > /dev/null || fail 'DefaultEntry error is actionable'
cmp -s "$entries_config" "$sandbox/entries.before" || fail 'invalid DefaultEntry preserves previous GRUB output'
for entry in desktop shutdown restart uefi-firmware; do
	"$make_command" -C "$sandbox" --no-print-directory grub/config Password="$password_hash" RootPassword="$password_hash" DefaultEntry="$entry" --always-make > /dev/null || fail "valid DefaultEntry $entry is accepted"
done
pass 'DefaultEntry validation accepts known IDs and rejects unknown IDs'

new_sandbox cleanup-grub
mkdir -p "$sandbox/generated/grub" "$sandbox/generated/kickstart" "$sandbox/clean"
touch "$sandbox/clean/grub" \
	"$sandbox/generated/grub/entries.cfg" \
	"$sandbox/generated/grub/grub.cfg" \
	"$sandbox/generated/efiboot.img" \
	"$sandbox/generated/CleanupTest.iso" \
	"$sandbox/generated/kickstart/common.cfg"
"$make_command" -C "$sandbox" --no-print-directory clean/grub > /dev/null || fail 'clean/grub completes'
[ ! -e "$sandbox/generated/grub/entries.cfg" ] || fail 'clean/grub removes entries.cfg'
[ ! -e "$sandbox/generated/grub/grub.cfg" ] || fail 'clean/grub removes grub.cfg'
[ -f "$sandbox/generated/efiboot.img" ] || fail 'clean/grub preserves the EFI image'
[ -f "$sandbox/generated/CleanupTest.iso" ] || fail 'clean/grub preserves ISOs'
[ -f "$sandbox/generated/kickstart/common.cfg" ] || fail 'clean/grub preserves Kickstarts'
pass 'clean/grub removes only generated GRUB configuration'

new_sandbox cleanup-efi
mkdir -p "$sandbox/generated/grub" "$sandbox/generated/kickstart" "$sandbox/clean"
touch "$sandbox/clean/efi" \
	"$sandbox/generated/efiboot.img" \
	"$sandbox/generated/grub/entries.cfg" \
	"$sandbox/generated/grub/grub.cfg" \
	"$sandbox/generated/CleanupTest.iso" \
	"$sandbox/generated/kickstart/common.cfg"
"$make_command" -C "$sandbox" --no-print-directory clean/efi > /dev/null || fail 'clean/efi completes'
[ ! -e "$sandbox/generated/efiboot.img" ] || fail 'clean/efi removes efiboot.img'
[ -f "$sandbox/generated/grub/entries.cfg" ] || fail 'clean/efi preserves entries.cfg'
[ -f "$sandbox/generated/grub/grub.cfg" ] || fail 'clean/efi preserves grub.cfg'
[ -f "$sandbox/generated/CleanupTest.iso" ] || fail 'clean/efi preserves ISOs'
[ -f "$sandbox/generated/kickstart/common.cfg" ] || fail 'clean/efi preserves Kickstarts'
pass 'clean/efi removes only the generated EFI image'

new_sandbox cleanup-iso
mkdir -p "$sandbox/generated/grub" "$sandbox/clean"
touch "$sandbox/clean/iso" \
	"$sandbox/generated/CleanupTest.iso" \
	"$sandbox/generated/CleanupTest_signed.iso" \
	"$sandbox/generated/efiboot.img" \
	"$sandbox/generated/grub/grub.cfg"
"$make_command" -C "$sandbox" --no-print-directory clean/iso IsoLabel=CleanupTest > /dev/null || fail 'clean/iso completes'
[ ! -e "$sandbox/generated/CleanupTest.iso" ] || fail 'clean/iso removes the unsigned ISO'
[ ! -e "$sandbox/generated/CleanupTest_signed.iso" ] || fail 'clean/iso removes the signed ISO'
[ -f "$sandbox/generated/efiboot.img" ] || fail 'clean/iso preserves the EFI image'
[ -f "$sandbox/generated/grub/grub.cfg" ] || fail 'clean/iso preserves GRUB configuration'
pass 'clean/iso removes both ISO outputs only'

checksum_sandbox="$temporary_root/checksums"
mkdir -p "$checksum_sandbox/downloads"
cp "$project_dir/Makefile" "$checksum_sandbox/Makefile"
iso_name='Fedora-Workstation-Live-45-1.4.x86_64.iso'
checksum_name='Fedora-Workstation-45-1.4-x86_64-CHECKSUM'
iso_path="$checksum_sandbox/downloads/$iso_name"
checksum_path="$checksum_sandbox/downloads/$checksum_name"

run_checksum_case() {
	case_name=$1
	expected_status=$2
	content=$3
	rm -f "$iso_path"
	printf 'official image' > "$iso_path"
	printf '%s' "$content" > "$checksum_path"
	set +e
	"$make_command" -C "$checksum_sandbox" --no-print-directory "$iso_path" DownloadsFolder="$checksum_sandbox/downloads" Downloader=true GPG_VERIFY=true SHA_SUM="$sha_sum" > /dev/null 2>&1
	status=$?
	set -e
	if [ "$expected_status" -eq 0 ]; then
		[ "$status" -eq 0 ] || fail "$case_name checksum is accepted"
		[ -f "$iso_path" ] || fail "$case_name checksum preserves valid ISO"
	else
		[ "$status" -ne 0 ] || fail "$case_name checksum is rejected"
		[ ! -e "$iso_path" ] || fail "$case_name checksum removes invalid ISO"
	fi
	pass "$case_name checksum handling"
}

printf 'official image' > "$iso_path"
actual_hash=$($sha_sum "$iso_path" | cut -d' ' -f1)
run_checksum_case 'matching' 0 "SHA256 ($iso_name) = $actual_hash
"
run_checksum_case 'corrupt' 1 "SHA256 ($iso_name) = 0000000000000000000000000000000000000000000000000000000000000000
"
run_checksum_case 'missing-entry' 1 ''
run_checksum_case 'unrelated-entry' 1 "SHA256 (unrelated.iso) = $actual_hash
"
run_checksum_case 'duplicate-entry' 1 "SHA256 ($iso_name) = $actual_hash
SHA256 ($iso_name) = $actual_hash
"
run_checksum_case 'literal-filename' 1 "SHA256 (Fedora-Workstation-Live-45-1.4.x86_64Xiso) = $actual_hash
"

printf 'All regression tests passed.\n'
