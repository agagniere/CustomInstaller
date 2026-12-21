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
