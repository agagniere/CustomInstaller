# Tracked, non-secret defaults for CustomInstaller.
# Put real identity values, credentials, and local overrides in gitignored values.mk.
# This file loads first; use := in values.mk to override these defaults.
# ?= preserves environment and command-line overrides for download/inspection targets.

# Latest Fedora release
FedoraVersion       ?= 45-1.4

# Workstation | KDE | Server
FedoraEdition       ?= Workstation

# x86_64 | aarch64 | ppc64le | s390x
Architecture        ?= x86_64

# Identity and location placeholders, preserved for compatibility.
# FullName and UserName configure the installed user. The other fields configure
# the certificate subject; WorldRegion and City also determine the default timezone.
# Replace these placeholders in values.mk for real artifact builds.
FullName            ?= Your NAME
UserName            ?= admin
EmailAddress        ?= your.name@example.com
WorldRegion         ?= America
CountryCode         ?= US
City                ?= New_York

# Password and RootPassword intentionally have no defaults. Generate separate
# default-parameter yescrypt hashes with the official Podman command in README.md.

# Used during installation and on the target system
Languages           ?= en_US.utf8
# Languages := --addsupport=en_GB en_US.utf8
KeyboardLayouts     ?= us
# KeyboardLayouts := us,'cz (qwerty)'
NtpPool             ?= 2.fedora.pool.ntp.org

# The timezone is computed from WorldRegion/City in Makefile.
# Override it locally when needed:
# TimeZone := America/Toronto

# Default GRUB menu ID. Installer IDs come from entry_*.cfg files;
# fixed IDs come from grub/suffix.cfg.
DefaultEntry        ?= shutdown

# Downloader is auto-detected in Makefile (wget or curl).
# Override it locally only when necessary:
# Downloader := curl
