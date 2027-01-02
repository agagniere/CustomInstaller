# Repository guide

## Project overview

This repository builds a customized Fedora installation ISO from an official Fedora ISO. It is a Make-driven image pipeline, not an application with source packages or a conventional test suite. The main implementation is `Makefile`; `values.default.mk` contains tracked non-secret defaults, while ignored `values.mk` holds local personal overrides. `kickstart/` contains Anaconda Kickstart templates and `grub/` contains the static portions of the generated boot menu.

The ISO dependency chain:

1. Downloads Fedora's GPG key, signed checksum file, and official ISO into the user's Downloads directory.
2. Verifies the checksum signature with `gpgv`, then verifies the ISO against that checksum.
3. Extracts the EFI bootloaders from the official ISO.
4. Substitutes configuration values into every `kickstart/*.cfg` template.
5. Generates GRUB entries from templates named `kickstart/entry_*.cfg`.
6. Builds an EFI FAT image and appends it to a copy of the official ISO, adding the generated GRUB configuration and kickstart files.

The separate `certificates` target generates a self-signed Machine Owner Key certificate and private key, but it is not a prerequisite of `iso`. This is partial groundwork for a possible Secure Boot workflow. Bootloader/MOK signing is known to be achievable, but the remaining integration has not been implemented here because there is currently no use case. The `SignedIsoImage` variable is also not wired into the build, and `make iso` does not enroll a MOK, invoke custom bootloader signing, or produce `SignedIsoImage`.

## Essential commands

Run commands from the repository root with GNU Make 4.3 or newer. Examples use `make`; on the observed macOS host, system Make is 3.81 and `/opt/homebrew/bin/gmake` is GNU Make 4.4.1, so use `gmake` there.

```sh
make raw_help                  # List targets without ANSI colors
make summary                   # Show selected release, paths, values, and entries
make check/all                 # Print missing tool warnings
make download                  # Download and verify the official ISO
make certificates              # Generate MOK private key, DER, and PEM files
make extract                   # Extract EFI bootloaders
make evaluate                  # Render all kickstart templates
make grub/config               # Generate generated/grub/grub.cfg
make boot/image                # Build generated/efiboot.img
make iso                       # Build generated/Fedora_<version>_<arch>.iso
make test                      # Run credential, checksum, and rendering regressions
```

Individual dependency checks are `check/configuration`, `check/downloader`, `check/gpg_verifier`, `check/shasum`, `check/openssl`, `check/xorriso`, `check/envsubst`, `check/credentials`, and `check/fat`.

Cleanup targets have deliberately different scopes:

```sh
make clean/evaluated           # generated/kickstart only
make clean/grub                # generated GRUB configuration files only
make clean/efi                 # generated/efiboot.img only
make clean/iso                 # generated unsigned and signed ISOs only
make clean/certificates        # generated/certificates
make clean/extracted           # extracted/
make clean                     # extracted/ and all of generated/
make clean/downloads           # only this configuration's files in Downloads
make clean/all                 # clean plus clean/downloads
```

`clean` is broader than its help text may suggest: it removes the entire `generated/` directory, including certificates. `clean/downloads` and `clean/all` operate in the user's real Downloads directory, not a repository-local cache. Inspect `make summary` before using them with nondefault release, edition, or architecture values.

Run `make test` for the regression suite in `tests/regression.sh`. It covers credential validation, literal hash rendering, ISO guard ordering, checksum acceptance/rejection, atomic template failures, phony targets, focused cleanup scopes, grouped extraction success/failure handling, and dependency-variable selection using isolated temporary directories. There is no lint or CI configuration. Also validate changes with the narrowest applicable generation target and inspect generated files. A full `iso` build downloads a large official ISO; installation behavior requires virtualization or target hardware.

## Dependencies and platform behavior

The Makefile uses `wget` or `curl`, `gpgv`, `sha256sum` on Linux or `shasum --algorithm 256` on macOS, `openssl`, `xorriso`, `envsubst`, `mkfs.fat`, `mmd`, `mcopy`, and `bc`. Tool variables such as `Downloader`, `GPG_VERIFY`, `OPENSSL`, `XORRISO`, `ENVSUBST`, `MAKE_FAT`, `MKDIR_FAT`, and `CP_FAT` can be overridden when executable names differ.

Important observed behavior:

- GNU Make 4.3+ is required for the grouped `&:` certificate rule in `Makefile:341`. macOS system Make 3.81 accepts parsing but executes that recipe incorrectly; use `gmake`.
- `.SECONDEXPANSION` is enabled at `Makefile:322` so order-only prerequisites can use `$(@D)`. Preserve the doubled `$$` when editing those prerequisites.
- Linux recipes use Bash with `errexit`, `nounset`, and `pipefail`; macOS uses the default shell and different `echo`, checksum, and Downloads-directory logic (`Makefile:85-96`). Test platform-specific changes on both where possible.
- `boot/image` uses GNU-style `du --bytes --total --summarize` and `bc` (`Makefile:375-381`). BSD `du` does not accept those long options, so this step needs GNU coreutils or a portability fix on macOS.
- `check/all` only prints missing-tool warnings; its helper does not return a failing status. It returned success while reporting missing FAT tools. Do not use its exit code as the sole readiness check.
- `check/shasum` checks `SHA_SUM`, the same variable used by the ISO checksum recipes. Keep these names consistent if touching dependency validation.

## Configuration

Non-secret defaults are in `values.default.mk`; computed values and build logic are in `Makefile`. Important inputs include:

- `FedoraVersion`, `FedoraEdition` (`Workstation`, `KDE`, or `Server`), and `Architecture` (`x86_64`, `aarch64`, `ppc64le`, or `s390x`).
- `FullName`, `UserName`, `Password`, `RootPassword`, `EmailAddress`, `WorldRegion`, `CountryCode`, `City`, and optional `TimeZone`.
- `Languages`, `KeyboardLayouts`, `NtpPool`, and `DefaultEntry`.

Artifact-generating targets require an ignored `values.mk`. Tracked `values.default.mk` loads first and the local file second; `ArtifactConfiguration` makes both normal timestamp prerequisites of local outputs. Public targets finish `check/configuration` before recursive builds, and concrete artifact rules also declare an order-only guard. Editing either file invalidates affected artifacts. Download rules are the exception because configuration changes select different ISO and checksum filenames. Help, summaries, cleaning, and tests remain usable without the local file and accept environment/command-line values.

Use `:=` assignments such as `UserName := admin` in `values.mk` to override defaults. In `values.default.mk`, download-related values use `?=` to preserve environment overrides, while artifact-only values use `:=` to override them. Command-line assignments override both forms. **Double every literal dollar sign (`$$`) in `values.mk`**, especially in yescrypt hashes.

`FullName` and `UserName` have no defaults and are required for every artifact target through `check/configuration`, including direct output targets and targets that do not consume identity values themselves. `EmailAddress`, `CountryCode`, and `City` are optional; the certificate subject includes them only when set. `WorldRegion` is optional and used only for timezone derivation. When `TimeZone` is undefined, it uses `WorldRegion`/`City` if both are set and `UTC` otherwise.

`Password` and `RootPassword` are required default-parameter yescrypt hashes for `evaluate` and `iso`, with no insecure defaults. The validator requires `j9T` parameters, a 22-86 character salt, and a 43-character checksum. Generate hashes with `podman run -ti --rm quay.io/coreos/mkpasswd --method=yescrypt` as documented in the README; OpenSSL and LibreSSL `passwd` do not support yescrypt. `help`, `summary`, and `download` remain usable without those credentials. `certificates` also does not require password hashes; all artifact targets require `values.mk`, `FullName`, and `UserName`. Command-line hashes are captured as simple variables so Make does not expand their dollar signs. Do not commit real hashes, private keys, `values.sh`, or `values.mk`. `make summary` displays `[hidden]` for provided credentials and `[missing]` for absent ones.

For artifact builds, `values.mk` is authoritative and intentionally takes precedence over `values.default.mk` and environment variables. **Do not use command-line overrides for artifact configuration values**: they take precedence over both configuration files, and Make cannot track those changes, so artifacts can be stale. This cannot be prevented and is therefore a documented usage restriction.

Only variables listed in `ExportedVariables` (`Makefile:58`) are substituted by `envsubst`. Add a variable to that list before using `${Variable}` in a kickstart template. Other Make variables, including `DefaultEntry`, `EmailAddress`, and country/city values, are not template-substitution variables unless explicitly added.

Release/edition/architecture changes alter filenames, URLs, bootloader names, and output labels. For artifact builds, the `values.default.mk` and `values.mk` timestamps are prerequisites of Kickstarts, GRUB configuration, certificates, extraction, EFI images, and ISOs. Editing either file and rerunning the target rebuilds affected outputs without manual cleaning. When changing templates or static files rather than either configuration file, use the narrowest appropriate `clean/*` target. `make --always-make <target>` can force a narrow local rebuild, but it also forces prerequisites, including downloads and certificate generation, so prefer targeted cleaning.

## Kickstart template conventions

- Every `kickstart/*.cfg` file is rendered into `generated/kickstart/`, whether or not a boot entry references it.
- A reusable fragment is an ordinary `.cfg` file. Compose fragments with `%shard name`, which the evaluation recipe converts to `%ksappend /run/install/repo/kickstart/name.cfg` (`Makefile:359-360`). The shard must have a corresponding `kickstart/name.cfg` file that is also copied onto the ISO; `check/shards` rejects missing references before rendering.
- A bootable installation choice must be named `kickstart/entry_<id>.cfg`. Only these files generate GRUB menu entries. The `<id>` becomes the GRUB `--id` and the value matched by `DefaultEntry`.
- The first line of an entry supplies its menu title. The generator runs `head -1 | cut -d'"' -f2`, so use exactly `# Entry name : "Visible menu title"` (spacing around the colon is flexible, but the title must be double-quoted on line 1). Do not put a license header or blank line before it.
- `DefaultEntry` defaults to `shutdown`, whose menu item is defined in `grub/suffix.cfg`. Set it to an entry ID such as `desktop` to boot an installer automatically after the GRUB timeout. `check/grub-default` accepts installer IDs and fixed suffix IDs, and rejects unknown values before GRUB or ISO generation.
- Generated GRUB configuration is the concatenation of `grub/prefix.cfg`, generated `entries.cfg`, and `grub/suffix.cfg` (`Makefile:362-373`). Edit the prefix/suffix for global or fixed menu behavior, not `generated/grub/grub.cfg`.
- Kickstart files use tabs inside `%packages`, `%pre`, and `%post` blocks in the existing templates. Existing development `%post` scripts use `sudo --user ${UserName}` for user-level tool installation.
- `prompt_hostname.cfg` writes `/tmp/hostname.cfg` in `%pre` and includes it afterward. Preserve that ordering when changing interactive setup.

To add an installer, create an `entry_*.cfg`, compose the required shards, run `make clean/evaluated evaluate grub/config`, and inspect both `generated/kickstart/entry_<id>.cfg` and `generated/grub/grub.cfg`.

## ISO and boot-flow details

- `IsoLabel` is `Fedora_<FedoraVersion>_<Architecture>`. GRUB locates the install media by this label, and the same label is embedded in kernel arguments. Keep the xorriso `-volid` and GRUB generation in sync if changing labeling.
- Server images default to `netinst` and use a different ISO filename layout from Workstation/KDE Live images (`Makefile:120-133`). `FedoraMethod` is conditionally assigned for Server and can be overridden from the command line as shown in the README.
- `x86_64` and `aarch64` use the primary Fedora channel; other listed architectures use `fedora-secondary`. Availability varies by edition and architecture, so confirm the computed URL with `make --dry-run download` before changing version mappings.
- `extract` expects `BOOT<ARCHEFI>.EFI`, `grub<ArchEFI>.efi`, and `mm<ArchEFI>.efi` under `/EFI/BOOT` in the official image. Only `x86_64` and `aarch64` currently set the architecture-specific EFI names. A grouped rule extracts all three in one `xorriso` invocation, stages them in a temporary directory, verifies every expected regular file is nonempty, and installs the complete set only after validation.
- The final xorriso command maps `generated/grub/grub.cfg` to `EFI/BOOT/grub.cfg`, maps all rendered files to `/kickstart`, and appends `generated/efiboot.img` as an EFI system partition (`Makefile:383-400`).
- Downloaded files are touched after verification so their local timestamps reflect download time rather than upstream timestamps (`Makefile:324-339`). Preserve this if adjusting download rules; otherwise Make can repeatedly rebuild the ISO download.

## Security-sensitive changes

`Notes.md` records that the module-signing-only key-usage OID `1.3.6.1.4.1.2312.16.1.2` causes firmware/shim/GRUB to ignore a key for boot-image validation. The current OpenSSL recipe instead uses `extendedKeyUsage=codeSigning`. Treat certificate extensions, Secure Boot enrollment, and bootloader signing as a separate workflow requiring hardware validation; a successful ISO build alone does not establish Secure Boot compatibility.

Never commit `generated/certificates/MOK.priv`, real password hashes, or local `values.sh`/`values.mk`. Tracked `values.default.mk` must remain limited to non-secret defaults and placeholders. The branch `.gitignore` excludes `generated/`, `extracted/`, `values.sh`, and `values.mk`.

## TODO: confirmed issues and future work

Reviewed against the current Makefile and isolated reproductions. Items are ordered by impact, not by ease of fixing.

### High priority

- [x] **Replace the predictable default root/user credential.** Removed the fixed `admin`/`sugar` default. `evaluate` and `iso` now validate both required default-parameter yescrypt hashes before rendering or downloading; command-line hashes render literally. Legacy SHA-256 and SHA-512 crypt hashes are rejected, following current libxcrypt recommendations. Anaconda acceptance of the rendered hashes still requires an end-to-end installation test.
- [x] **Ensure the selected ISO is actually verified.** The download rule now finds the exact ISO entry in Fedora's signed BSD-style CHECKSUM, compares its SHA-256 with the downloaded file, rejects missing/duplicate/malformed entries, and removes invalid downloads.
- [x] **Stop template pipelines from hiding failures on macOS.** Rendering now uses temporary files and explicit `&&` chains, propagates `envsubst`/`sed` failures, cleans temporary files, and preserves prior valid outputs.

### Build correctness

- [x] **Remove identity placeholder defaults and centralize validation.** `FullName`, `UserName`, `EmailAddress`, `CountryCode`, `City`, and `WorldRegion` no longer have defaults. `check/configuration` requires the local file and nonempty FullName and UserName for every public and direct artifact recipe, including GRUB targets. The certificate subject omits unset email addresses, country codes, and cities. Without an explicit `TimeZone`, a derived timezone requires both `WorldRegion` and `City`; otherwise it is `UTC`. Regressions cover missing identity values, optional certificate fields, and timezone fallback and precedence.
- [x] **Invalidate outputs when configuration values change.** Artifact builds require local `values.mk` and tracked `values.default.mk`, with both timestamps as prerequisites of local outputs. Verified: unchanged files are no-ops, local edits rebuild Kickstarts and GRUB, and default-file edits rebuild Kickstarts. Download targets use the defaults without requiring local `values.mk`. The local file intentionally overrides defaults and environment values; command-line configuration overrides must not be used for artifact builds because Make cannot track them, and this limitation is documented rather than prevented.
- [x] **Enforce configuration before every artifact recipe.** Public artifact targets finish `check/configuration` before recursive builds, and concrete artifact rules also declare it order-only. Download rules remain the exception because configuration changes select different ISO and checksum filenames. Regressions cover direct targets and a deterministic parallel extraction race; both fail on the pre-fix Makefile.
- [x] **Isolate regressions from local configuration.** Credential checks run in sandboxes, inherited configuration variables are cleared, and download tests use an empty sandbox Downloads directory. The full suite passes with a real local `values.mk` present.
- [ ] **Remove stale outputs when templates are deleted or renamed.** The wildcard-computed target list no longer includes deleted sources, so old files remain in `generated/kickstart/`; a deleted `entry_minimal.cfg` also left its GRUB menu item behind. Reconcile generated directories with current sources before mapping them into the ISO.
- [x] **Validate shard references and `DefaultEntry`.** `check/shards` reports missing references with file, line, and expected path before rendering. `check/grub-default` validates installer and fixed suffix IDs before public GRUB/ISO generation and direct entries rebuilds; invalid values preserve previous outputs. Regressions cover missing shards, unknown defaults, valid installer/fixed IDs, and output preservation.
- [x] **Complete and correct phony declarations.** `raw_help` and `check/fat` are now declared phony. Regressions create same-named files and verify that both recipes still run.
- [x] **Make cleanup cover every declared output.** `clean/iso` removes both `IsoImage` and `SignedIsoImage`; `clean/grub` removes `GrubEntries` and `GrubConfig`; and `clean/efi` removes `EfiBoot`. Regressions verify each focused scope and preservation of unrelated artifacts.
- [x] **Resolve the existing extraction TODO.** The grouped extraction rule uses one `xorriso` invocation for all bootloaders, stages them in a temporary directory, verifies every expected regular file is nonempty, and installs and touches the complete set only after validation. Regressions cover one-call success, no-op rebuilds, command failure, and each missing output without partial files.

### Dependency and platform robustness

- [ ] **Make dependency checks fail when tools are missing.** `check_command` at `Makefile:187-190` only prints a warning. Both `check/fat` and `check/all` returned status 0 while reporting missing `mkfs.fat`, `mmd`, and `mcopy`, so missing prerequisites do not stop dependent recipes reliably.
- [x] **Fix the checksum tool variable mismatch.** `check/shasum` now checks `SHA_SUM`, matching the ISO checksum recipes. A regression verifies that the check expands `SHA_SUM` rather than the old `SHA256SUM` name.
- [ ] **Check every external tool used by recipes.** `boot/image` uses `du`, `tail`, `cut`, and `bc`, but `check/fat` does not check them. Add checks for the actual command set or remove avoidable dependencies.
- [ ] **Fix macOS `du` compatibility or document a hard prerequisite.** `Makefile:377` requires GNU long options. Stock BSD `du` cannot run this recipe; use portable size calculation or explicitly select GNU `du`.
- [ ] **Require a suitable GNU Make version explicitly.** The grouped target at `Makefile:341` needs GNU Make 4.3+, while macOS system Make 3.81 can parse the file but misinterpret it. Add an early version check with guidance to use `gmake`.
- [ ] **Harden shell failure behavior consistently.** Strict `errexit`/`nounset`/`pipefail` is enabled only on non-Darwin hosts at `Makefile:85-96`. This contributes to platform-dependent failure masking; use a consistent, compatible recipe shell strategy.

### Configuration and support coverage

- [ ] **Validate edition/architecture combinations per target.** Arbitrary values currently flow into download URLs and empty EFI names. For example, `Architecture=ppc64le` generates `BOOT.EFI`, `grub.efi`, and `mm.efi` because `ARCHEFI` and `ArchEFI` are only set for x86_64/aarch64. Allow download-only combinations where intended, but fail `extract`/`iso` early with clear errors and add correct mappings where ISO generation is supported.
- [ ] **Verify the support matrix through full ISO builds.** `README.md:28-35` and `Makefile:21-27` now reflect the official Fedora 45 download listings and distinguish download-only secondary architectures. Download URLs and all nine edition/architecture CHECKSUM signatures were verified for Fedora 45, but ISO extraction, boot, and installation still need end-to-end testing on each supported combination.
- [x] **Fix the variable export loop typo.** The loop now iterates and exports the same variable name. Default Make variables are limited to `ExportedVariables`; command-line variables remain exported by GNU Make itself. Credential tests cover both command-line and environment input.
- [ ] **Validate composed Kickstart files in automation.** A regression suite now exists, but it does not invoke pykickstart. Add `ksvalidator` validation for every generated entry and smoke-test shard expansion, package sections, and hostname `%pre`/`%include`; current composition patterns are valid and should be preserved.

### Documentation and future feature work

- [ ] **Align README claims with the implemented ISO pipeline.** The README says generated media works without disabling Secure Boot, but `make iso` neither signs bootloaders nor enrolls a MOK. Describe the current unsigned behavior and prerequisites accurately.
- [ ] **Complete Secure Boot signing only when a use case justifies it.** Certificate generation exists, and bootloader/MOK signing is known to be achievable. Implement the remaining signing/enrollment steps, decide whether `SignedIsoImage` should be produced, wire the targets together, and validate on real firmware. This is future work, not a regression in the current unsigned build.
- [x] **Avoid exposing password hashes in routine output.** `make summary` displays `[hidden]` for provided credentials and `[missing]` when absent.

### Reviewed and not listed as defects

- The `%pre`-created `/tmp/hostname.cfg` followed by `%include` is supported Kickstart behavior.
- Multiple `%packages` sections composed through `%ksappend` are valid.
- `repo --name=updates` without a URL is valid for enabling a default repository.
- The previous whole-file checksum check could accept an ISO absent from CHECKSUM. Exact-entry verification and regression coverage now address that issue.
- Generated `MOK.priv` permissions were `0600` in the isolated macOS check.
- The xorriso dependency check worked with `/bin/sh` and Bash on the reviewed host; do not treat it as a confirmed cross-shell bug without another reproduction.
