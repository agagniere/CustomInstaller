# Custom Fedora Installer

This set of scripts allows one to generate an ISO image with a custom set of RPMs and an automated installation script.

The generated ISO can then be restored to a USB key and perform a tailored installation of Fedora, without having to disable Secure Boot.

## As a downloader

If you just want to download Fedora official ISOs, this makefile can be of use:
 - it will place the official ISO in your download folder
 - verify the ISO's integrity using the official checksum
 - verify the checksum was signed by Fedora

```shell
# To download the Workstation ISO for x86_64:
make download

# You can choose the edition and architecture:
FedoraEdition=KDE Architecture=aarch64 make download

# You can even choose the installation method for the server edition:
FedoraEdition=Server Architecture=ppc64le make download FedoraMethod=dvd

# And you can choose between wget and curl
Downloader=curl make download
```

Downloadable status as of Fedora 45 :

|           | Workstation | KDE | Server |
|:----------|:-----------:|:---:|:------:|
| `x86_64`  | ✅          | ✅  | ✅     |
| `aarch64` | ✅          | ✅  | ✅     |
| `ppc64le` | ❌          | ✅  | ✅     |
| `s390x`   | ❌          | ❌  | ✅     |

## Generating an ISO

Artifact-generating targets, including direct output targets, require an ignored local `values.mk` file. Tracked `values.default.mk` supplies non-secret defaults; your local file only needs personal values and overrides. The files load default-first, and both timestamps invalidate affected artifacts. `download` is the exception because configuration changes select different ISO and checksum filenames. Help, summaries, cleaning, and tests also remain usable without the local file.

```make
# values.mk — local values and overrides; defaults are in values.default.mk

# Mandatory fields
FullName     := My NAME
UserName     := mname
Password     := $$y$$j9T$$ReplaceWithASecureSalt$$replace-with-the-43-character-checksum
RootPassword := $$y$$j9T$$ReplaceWithASecureSalt$$replace-with-the-43-character-checksum

# Optional certificate fields, included in the subject only when provided
EmailAddress := my.name@example.com
CountryCode  := US
City         := New_York

# TimeZone defaults to UTC, except when both WorldRegion and City are set,
# in which case TimeZone is defaults to $(WorldRegion)/$(City)
WorldRegion  := America

# Optional overrides of values.default.mk, e.g.:
# FedoraEdition := KDE
# Architecture  := aarch64
```

See `values.default.mk` for all defaults and additional commented examples.

`FullName` and `UserName` have no defaults and are required for every artifact target through `check/configuration`. `EmailAddress`, `CountryCode`, `City`, and `WorldRegion` also have no defaults. The certificate subject includes `EmailAddress`, `CountryCode`, and `City` only when set. Under `certificates`, `make summary` lists `FullName` and each defined optional certificate field. `WorldRegion` is used only for timezone derivation. An explicit `TimeZone` takes precedence; otherwise `WorldRegion`/`City` is used when both are set, and `UTC` when either is unset.

Generate separate password and root-password hashes with Fedora's official `mkpasswd` image:

```shell
podman run -ti --rm quay.io/coreos/mkpasswd --method=yescrypt
```

Write the generated hashes to `values.mk`. The validator requires the default `j9T` parameters, a 22-86 character salt, and a 43-character checksum: `$y$j9T$<salt>$<checksum>`. Every literal dollar sign in a Make assignment must be doubled (`$$`).

Build with `make iso` (or `gmake iso` on macOS) with GNU Make 4.3 or newer

Editing either configuration file and rerunning Make rebuilds affected artifacts; no cleaning or re-sourcing is needed. `values.mk` intentionally takes precedence over `values.default.mk` and environment variables. Download-related defaults use `?=` to preserve environment overrides, while artifact-only defaults use `:=` to override them. Command-line assignments override both forms, so change artifact configuration in `values.mk` rather than in the environment.

**Do not override artifact configuration values on the Make command line** (for example, `make iso UserName=other`). Command-line assignments take precedence over `values.mk`, and Make cannot track those changes, so artifacts can be stale. This cannot be prevented. When `values.mk` is absent, environment/command-line configuration remains available for downloads and inspection targets such as `download`, `help`, and `summary`, not for artifact builds.

`Password` and `RootPassword` have no defaults. `evaluate` and `iso` fail before rendering or downloading unless both are valid default-parameter yescrypt hashes. Downloads and certificate generation do not require password hashes. `make summary` displays `[hidden]` for provided credentials and `[missing]` for absent ones.

When changing templates or static files, use the narrowest appropriate clean target and rebuild. `make clean/evaluated` removes rendered Kickstarts, `make clean/grub` removes generated GRUB configuration files, `make clean/efi` removes only `generated/efiboot.img`, and `make clean/iso` removes both unsigned and signed ISO images. `make clean` removes all of `generated/`, including certificates; `make clean/all` also removes downloaded files from your Downloads directory.

Run the regression tests with:

```bash
make test
```

## Adding a custom entry

You want an ISO that install a specific set of packages, with a tailored partitioning scheme ? You don't have to write a GRUB configuration file !

Just create a `.cfg` file with a name starting with `entry_` in the `kickstart` folder, like `kickstart/entry_myinstaller.cfg`:

```bash
# Entry name : "Install things my way" <- Set the name of your entry as it will appear in the GRUB menu

# Include other kickstart files with this special syntax:
%shard common
# It will include kickstart/common.cfg

# And use any official kickstart command:

%packages
	@headless-management
	@container-management --optional
%end

skipx

selinux --enforcing

clearpart --all --drives=sda
partition /boot/efi           --ondisk=sda 1024
partition /     --fstype=ext4 --ondisk=sda --grow
partition /home --fstype=ext4 --ondisk=sdb --noformat --usepart=LABEL=MY_HOME
```

If you want this entry to be the default in GRUB, add `DefaultEntry := myinstaller` to `values.mk`. The build rejects missing `%shard` files and `DefaultEntry` values that do not match an installer or fixed GRUB menu ID.

## Usage

```console
$ make help

This Makefile allows one to generate a custom ISO to install Fedora

Usage:
  make <target>

General:
  default               When no target is specified, display the help and summary
  summary               Sum up what the makefile will do, given the current configuration
  help                  Display this help
  raw_help              Display the help without color

Validation:
  test                  Run regression tests for credentials, downloads, and template rendering

Check for requirements:
  check/configuration   Check local artifact configuration and identity values
  check/downloader      Check that the choosen downloader is installed
  check/gpg_verifier    Check that the GPG verifier is installed
  check/shasum          Check that the sum checker is installed. It is used to verify files integrity
  check/openssl         Check that openssl is installed. It is used to generate certificates
  check/xorriso         Check that xorriso is installed. It is needed to extract from and modify ISOs
  check/envsubst        Check that envsubst is installed. It is used to evaluate templates using the environment
  check/grub-default    Check that DefaultEntry matches a generated menu ID
  check/shards          Check that every referenced Kickstart shard exists
  check/credentials     Check that both installation password hashes are provided
  check/fat             Check that FAT manipulation tools are installed
  check/all             Check that all requirements are installed

Individual steps:
  download              Download the official ISO (and check its integrity)
  certificates          Generate a private public key pair used to sign the bootloader
  extract               Extract bootloaders from the official ISO
  evaluate              Evaluate kickstart scripts templates with the current values.
  grub/config           Generate GRUB configuration: Create an entry for each kickstart script starting with 'entry_'.
  boot/image            Generate an image used to boot in EFI mode

ISO Generation:
  iso                   Generate a bootable ISO image

Removing generated files:
  clean/downloads       Remove downloaded files
  clean/certificates    Remove certificates
  clean/extracted       Remove files extracted from the official ISO
  clean/evaluated       Remove generated kickstart scripts
  clean/grub            Remove generated GRUB configuration files
  clean/efi             Remove the generated EFI boot image
  clean/iso             Remove generated unsigned and signed ISO images
  clean                 Clean all generated and extracted files
  clean/all             Remove all generated, extracted and downloaded files
```

## Sample summary

With the example `values.mk` above:

```console
$ make summary

Ready to generate a bootable ISO for Fedora 45 (45-1.4)

When ready:
  make <step>

download
  will download:
  - fedora.gpg
  - Fedora-Workstation-45-1.4-x86_64-CHECKSUM
  - Fedora-Workstation-Live-45-1.4.x86_64.iso
  to     /Users/toto/Downloads/
  using  curl

certificates
  will generate certificates for Machine Owner Key verification
  - FullName            : My NAME
  - CountryCode         : US
  - City                : New_York
  - EmailAddress        : my.name@example.com
  to     generated/certificates
  using  openssl

extract
  will extract from the official ISO:
  - BOOTX64.EFI
  - grubx64.efi
  - mmx64.efi
  to     extracted
  using  xorriso

evaluate
  will fill the values:
  - FullName            : My NAME
  - UserName            : mname
  - Password            : [hidden]
  - RootPassword        : [hidden]
  - TimeZone            : America/New_York
  - Languages           : en_US.utf8
  - KeyboardLayouts     : us
  - NtpPool             : 2.fedora.pool.ntp.org
  in :
  - kickstart/common.cfg
  - kickstart/development.cfg
  - kickstart/entr.cfg
  - kickstart/entry_desktop.cfg
  - kickstart/entry_devmachine.cfg
  - kickstart/entry_minimal.cfg
  - kickstart/prompt_hostname.cfg
  - kickstart/security.cfg
  to     generated/kickstart
  using  envsubst

grub/config
  will generate a grub configuration with the following entries:
  - desktop        : Install a graphical environment with developm
  - devmachine     : Headless development machine
  - minimal        : Manual package selection and partitioning

help
  to learn how to use this makefile
```
