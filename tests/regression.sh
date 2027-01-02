#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
make_command=${MAKE:-make}
# A top-level make can export the developer's local configuration. Start hermetic.
unset FedoraVersion FedoraEdition Architecture FullName UserName Password RootPassword \
	EmailAddress WorldRegion CountryCode City Languages KeyboardLayouts NtpPool \
	DefaultEntry TimeZone Downloader FedoraMethod
MAKEFLAGS=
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
	cp "$project_dir/Makefile" "$project_dir/values.default.mk" "$sandbox/"
	cp -R "$project_dir/kickstart" "$project_dir/grub" "$sandbox/"
}

write_values() {
	directory=$1
	username=$2
	default_entry=$3
	escaped_hash=$(printf '%s' "$password_hash" | sed 's/\$/$$/g')
	printf 'Password := %s\nRootPassword := %s\nFullName := Test User\nUserName := %s\nDefaultEntry := %s\nWorldRegion := America\nCity := New_York\n' \
		"$escaped_hash" "$escaped_hash" "$username" "$default_entry" > "$directory/values.mk"
}

# Public Openwall yescrypt-go vector for the test password "test5":
# https://github.com/openwall/yescrypt-go/blob/main/yescrypt_test.go
password_hash='$y$j9T$fqIAg4Vpv9o1MKgWMnyax.$BxkUx27fLJlPOfyIfNEBPzjrDQ95LXKgN5OJii3GL7.'
# OpenSSL vectors for the test password "secret", used only to prove rejection.
legacy_sha512_hash='$6$TestSalt$1nFtwZMeJwDtsp01uefYPopNylCetg3oLAH6Thp90Fj.RoQqmJHL/HLLqujIS1pKFTOBBMr2r9LoWCgc2K.211'
legacy_sha256_hash='$5$TestSalt$OU/thw8FIoRg7aYqJ4j9NpFAL9rtaGzcG0iVYzKi274'
if command -v sha256sum > /dev/null 2>&1; then
	sha_sum='sha256sum'
else
	sha_sum='shasum --algorithm 256'
fi

new_sandbox credentials
if "$make_command" -C "$sandbox" --no-print-directory check/credentials > /dev/null 2>&1; then
	fail 'missing credentials are rejected'
fi
pass 'missing credentials are rejected'

if "$make_command" -C "$sandbox" --no-print-directory check/credentials Password=plaintext RootPassword=plaintext > /dev/null 2>&1; then
	fail 'plaintext credentials are rejected'
fi
pass 'plaintext credentials are rejected'

"$make_command" -C "$sandbox" --no-print-directory check/credentials Password="$password_hash" RootPassword="$password_hash" > /dev/null || fail 'command-line yescrypt hashes are accepted'
pass 'command-line yescrypt hashes are accepted'

for legacy_hash in "$legacy_sha256_hash" "$legacy_sha512_hash"; do
	if "$make_command" -C "$sandbox" --no-print-directory check/credentials Password="$legacy_hash" RootPassword="$legacy_hash" > /dev/null 2>&1; then
		fail 'legacy crypt hashes are rejected'
	fi
done
pass 'legacy SHA-256 and SHA-512 hashes are rejected'

nondefault_parameters_hash=$(printf '%s' "$password_hash" | sed 's/j9T/j8T/')
short_salt_hash=$(printf '%s' "$password_hash" | sed 's/fqIAg4Vpv9o1MKgWMnyax\./TestSalt/')
short_checksum_hash=$(printf '%s' "$password_hash" | sed 's/.$//')
for invalid_hash in "$nondefault_parameters_hash" "$short_salt_hash" "$short_checksum_hash"; do
	if "$make_command" -C "$sandbox" --no-print-directory check/credentials Password="$invalid_hash" RootPassword="$invalid_hash" > /dev/null 2>&1; then
		fail 'invalid yescrypt hashes are rejected'
	fi
done
pass 'invalid yescrypt parameters, salts, and checksums are rejected'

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

certificate_summary() {
	"$make_command" -C "$sandbox" --no-print-directory summary PP_command= PP_section= PP_variable= PP_input= EOC= | sed -n '/^certificates$/,/^extract$/p'
}

new_sandbox summary-certificate
write_values "$sandbox" admin shutdown
certificate_summary_output=$(certificate_summary)
printf '%s\n' "$certificate_summary_output" | grep -F 'FullName            : Test User' > /dev/null || fail 'summary omits FullName from certificate values'
printf '%s\n' "$certificate_summary_output" | grep -F 'City                : New_York' > /dev/null || fail 'summary omits City from certificate values'
if printf '%s\n' "$certificate_summary_output" | grep -F -e 'CountryCode' -e 'EmailAddress' -e 'subject:' > /dev/null; then
	fail 'summary lists undefined certificate fields or a raw subject'
fi
printf '\nCountryCode := US\nEmailAddress := test@example.com\n' >> "$sandbox/values.mk"
certificate_summary_output=$(certificate_summary)
printf '%s\n' "$certificate_summary_output" | grep -F 'CountryCode         : US' > /dev/null || fail 'summary omits provided CountryCode'
printf '%s\n' "$certificate_summary_output" | grep -F 'EmailAddress        : test@example.com' > /dev/null || fail 'summary omits provided EmailAddress'
sed -e '/^CountryCode :=/d' -e '/^City :=/d' -e '/^EmailAddress :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
certificate_summary_output=$(certificate_summary)
printf '%s\n' "$certificate_summary_output" | grep -F 'FullName            : Test User' > /dev/null || fail 'summary omits remaining certificate values'
if printf '%s\n' "$certificate_summary_output" | grep -F -e 'CountryCode' -e 'City' -e 'EmailAddress' > /dev/null; then
	fail 'summary lists certificate fields after they are removed'
fi
pass 'summary lists defined certificate values only'

new_sandbox iso-guard
printf 'FullName := Test User\nUserName := admin\n' > "$sandbox/values.mk"
if "$make_command" -C "$sandbox" --no-print-directory iso > "$sandbox/output" 2>&1; then
	fail 'ISO build requires credentials before downloading'
fi
grep -F 'Password and RootPassword must be default-parameter yescrypt hashes' "$sandbox/output" > /dev/null || fail 'ISO guard fails for missing credentials'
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
write_values "$sandbox" admin shutdown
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

new_sandbox configuration
write_values "$sandbox" first shutdown
"$make_command" -C "$sandbox" --no-print-directory evaluate grub/config > /dev/null || fail 'initial values.mk build'
common_config="$sandbox/generated/kickstart/common.cfg"
entries_config="$sandbox/generated/grub/entries.cfg"
grep -F "rootpw --iscrypted '$password_hash'" "$common_config" > /dev/null || fail 'values.mk hash renders literally'
before=$(stat -f %m "$common_config" 2>/dev/null || stat -c %Y "$common_config")
entries_before=$(stat -f %m "$entries_config" 2>/dev/null || stat -c %Y "$entries_config")
sleep 1
"$make_command" -C "$sandbox" --no-print-directory evaluate grub/config > /dev/null || fail 'unchanged values.mk build'
after=$(stat -f %m "$common_config" 2>/dev/null || stat -c %Y "$common_config")
entries_after=$(stat -f %m "$entries_config" 2>/dev/null || stat -c %Y "$entries_config")
[ "$before" = "$after" ] || fail 'unchanged values.mk rebuilds Kickstarts'
[ "$entries_before" = "$entries_after" ] || fail 'unchanged values.mk rebuilds GRUB'
sleep 1
write_values "$sandbox" second desktop
"$make_command" -C "$sandbox" --no-print-directory evaluate grub/config > /dev/null || fail 'edited values.mk build'
grep -F -- '--name second ' "$common_config" > /dev/null || fail 'values.mk edit rebuilds Kickstarts'
grep -F 'default=desktop' "$entries_config" > /dev/null || fail 'values.mk edit rebuilds GRUB'
pass 'values.mk timestamps invalidate changed artifacts only'

new_sandbox default-configuration
write_values "$sandbox" admin shutdown
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'initial values.default.mk build'
common_config="$sandbox/generated/kickstart/common.cfg"
grep -F 'timesource --ntp-pool 2.fedora.pool.ntp.org' "$common_config" > /dev/null || fail 'values.default.mk supplies defaults'
sleep 1
printf '\nNtpPool := 1.fedora.pool.ntp.org\n' >> "$sandbox/values.default.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'edited values.default.mk build'
grep -F 'timesource --ntp-pool 1.fedora.pool.ntp.org' "$common_config" > /dev/null || fail 'values.default.mk edit rebuilds Kickstarts'
pass 'values.default.mk supplies defaults and timestamps invalidate artifacts'

new_sandbox assignment-precedence
write_values "$sandbox" admin shutdown
common_config="$sandbox/generated/kickstart/common.cfg"
NtpPool=environment.invalid "$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'initial assignment precedence build'
grep -F 'timesource --ntp-pool 2.fedora.pool.ntp.org' "$common_config" > /dev/null || fail 'artifact-only := default does not override environment'
sleep 1
printf '\nNtpPool := local.invalid\n' >> "$sandbox/values.mk"
NtpPool=environment.invalid "$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'local assignment precedence build'
grep -F 'timesource --ntp-pool local.invalid' "$common_config" > /dev/null || fail 'local := assignment does not override environment and defaults'
"$make_command" -C "$sandbox" --no-print-directory --always-make evaluate NtpPool=command-line.invalid > /dev/null || fail 'command-line assignment precedence build'
grep -F 'timesource --ntp-pool command-line.invalid' "$common_config" > /dev/null || fail 'command-line assignment does not override := assignments'
pass 'assignment operators preserve environment, local, and command-line precedence'

new_sandbox missing-configuration
if "$make_command" -C "$sandbox" --no-print-directory iso > "$sandbox/output" 2>&1; then
	fail 'artifact build requires values.mk'
fi
grep -F 'Create values.mk for artifact builds' "$sandbox/output" > /dev/null || fail 'missing values.mk error is actionable'
mkdir -p "$sandbox/downloads"
download_output=$("$make_command" -C "$sandbox" --no-print-directory --dry-run download DownloadsFolder="$sandbox/downloads") || fail 'download does not require values.mk'
printf '%s\n' "$download_output" | grep -F 'Fedora-Workstation-Live-45-1.4.x86_64.iso' > /dev/null || fail 'download uses values.default.mk without values.mk'
environment_download_output=$(FedoraVersion=44-1.0 "$make_command" -C "$sandbox" --no-print-directory --dry-run download DownloadsFolder="$sandbox/downloads") || fail 'download accepts environment overrides without values.mk'
printf '%s\n' "$environment_download_output" | grep -F 'Fedora-Workstation-Live-44-1.0.x86_64.iso' > /dev/null || fail 'environment overrides values.default.mk for download'
pass 'artifact builds require values.mk but downloads do not'

new_sandbox direct-missing-configuration
if "$make_command" -C "$sandbox" --no-print-directory generated/certificates/MOK.pem > "$sandbox/output" 2>&1; then
	fail 'direct certificate target requires values.mk'
fi
grep -F 'Create values.mk for artifact builds' "$sandbox/output" > /dev/null || fail 'direct certificate guard is actionable'
for name in MOK.pem MOK.der MOK.priv; do
	[ ! -e "$sandbox/generated/certificates/$name" ] || fail "direct certificate guard creates $name"
done
if "$make_command" -C "$sandbox" --no-print-directory generated/kickstart/common.cfg Password="$password_hash" RootPassword="$password_hash" > "$sandbox/output" 2>&1; then
	fail 'direct Kickstart target requires values.mk'
fi
grep -F 'Create values.mk for artifact builds' "$sandbox/output" > /dev/null || fail 'direct Kickstart guard is actionable'
[ ! -e "$sandbox/generated/kickstart/common.cfg" ] || fail 'direct Kickstart guard creates common.cfg'
pass 'direct artifact targets require values.mk'

fake_openssl="$temporary_root/fake-openssl"
cat > "$fake_openssl" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$FAKE_OPENSSL_LOG"
keyout=
out=
while [ "$#" -gt 0 ]; do
	case "$1" in
		-keyout)
			keyout=$2
			shift 2
			;;
		-out)
			out=$2
			shift 2
			;;
		*)
			shift
			;;
	esac
done
if [ -n "$keyout" ]; then
	printf 'test key\n' > "$keyout"
fi
if [ -n "$out" ]; then
	printf 'test certificate\n' > "$out"
fi
EOF
chmod +x "$fake_openssl"

run_openssl_target() {
	openssl_target=$1
	shift
	FAKE_OPENSSL_LOG="$sandbox/openssl.log" \
	"$make_command" -C "$sandbox" --no-print-directory "$@" "$openssl_target" \
		OPENSSL="$fake_openssl"
}

new_sandbox missing-fullname
write_values "$sandbox" admin shutdown
sed '/^FullName :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
if "$make_command" -C "$sandbox" --no-print-directory evaluate > "$sandbox/output" 2>&1; then
	fail 'evaluate requires FullName'
fi
grep -F 'FullName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'evaluate FullName error is actionable'
[ ! -e "$sandbox/generated/kickstart/common.cfg" ] || fail 'evaluate without FullName creates common.cfg'
if "$make_command" -C "$sandbox" --no-print-directory generated/kickstart/common.cfg > "$sandbox/output" 2>&1; then
	fail 'direct Kickstart target requires FullName'
fi
grep -F 'FullName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'direct Kickstart FullName error is actionable'
[ ! -e "$sandbox/generated/kickstart/common.cfg" ] || fail 'direct Kickstart without FullName creates common.cfg'
if "$make_command" -C "$sandbox" --no-print-directory grub/config > "$sandbox/output" 2>&1; then
	fail 'grub/config requires FullName'
fi
grep -F 'FullName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'grub/config FullName error is actionable'
[ ! -e "$sandbox/generated/grub/entries.cfg" ] || fail 'grub/config without FullName creates entries.cfg'
: > "$sandbox/openssl.log"
if run_openssl_target certificates > "$sandbox/output" 2>&1; then
	fail 'certificates requires FullName'
fi
grep -F 'FullName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'certificates FullName error is actionable'
[ ! -s "$sandbox/openssl.log" ] || fail 'certificates without FullName invokes OpenSSL'
if run_openssl_target generated/certificates/MOK.der > "$sandbox/output" 2>&1; then
	fail 'direct certificate target requires FullName'
fi
grep -F 'FullName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'direct certificate FullName error is actionable'
[ ! -s "$sandbox/openssl.log" ] || fail 'direct certificate without FullName invokes OpenSSL'
mkdir -p "$sandbox/downloads"
if "$make_command" -C "$sandbox" --no-print-directory iso DownloadsFolder="$sandbox/downloads" Downloader=true GPG_VERIFY=true > "$sandbox/output" 2>&1; then
	fail 'iso requires FullName'
fi
grep -F 'FullName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'iso FullName error is actionable'
[ ! -e "$sandbox/generated/Fedora_45-1.4_x86_64.iso" ] || fail 'iso without FullName creates an ISO'
pass 'FullName is required for public and direct identity artifacts'

new_sandbox missing-username
write_values "$sandbox" admin shutdown
sed '/^UserName :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
if "$make_command" -C "$sandbox" --no-print-directory evaluate > "$sandbox/output" 2>&1; then
	fail 'evaluate requires UserName'
fi
grep -F 'UserName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'evaluate UserName error is actionable'
[ ! -e "$sandbox/generated/kickstart/common.cfg" ] || fail 'evaluate without UserName creates common.cfg'
if "$make_command" -C "$sandbox" --no-print-directory grub/config > "$sandbox/output" 2>&1; then
	fail 'grub/config requires UserName'
fi
grep -F 'UserName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'grub/config UserName error is actionable'
[ ! -e "$sandbox/generated/grub/entries.cfg" ] || fail 'grub/config without UserName creates entries.cfg'
if "$make_command" -C "$sandbox" --no-print-directory generated/grub/entries.cfg > "$sandbox/output" 2>&1; then
	fail 'direct GRUB target requires UserName'
fi
grep -F 'UserName must be set in values.mk' "$sandbox/output" > /dev/null || fail 'direct GRUB UserName error is actionable'
[ ! -e "$sandbox/generated/grub/entries.cfg" ] || fail 'direct GRUB target without UserName creates entries.cfg'
pass 'configuration requires UserName for public and direct artifacts'

new_sandbox certificate-email
write_values "$sandbox" admin shutdown
printf '\nCountryCode := US\n' >> "$sandbox/values.mk"
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output" 2>&1 || fail 'certificate without email completes'
for name in MOK.pem MOK.der MOK.priv; do
	[ -s "$sandbox/generated/certificates/$name" ] || fail "certificate without email creates $name"
done
grep -F -- '-subj /C=US/L=New_York/CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject includes FullName'
if grep -F 'emailAddress' "$sandbox/openssl.log" > /dev/null; then
	fail 'certificate subject includes an unset email address'
fi
sleep 1
printf '\nEmailAddress := test@example.com\n' >> "$sandbox/values.mk"
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output-second" 2>&1 || fail 'certificate with email completes'
grep -F '/emailAddress=test@example.com' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject includes a provided email address'
pass 'certificate email is optional and included when provided'

new_sandbox certificate-country
write_values "$sandbox" admin shutdown
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output" 2>&1 || fail 'certificate without country completes'
grep -F -- '-subj /L=New_York/CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject omits an unset country code'
if grep -F -- '/C=' "$sandbox/openssl.log" > /dev/null; then
	fail 'certificate subject includes an unset country code'
fi
sleep 1
printf '\nCountryCode := FR\n' >> "$sandbox/values.mk"
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output-second" 2>&1 || fail 'certificate with country completes'
grep -F -- '-subj /C=FR/L=New_York/CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject includes a provided country code'
pass 'certificate country is optional and included when provided'

new_sandbox certificate-city
write_values "$sandbox" admin shutdown
sed '/^City :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'UTC fallback build'
grep -F 'timezone --utc UTC' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'unset City and TimeZone do not default to UTC'
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output" 2>&1 || fail 'certificate without City completes'
grep -F -- '-subj /CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject omits an unset City'
if grep -F -e '/C=' -e '/L=' "$sandbox/openssl.log" > /dev/null; then
	fail 'certificate subject includes unset location fields'
fi
sleep 1
printf '\nCity := New_York\n' >> "$sandbox/values.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'City timezone derivation build'
grep -F 'timezone --utc America/New_York' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'City does not derive WorldRegion/City timezone'
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output-second" 2>&1 || fail 'certificate with City completes'
grep -F -- '-subj /L=New_York/CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject includes a provided City'
sleep 1
sed '/^City :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
printf '\nCountryCode := US\nTimeZone := Europe/Paris\n' >> "$sandbox/values.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'explicit timezone build'
grep -F 'timezone --utc Europe/Paris' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'explicit TimeZone does not override UTC fallback'
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output-third" 2>&1 || fail 'certificate with CountryCode but without City completes'
grep -F -- '-subj /C=US/CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'certificate subject with CountryCode omits an unset City'
if grep -F -- '/L=' "$sandbox/openssl.log" > /dev/null; then
	fail 'certificate subject includes City after it is removed'
fi
pass 'City is optional and timezone falls back to UTC'

new_sandbox world-region
write_values "$sandbox" admin shutdown
sed '/^WorldRegion :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'WorldRegion UTC fallback build'
grep -F 'timezone --utc UTC' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'City without WorldRegion does not default to UTC'
: > "$sandbox/openssl.log"
run_openssl_target certificates > "$sandbox/output" 2>&1 || fail 'certificate without WorldRegion completes'
grep -F -- '-subj /L=New_York/CN=Test User' "$sandbox/openssl.log" > /dev/null || fail 'WorldRegion changes the certificate subject'
sleep 1
printf '\nWorldRegion := America\n' >> "$sandbox/values.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'WorldRegion timezone derivation build'
grep -F 'timezone --utc America/New_York' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'WorldRegion and City do not derive a timezone'
sleep 1
sed -e '/^WorldRegion :=/d' -e '/^City :=/d' "$sandbox/values.mk" > "$sandbox/values.mk.tmp"
mv "$sandbox/values.mk.tmp" "$sandbox/values.mk"
"$make_command" -C "$sandbox" --no-print-directory evaluate > /dev/null || fail 'empty location UTC fallback build'
grep -F 'timezone --utc UTC' "$sandbox/generated/kickstart/common.cfg" > /dev/null || fail 'unset WorldRegion and City do not default to UTC'
pass 'WorldRegion is optional and timezone falls back to UTC'

new_sandbox invalid-shard
write_values "$sandbox" admin shutdown
printf '%%shard does_not_exist\n' >> "$sandbox/kickstart/entry_minimal.cfg"
if "$make_command" -C "$sandbox" --no-print-directory evaluate Password="$password_hash" RootPassword="$password_hash" > "$sandbox/output" 2>&1; then
	fail 'missing shard reference is rejected'
fi
grep -F 'missing shard does_not_exist (expected kickstart/does_not_exist.cfg)' "$sandbox/output" > /dev/null || fail 'missing shard error is actionable'
pass 'missing shard reference is rejected'

new_sandbox invalid-default
write_values "$sandbox" admin shutdown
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

fake_echo="$temporary_root/fake-echo"
cat > "$fake_echo" <<'EOF'
#!/bin/sh
sleep 1
printf '%s\n' "$*"
EOF
chmod +x "$fake_echo"

new_extraction_sandbox() {
	new_sandbox "$1"
	mkdir -p "$sandbox/downloads"
	printf 'official image\n' > "$sandbox/official.iso"
	official_iso_hash=$($sha_sum "$sandbox/official.iso" | cut -d' ' -f1)
	printf 'SHA256 (official.iso) = %s\n' "$official_iso_hash" > "$sandbox/official.checksum"
	touch "$sandbox/fedora.gpg"
	touch "$sandbox/official.checksum"
	touch "$sandbox/official.iso"
	write_values "$sandbox" admin shutdown
	: > "$sandbox/xorriso.log"
}

run_extract_target() {
	extract_target=$1
	omit_name=$2
	failure_mode=$3
	shift 3
	FAKE_XORRISO_LOG="$sandbox/xorriso.log" \
	FAKE_XORRISO_OMIT="$omit_name" \
	FAKE_XORRISO_FAIL="$failure_mode" \
	"$make_command" -C "$sandbox" --no-print-directory "$@" "$extract_target" \
		OfficialIso="$sandbox/official.iso" \
		OfficialChecksum="$sandbox/official.checksum" \
		FedoraKey="$sandbox/fedora.gpg" \
		DownloadsFolder="$sandbox/downloads" \
		Downloader=true GPG_VERIFY=true SHA_SUM="$sha_sum" \
		XORRISO="$fake_xorriso"
}

run_extract() {
	run_extract_target extract "${1:-}" "${2:-0}"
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

new_extraction_sandbox extraction-direct-missing-configuration
rm -f "$sandbox/values.mk"
if run_extract_target extracted/BOOTX64.EFI '' 0 > "$sandbox/output" 2>&1; then
	fail 'direct extraction requires values.mk'
fi
grep -F 'Create values.mk for artifact builds' "$sandbox/output" > /dev/null || fail 'direct extraction guard is actionable'
[ ! -s "$sandbox/xorriso.log" ] || fail 'direct extraction guard invokes xorriso'
for name in BOOTX64.EFI grubx64.efi mmx64.efi; do
	[ ! -e "$sandbox/extracted/$name" ] || fail "direct extraction guard creates $name"
done
pass 'direct extraction requires values.mk before xorriso'

new_extraction_sandbox extraction-parallel-missing-configuration
rm -f "$sandbox/values.mk"
if run_extract_target extract '' 0 -j2 ECHO="$fake_echo" > "$sandbox/output" 2>&1; then
	fail 'parallel extraction requires values.mk'
fi
grep -F 'Create values.mk for artifact builds' "$sandbox/output" > /dev/null || fail 'parallel extraction guard is actionable'
[ ! -s "$sandbox/xorriso.log" ] || fail 'parallel extraction guard invokes xorriso'
pass 'parallel extraction stops before xorriso without values.mk'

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

checksum_sandbox="$temporary_root/checksums"
mkdir -p "$checksum_sandbox/downloads"
cp "$project_dir/Makefile" "$project_dir/values.default.mk" "$checksum_sandbox/"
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
