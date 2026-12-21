# Repository guide

## Project overview

This repository builds a customized Fedora installation ISO from an official Fedora ISO. It is a Make-driven image pipeline, not an application with source packages or a conventional test suite. The main implementation is `Makefile`; `kickstart/` contains Anaconda Kickstart templates and `grub/` contains the static portions of the generated boot menu.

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
```

Individual dependency checks are `check/downloader`, `check/gpg_verifier`, `check/shasum`, `check/openssl`, `check/xorriso`, `check/envsubst`, and `check/fat`.

Cleanup targets have deliberately different scopes:

```sh
make clean/evaluated           # generated/kickstart only
make clean/iso                 # generated unsigned ISO only
make clean/certificates        # generated/certificates
make clean/extracted           # extracted/
make clean                     # extracted/ and all of generated/
make clean/downloads           # only this configuration's files in Downloads
make clean/all                 # clean plus clean/downloads
```

`clean` is broader than its help text may suggest: it removes the entire `generated/` directory, including certificates. `clean/downloads` and `clean/all` operate in the user's real Downloads directory, not a repository-local cache. Inspect `make summary` before using them with nondefault release, edition, or architecture values.

There is no automated test, lint, or CI configuration. Validate changes with the narrowest applicable generation target, inspect the generated files, and use `make --dry-run <target>` to inspect commands without executing them. A full `iso` build downloads a large official ISO. Validating installation behavior additionally requires virtualization or target hardware.

## Dependencies and platform behavior

The Makefile uses `wget` or `curl`, `gpgv`, `sha256sum` on Linux or `shasum --algorithm 256` on macOS, `openssl`, `xorriso`, `envsubst`, `mkfs.fat`, `mmd`, `mcopy`, and `bc`. Tool variables such as `Downloader`, `GPG_VERIFY`, `OPENSSL`, `XORRISO`, `ENVSUBST`, `MAKE_FAT`, `MKDIR_FAT`, and `CP_FAT` can be overridden when executable names differ.

Important observed behavior:

- GNU Make 4.3+ is required for the grouped `&:` certificate rule in `Makefile:341`. macOS system Make 3.81 accepts parsing but executes that recipe incorrectly; use `gmake`.
- `.SECONDEXPANSION` is enabled at `Makefile:322` so order-only prerequisites can use `$(@D)`. Preserve the doubled `$$` when editing those prerequisites.
- Linux recipes use Bash with `errexit`, `nounset`, and `pipefail`; macOS uses the default shell and different `echo`, checksum, and Downloads-directory logic (`Makefile:85-96`). Test platform-specific changes on both where possible.
- `boot/image` uses GNU-style `du --bytes --total --summarize` and `bc` (`Makefile:375-381`). BSD `du` does not accept those long options, so this step needs GNU coreutils or a portability fix on macOS.
- `check/all` only prints missing-tool warnings; its helper does not return a failing status. It returned success while reporting missing FAT tools. Do not use its exit code as the sole readiness check.
- `check/shasum` tests `SHA256SUM`, but the recipes use `SHA_SUM` (`Makefile:89-95`, `Makefile:246-247`, `Makefile:333-335`). Consequently the check can inspect an empty command. Keep these names consistent if touching dependency validation.

## Configuration

Defaults and computed values are in `Makefile:30-166`. Important inputs include:

- `FedoraVersion`, `FedoraEdition` (`Workstation`, `KDE`, or `Server`), and `Architecture` (`x86_64`, `aarch64`, `ppc64le`, or `s390x`).
- `FullName`, `UserName`, `Password`, `RootPassword`, `EmailAddress`, `WorldRegion`, `CountryCode`, `City`, and optional `TimeZone`.
- `Languages`, `KeyboardLayouts`, `NtpPool`, and `DefaultEntry`.

Set values in the environment or on the Make command line. The README recommends an ignored `values.sh` loaded with:

```sh
( set -a && source ./values.sh && make iso )
```

`Password` and `RootPassword` are expected to be crypt hashes, not plaintext; the default is generated with `openssl passwd`. Do not commit real hashes, private keys, or `values.sh`. `make summary` prints password hashes, so avoid sharing its raw output publicly.

Only variables listed in `ExportedVariables` (`Makefile:64-65`) are substituted by `envsubst`. Add a variable to that list before using `${Variable}` in a kickstart template. Other Make variables, including `DefaultEntry`, `EmailAddress`, and country/city values, are not template-substitution variables unless explicitly added.

Release/edition/architecture changes alter filenames, URLs, bootloader names, and output labels. Generated targets are timestamp-based and do not depend on the values of Make variables. After changing configuration, remove affected outputs with the appropriate `clean/*` target; merely rerunning `make iso` can reuse stale files. `make --always-make <target>` can force a narrow local rebuild, but it also forces prerequisites, including downloads and certificate generation, so prefer targeted cleaning.

## Kickstart template conventions

- Every `kickstart/*.cfg` file is rendered into `generated/kickstart/`, whether or not a boot entry references it.
- A reusable fragment is an ordinary `.cfg` file. Compose fragments with `%shard name`, which the evaluation recipe converts to `%ksappend /run/install/repo/kickstart/name.cfg` (`Makefile:359-360`). The shard must therefore have a corresponding `kickstart/name.cfg` file that is also copied onto the ISO.
- A bootable installation choice must be named `kickstart/entry_<id>.cfg`. Only these files generate GRUB menu entries. The `<id>` becomes the GRUB `--id` and the value matched by `DefaultEntry`.
- The first line of an entry supplies its menu title. The generator runs `head -1 | cut -d'"' -f2`, so use exactly `# Entry name : "Visible menu title"` (spacing around the colon is flexible, but the title must be double-quoted on line 1). Do not put a license header or blank line before it.
- `DefaultEntry` defaults to `shutdown`, whose menu item is defined in `grub/suffix.cfg`. Set it to an entry ID such as `desktop` to boot an installer automatically after the GRUB timeout.
- Generated GRUB configuration is the concatenation of `grub/prefix.cfg`, generated `entries.cfg`, and `grub/suffix.cfg` (`Makefile:362-373`). Edit the prefix/suffix for global or fixed menu behavior, not `generated/grub/grub.cfg`.
- Kickstart files use tabs inside `%packages`, `%pre`, and `%post` blocks in the existing templates. Existing development `%post` scripts use `sudo --user ${UserName}` for user-level tool installation.
- `prompt_hostname.cfg` writes `/tmp/hostname.cfg` in `%pre` and includes it afterward. Preserve that ordering when changing interactive setup.

To add an installer, create an `entry_*.cfg`, compose the required shards, run `make clean/evaluated evaluate grub/config`, and inspect both `generated/kickstart/entry_<id>.cfg` and `generated/grub/grub.cfg`.

## ISO and boot-flow details

- `IsoLabel` is `Fedora_<FedoraVersion>_<Architecture>`. GRUB locates the install media by this label, and the same label is embedded in kernel arguments. Keep the xorriso `-volid` and GRUB generation in sync if changing labeling.
- Server images default to `netinst` and use a different ISO filename layout from Workstation/KDE Live images (`Makefile:120-133`). `FedoraMethod` is conditionally assigned for Server and can be overridden from the command line as shown in the README.
- `x86_64` and `aarch64` use the primary Fedora channel; other listed architectures use `fedora-secondary`. Availability varies by edition and architecture, so confirm the computed URL with `make --dry-run download` before changing version mappings.
- `extract` expects `BOOT<ARCHEFI>.EFI`, `grub<ArchEFI>.efi`, and `mm<ArchEFI>.efi` under `/EFI/BOOT` in the official image. Only `x86_64` and `aarch64` currently set the architecture-specific EFI names.
- The final xorriso command maps `generated/grub/grub.cfg` to `EFI/BOOT/grub.cfg`, maps all rendered files to `/kickstart`, and appends `generated/efiboot.img` as an EFI system partition (`Makefile:383-400`).
- Downloaded files are touched after verification so their local timestamps reflect download time rather than upstream timestamps (`Makefile:324-339`). Preserve this if adjusting download rules; otherwise Make can repeatedly rebuild the ISO download.

## Security-sensitive changes

TODO: If a Secure Boot use case emerges, complete the bootloader/MOK signing and enrollment workflow. Certificate generation is already implemented and the remaining steps are clear, but their implementation is not present in this repository. Decide whether to produce `SignedIsoImage`, wire the workflow into the ISO build as appropriate, and validate it on target hardware.

`Notes.md` records that the module-signing-only key-usage OID `1.3.6.1.4.1.2312.16.1.2` causes firmware/shim/GRUB to ignore a key for boot-image validation. The current OpenSSL recipe instead uses `extendedKeyUsage=codeSigning`. Treat certificate extensions, Secure Boot enrollment, and bootloader signing as a separate workflow requiring hardware validation; a successful ISO build alone does not establish Secure Boot compatibility.

Never commit `generated/certificates/MOK.priv`, real password hashes, or local `values.sh`. The current `.gitignore` excludes `generated/`, `extracted/`, and `values.sh`.
