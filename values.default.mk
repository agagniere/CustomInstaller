# Tracked, non-secret defaults for CustomInstaller.
# Put real identity values, credentials, and local overrides in gitignored values.mk.
# This file loads first; use := in values.mk to override these defaults.
# := overrides environment values; ?= preserves them for download-related settings.
# Command-line assignments override both forms.

# Download-related values use ?= so environment overrides can select another ISO.
# Latest Fedora release
FedoraVersion       ?= 45-1.4

# Workstation | KDE | Server
FedoraEdition       ?= Workstation

# x86_64 | aarch64 | ppc64le | s390x
Architecture        ?= x86_64

# Artifact-only values use := to take precedence over environment values.
# Identity and location. Replace placeholder values in values.mk for real artifacts.
# FullName, UserName, CountryCode, and EmailAddress intentionally have no defaults.
# FullName and UserName are required by check/configuration for every artifact build.
# CountryCode and EmailAddress are optional and included in the certificate subject
# only when set.
WorldRegion         := America
City                := New_York

# Password and RootPassword intentionally have no defaults. Generate separate
# default-parameter yescrypt hashes with the official Podman command in README.md.

# Used during installation and on the target system
Languages           := en_US.utf8
# Languages := --addsupport=en_GB en_US.utf8
KeyboardLayouts     := us
# KeyboardLayouts := us,'cz (qwerty)'
NtpPool             := 2.fedora.pool.ntp.org

# The timezone is computed from WorldRegion/City in Makefile.
# Override it in values.mk when needed:
# TimeZone := America/Toronto

# Default GRUB menu ID. Installer IDs come from entry_*.cfg files;
# fixed IDs come from grub/suffix.cfg.
DefaultEntry        := shutdown

# Downloader is auto-detected in Makefile (wget or curl).
# Override it in values.mk only when necessary:
# Downloader := curl
