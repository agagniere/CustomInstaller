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

new_sandbox summary-credentials
summary_output=$("$make_command" -C "$sandbox" --no-print-directory summary Password= RootPassword= 2>&1)
printf '%s\n' "$summary_output" | grep -F 'Password            : [missing]' > /dev/null || fail 'summary marks an unset password as missing'
printf '%s\n' "$summary_output" | grep -F 'RootPassword        : [missing]' > /dev/null || fail 'summary marks an unset root password as missing'
pass 'summary marks unset credentials as missing'

summary_output=$("$make_command" -C "$sandbox" --no-print-directory summary Password=dummy-password RootPassword=dummy-root-password 2>&1)
printf '%s\n' "$summary_output" | grep -F 'Password            : [hidden]' > /dev/null || fail 'summary hides a provided password'
printf '%s\n' "$summary_output" | grep -F 'RootPassword        : [hidden]' > /dev/null || fail 'summary hides a provided root password'
if printf '%s\n' "$summary_output" | grep -F '[missing]' > /dev/null; then
	fail 'summary marks provided credentials as missing'
fi
if printf '%s\n' "$summary_output" | grep -F -e 'dummy-password' -e 'dummy-root-password' > /dev/null; then
	fail 'summary exposes credential values'
fi
pass 'summary hides provided credentials without marking them missing'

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

new_sandbox shasum-variable
shasum_output=$("$make_command" -C "$sandbox" --no-print-directory --dry-run check/shasum SHA_SUM=custom-sha-sum SHA256SUM=legacy-sha-sum 2>&1)
printf '%s\n' "$shasum_output" | grep -F 'command -v custom-sha-sum' > /dev/null || fail 'check/shasum uses SHA_SUM'
if printf '%s\n' "$shasum_output" | grep -F 'command -v legacy-sha-sum' > /dev/null; then
	fail 'check/shasum still uses SHA256SUM'
fi
pass 'check/shasum uses SHA_SUM instead of SHA256SUM'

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

fake_xorriso="$temporary_root/fake-xorriso"
cat > "$fake_xorriso" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$FAKE_XORRISO_LOG"
if [ "${FAKE_XORRISO_FAIL:-0}" = 1 ]; then
	printf 'simulated xorriso failure\n' >&2
	exit 1
fi
while [ "$#" -gt 0 ]; do
	if [ "$1" = '-extract' ]; then
		source_path=$2
		destination=$3
		shift 3
		name=${destination##*/}
		if [ "${FAKE_XORRISO_OMIT:-}" != "$name" ]; then
			mkdir -p "${destination%/*}"
			printf '%s\n' "$source_path" > "$destination"
		fi
	else
		shift
	fi
done
EOF
chmod +x "$fake_xorriso"

new_extraction_sandbox() {
	new_sandbox "$1"
	mkdir -p "$sandbox/downloads"
	printf 'official image\n' > "$sandbox/official.iso"
	official_iso_hash=$($sha_sum "$sandbox/official.iso" | cut -d' ' -f1)
	printf 'SHA256 (official.iso) = %s\n' "$official_iso_hash" > "$sandbox/official.checksum"
	touch "$sandbox/fedora.gpg"
	touch "$sandbox/official.checksum"
	touch "$sandbox/official.iso"
	: > "$sandbox/xorriso.log"
}

run_extract() {
	FAKE_XORRISO_LOG="$sandbox/xorriso.log" \
	FAKE_XORRISO_OMIT="${1:-}" \
	FAKE_XORRISO_FAIL="${2:-0}" \
	"$make_command" -C "$sandbox" --no-print-directory extract \
		OfficialIso="$sandbox/official.iso" \
		OfficialChecksum="$sandbox/official.checksum" \
		FedoraKey="$sandbox/fedora.gpg" \
		DownloadsFolder="$sandbox/downloads" \
		Downloader=true GPG_VERIFY=true SHA_SUM="$sha_sum" \
		XORRISO="$fake_xorriso"
}

new_extraction_sandbox extraction-success
run_extract > "$sandbox/output" 2>&1 || fail 'successful extraction completes'
call_count=$(wc -l < "$sandbox/xorriso.log" | tr -d '[:space:]')
[ "$call_count" -eq 1 ] || fail 'extraction uses one xorriso invocation'
for name in BOOTX64.EFI grubx64.efi mmx64.efi; do
	[ -s "$sandbox/extracted/$name" ] || fail "extraction creates $name"
	grep -F -- "-extract /EFI/BOOT/$name" "$sandbox/xorriso.log" > /dev/null || fail "extraction requests $name"
done
[ ! -e "$sandbox/extracted/.extract.tmp" ] || fail 'successful extraction removes its temporary directory'
pass 'extract uses one xorriso invocation for all bootloaders'
run_extract > "$sandbox/output-second" 2>&1 || fail 'unchanged extraction completes'
call_count=$(wc -l < "$sandbox/xorriso.log" | tr -d '[:space:]')
[ "$call_count" -eq 1 ] || fail 'unchanged extraction does not rerun xorriso'
pass 'unchanged extraction is a no-op'

new_extraction_sandbox extraction-command-failure
if run_extract '' 1 > "$sandbox/output" 2>&1; then
	fail 'xorriso failure is propagated'
fi
grep -F 'simulated xorriso failure' "$sandbox/output" > /dev/null || fail 'xorriso failure diagnostic is preserved'
[ ! -e "$sandbox/extracted/.extract.tmp" ] || fail 'failed extraction removes its temporary directory'
for name in BOOTX64.EFI grubx64.efi mmx64.efi; do
	[ ! -e "$sandbox/extracted/$name" ] || fail 'failed extraction leaves partial outputs'
done
pass 'xorriso failure is propagated without partial outputs'

for omitted in BOOTX64.EFI grubx64.efi mmx64.efi; do
	new_extraction_sandbox "extraction-missing-$omitted"
	if run_extract "$omitted" > "$sandbox/output" 2>&1; then
		fail "missing $omitted is rejected"
	fi
	grep -F "Missing or empty extracted bootloader: extracted/$omitted" "$sandbox/output" > /dev/null || fail "missing $omitted has an actionable error"
	[ ! -e "$sandbox/extracted/.extract.tmp" ] || fail "missing $omitted removes its temporary directory"
	for name in BOOTX64.EFI grubx64.efi mmx64.efi; do
		[ ! -e "$sandbox/extracted/$name" ] || fail "missing $omitted leaves partial outputs"
	done
	pass "missing $omitted is rejected without partial outputs"
done

fake_sbsign="$temporary_root/fake-sbsign"
cat > "$fake_sbsign" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$FAKE_SBSIGN_LOG"
if [ "${FAKE_SBSIGN_FAIL:-0}" = 1 ]; then
	printf 'simulated sbsign failure\n' >&2
	exit 1
fi
output=
input=
while [ "$#" -gt 0 ]; do
	case "$1" in
		--output)
			output=$2
			shift 2
			;;
		--key|--cert)
			shift 2
			;;
		*)
			input=$1
			shift
			;;
	esac
done
if [ -z "$output" ] || [ -z "$input" ]; then
	exit 2
fi
mkdir -p "${output%/*}"
cp "$input" "$output"
printf 'signed\n' >> "$output"
EOF
chmod +x "$fake_sbsign"

fake_sbverify="$temporary_root/fake-sbverify"
cat > "$fake_sbverify" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$FAKE_SBVERIFY_LOG"
if [ "${FAKE_SBVERIFY_FAIL:-0}" = 1 ]; then
	printf 'simulated sbverify failure\n' >&2
	exit 1
fi
for last in "$@"; do :; done
test -s "$last"
EOF
chmod +x "$fake_sbverify"

new_signing_sandbox() {
	new_extraction_sandbox "$1"
	run_extract > /dev/null 2>&1 || fail 'signing sandbox extraction'
	mkdir -p "$sandbox/generated/certificates"
	printf 'private key\n' > "$sandbox/generated/certificates/MOK.priv"
	printf 'public DER\n' > "$sandbox/generated/certificates/MOK.der"
	printf 'public PEM\n' > "$sandbox/generated/certificates/MOK.pem"
	: > "$sandbox/sbsign.log"
	: > "$sandbox/sbverify.log"
}

run_signing_make() {
	sbsign_failure=$1
	sbverify_failure=$2
	shift 2
	FAKE_SBSIGN_LOG="$sandbox/sbsign.log" \
	FAKE_SBVERIFY_LOG="$sandbox/sbverify.log" \
	FAKE_SBSIGN_FAIL="$sbsign_failure" \
	FAKE_SBVERIFY_FAIL="$sbverify_failure" \
	"$make_command" -C "$sandbox" --no-print-directory "$@" \
		OfficialIso="$sandbox/official.iso" \
		OfficialChecksum="$sandbox/official.checksum" \
		FedoraKey="$sandbox/fedora.gpg" \
		DownloadsFolder="$sandbox/downloads" \
		Downloader=true GPG_VERIFY=true SHA_SUM="$sha_sum" \
		SBSIGN="$fake_sbsign" SBVERIFY="$fake_sbverify"
}

new_signing_sandbox signing-success
run_signing_make 0 0 generated/signed/grubx64.efi > "$sandbox/output" 2>&1 || fail 'MOK-signed GRUB builds'
[ -s "$sandbox/generated/signed/grubx64.efi" ] || fail 'signed GRUB output exists'
grep -F -- '--key generated/certificates/MOK.priv' "$sandbox/sbsign.log" > /dev/null || fail 'sbsign uses the MOK private key'
grep -F -- '--cert generated/certificates/MOK.pem' "$sandbox/sbsign.log" > /dev/null || fail 'sbsign uses the MOK certificate'
grep -F -- 'extracted/grubx64.efi' "$sandbox/sbsign.log" > /dev/null || fail 'sbsign signs the official GRUB'
grep -F -- '--cert generated/certificates/MOK.pem' "$sandbox/sbverify.log" > /dev/null || fail 'sbverify checks the MOK signature'
[ ! -e "$sandbox/generated/signed/grubx64.efi.tmp" ] || fail 'signing removes its temporary output'
pass 'signed GRUB uses the official input and MOK credentials'

new_signing_sandbox signing-failure
if run_signing_make 1 0 generated/signed/grubx64.efi > "$sandbox/output" 2>&1; then
	fail 'sbsign failure is propagated'
fi
grep -F 'simulated sbsign failure' "$sandbox/output" > /dev/null || fail 'sbsign failure diagnostic is preserved'
[ ! -e "$sandbox/generated/signed/grubx64.efi" ] || fail 'failed signing leaves no signed GRUB'
[ ! -e "$sandbox/generated/signed/grubx64.efi.tmp" ] || fail 'failed signing removes temporary output'
pass 'sbsign failure is propagated without output'

new_signing_sandbox signing-verify-failure
if run_signing_make 0 1 generated/signed/grubx64.efi > "$sandbox/output" 2>&1; then
	fail 'sbverify failure is propagated'
fi
grep -F 'simulated sbverify failure' "$sandbox/output" > /dev/null || fail 'sbverify failure diagnostic is preserved'
[ ! -e "$sandbox/generated/signed/grubx64.efi" ] || fail 'failed verification leaves no signed GRUB'
[ ! -e "$sandbox/generated/signed/grubx64.efi.tmp" ] || fail 'failed verification removes temporary output'
pass 'sbverify failure is propagated without output'

new_sandbox signing-guard
if "$make_command" -C "$sandbox" --no-print-directory signed-iso > "$sandbox/output" 2>&1; then
	fail 'signed ISO build requires credentials before downloading'
fi
if find "$sandbox" -type f -name '*.iso' | grep . > /dev/null; then
	fail 'signed ISO guard does not create downloads'
fi
pass 'signed ISO build requires credentials before downloading'

new_sandbox signing-graph
graph_output=$("$make_command" -C "$sandbox" --no-print-directory --dry-run signed-iso Password=dummy RootPassword=dummy 2>&1) || fail 'signed-iso dry-run completes'
printf '%s\n' "$graph_output" | grep -F -- '--key generated/certificates/MOK.priv' > /dev/null || fail 'signed graph includes MOK signing'
printf '%s\n' "$graph_output" | grep -F -- 'mcopy -o -i' > /dev/null || fail 'signed graph replaces GRUB in the EFI image'
printf '%s\n' "$graph_output" | grep -F -- '-map generated/certificates/MOK.der MOK.der' > /dev/null || fail 'signed ISO maps the public MOK'
printf '%s\n' "$graph_output" | grep -F -- 'generated/signed/efiboot.img' > /dev/null || fail 'signed ISO appends the signed EFI image'
if printf '%s\n' "$graph_output" | grep -F -- '-map generated/certificates/MOK.priv' > /dev/null; then
	fail 'signed ISO maps the private MOK'
fi
pass 'signed ISO graph uses signed GRUB and only the public MOK'

unsigned_output=$("$make_command" -C "$sandbox" --no-print-directory --dry-run iso Password=dummy RootPassword=dummy 2>&1) || fail 'unsigned iso dry-run completes'
if printf '%s\n' "$unsigned_output" | grep -F -e 'sbsign' -e 'sbverify' -e 'generated/signed' > /dev/null; then
	fail 'unsigned ISO requires the signing flow'
fi
pass 'unsigned ISO remains independent of signing tools'

new_sandbox cleanup-signed
mkdir -p "$sandbox/generated/signed" "$sandbox/clean"
touch "$sandbox/clean/signed" \
	"$sandbox/generated/signed/grubx64.efi" \
	"$sandbox/generated/signed/efiboot.img" \
	"$sandbox/generated/CleanupTest_signed.iso" \
	"$sandbox/generated/CleanupTest.iso" \
	"$sandbox/generated/efiboot.img"
"$make_command" -C "$sandbox" --no-print-directory clean/signed IsoLabel=CleanupTest > /dev/null || fail 'clean/signed completes'
[ ! -e "$sandbox/generated/signed" ] || fail 'clean/signed removes signed intermediates'
[ ! -e "$sandbox/generated/CleanupTest_signed.iso" ] || fail 'clean/signed removes the signed ISO'
[ -f "$sandbox/generated/CleanupTest.iso" ] || fail 'clean/signed preserves the unsigned ISO'
[ -f "$sandbox/generated/efiboot.img" ] || fail 'clean/signed preserves the unsigned EFI image'
pass 'clean/signed removes only self-signed artifacts'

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
