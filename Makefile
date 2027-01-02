##
 # Generate a custom ISO to install Fedora
 #
 # Requirements:
 # - gpgv
 # - wget or curl
 # - sha256sum or shasum
 # - openssl
 # - xorriso
 #
 # Defaults live in values.default.mk; personal overrides belong in ignored values.mk.
 # Do not override artifact configuration on the command line: Make cannot track it.
 # Downloads and inspection accept environment/command-line values without values.mk.
 #
 # For help about how to use this makefile:
 # make help
 #
 # For a human-readable description of what the current configuration is:
 # make summary
##

##
 # |         |  Workstation  |     Server    |      KDE      |
 # | ------- | ------------- | ------------- | ------------- |
 # | x86_64  |  To be tested |     Tested    | To be tested  |
 # | aarch64 |  To be tested | To be tested  | To be tested  |
 # | ppc64le |       X       | Download only | Download only |
 # |  s390x  |       X       | Download only |       X       |
##

# ---------- Customizable parameters ----------
# Tracked defaults load first and ignored local overrides load second. Artifact
# outputs depend on both timestamps; downloads and inspection need no local file.
include values.default.mk
-include values.mk
DefaultConfiguration  := values.default.mk
LocalConfiguration    := $(wildcard values.mk)
ArtifactConfiguration := $(DefaultConfiguration) $(LocalConfiguration)

# wget | curl
ifeq "$(origin Downloader)" 'undefined'
	Downloader      := $(shell command -v wget > /dev/null && echo wget || echo curl)
endif

# Command-line artifact overrides are discouraged, but direct validation and
# legacy invocations still accept them. Preserve crypt hash dollar signs by
# capturing command-line values as simple variables; environment values need
# no rewriting.
ifeq "$(origin Password)" 'command line'
	override Password := $(value Password)
endif
ifeq "$(origin RootPassword)" 'command line'
	override RootPassword := $(value RootPassword)
endif
# Without an explicit timezone, derive it when both region and city are set, else UTC.
ifeq "$(origin TimeZone)" 'undefined'
	TimeZone        := $(if $(and $(WorldRegion),$(City)),$(WorldRegion)/$(City),UTC)
endif

# In templates, only substitute variables listed in ExportedVariables
ExportedVariables   += FullName UserName Password RootPassword TimeZone Languages KeyboardLayouts NtpPool
# ---------------------------------------------

# ---------- Computed / Preset ----------
# Commands
GPG_VERIFY          := gpgv
OPENSSL             := openssl
XORRISO             := xorriso -no_rc
ENVSUBST            := envsubst
MAKE_FAT            := mkfs.fat
MKDIR_FAT           := mmd
CP_FAT              := mcopy

# Folders
GeneratedFolder     := generated
ExtractedFolder     := extracted
CertificateFolder   := $(GeneratedFolder)/certificates
KickstartFolder     := $(GeneratedFolder)/kickstart
GrubFolder          := $(GeneratedFolder)/grub

# OS specific
ifeq "$(shell uname)" "Darwin"
	ECHO            := echo
	DownloadsFolder := $(shell osascript -e 'POSIX path of (path to downloads folder)')
	SHA_SUM         := shasum --algorithm 256
else
	SHELL           := bash
	.SHELLFLAGS     := -o errexit -o nounset -o pipefail -c
	ECHO            := echo -e
	DownloadsFolder != xdg-user-dir DOWNLOAD
	SHA_SUM         := sha256sum
endif

# Download command
ifeq "$(Downloader)" 'wget'
	DOWNLOAD        := wget --directory $(DownloadsFolder) --no-clobber --quiet --show-progress
else ifeq "$(Downloader)" 'curl'
	DOWNLOAD        := curl --output-dir $(DownloadsFolder) --remote-name --location
else
	DOWNLOAD        := $(Downloader)
endif

# Architecture specific
ifeq "$(Architecture)" 'x86_64'
	ARCHEFI         := X64
	ArchEFI         := x64
	FedoraChannel   := fedora/linux
else ifeq "$(Architecture)" 'aarch64'
	ARCHEFI         := AA64
	ArchEFI         := aa64
	FedoraChannel   := fedora/linux
else
	FedoraChannel   := fedora-secondary
endif

# Edition specific
ifeq "$(FedoraEdition)" 'Server'
# dvd | netinst
	FedoraMethod    := netinst
	IsoSuffix       := $(Architecture)-$(FedoraVersion)
else # Workstation & KDE
	FedoraMethod    := Live
	IsoSuffix       := $(FedoraVersion).$(Architecture)
endif
ifeq "$(FedoraEdition)" 'KDE'
	FedoraEditionName := $(FedoraEdition)-Desktop
else # Workstation & Server
	FedoraEditionName := $(FedoraEdition)
endif

FedoraMajor         := $(shell cut -d- -f1 <<< "$(FedoraVersion)")
IsoLabel            := Fedora_$(FedoraVersion)_$(Architecture)
FatLabel            := BOOT_EFI
MakeFatOptions      := -C -n $(FatLabel)

# URLs
FedoraKeyURL        := https://fedoraproject.org
OfficialIsoURL      := https://download.fedoraproject.org/pub/$(FedoraChannel)/releases/$(FedoraMajor)/$(FedoraEdition)/$(Architecture)/iso

# File names
FedoraKeyName       := fedora.gpg
OfficialIsoName     := Fedora-$(FedoraEditionName)-$(FedoraMethod)-$(IsoSuffix).iso
OfficialCheckName   := Fedora-$(FedoraEdition)-$(FedoraVersion)-$(Architecture)-CHECKSUM

# Input Files
KickstartTemplates  := $(wildcard kickstart/*.cfg)

# Files created by this Makefile
FedoraKey           := $(DownloadsFolder)/$(FedoraKeyName)
OfficialIso         := $(DownloadsFolder)/$(OfficialIsoName)
OfficialChecksum    := $(DownloadsFolder)/$(OfficialCheckName)
MachineOwnerKey     := $(CertificateFolder)/MOK.priv
MachineOwnerDER     := $(CertificateFolder)/MOK.der
MachineOwnerPEM     := $(CertificateFolder)/MOK.pem
ExtractedBootloaderNames := BOOT$(ARCHEFI).EFI grub$(ArchEFI).efi mm$(ArchEFI).efi
ExtractedBootloaders      := $(addprefix $(ExtractedFolder)/,$(ExtractedBootloaderNames))
KickstartScripts    := $(KickstartTemplates:kickstart/%=$(KickstartFolder)/%)
GrubEntries         := $(GrubFolder)/entries.cfg
GrubConfig          := $(GrubFolder)/grub.cfg
IsoImage            := $(GeneratedFolder)/$(IsoLabel).iso
SignedIsoImage      := $(GeneratedFolder)/$(IsoLabel)_signed.iso
EfiBootFiles        := $(ExtractedBootloaders) $(GrubConfig)
EfiBoot             := $(GeneratedFolder)/efiboot.img
# ---------------------------------------

# ---------- Make Configuration ----------
.DELETE_ON_ERROR: # Delete the target of a rule if its recipe execution fails
.SUFFIXES:        # Disable atomatic suffix guessing
#.ONESHELL:        # Perform a single shell invocation per recipe. Only makes sense if the shell is set to exit on error !
# ----------------------------------------

# ---------- Colors ----------
Red                 := \033[31m
Cyan                := \033[36m
Bold                := \033[1m
Italic              := \033[3m
EOC                 := \033[0m
PP_command          := $(Cyan)
PP_section          := $(Bold)
PP_input            := $(Bold)
PP_error            := $(Red)
PP_variable         := $(Italic)
# ----------------------------

# ---------- Functions ----------
check_command        = command -v $(value $(1)) > /dev/null || \
	$(ECHO) "$(PP_error)Missing dependency $(Bold)$(firstword $(value $(1)))$(EOC)," \
	"consider installing it or overriding the $(Bold)$(Italic)$(1)$(EOC) variable"
# -------------------------------

# Export only template inputs. The loop variable and exported name must match:
# a bare export would expand every Make variable, including crypt hashes.
$(foreach variable,$(ExportedVariables),$(eval export $(variable)))

# Phony rules

##@ General

default: help summary ## When no target is specified, display the help and summary

summary: ## Sum up what the makefile will do, given the current configuration
	@$(ECHO) "\nReady to generate a bootable ISO for Fedora $(PP_input)$(FedoraMajor)$(EOC) ($(FedoraVersion))\n"
	@$(ECHO) "When ready:\n  make $(PP_command)$(PP_variable)<step>$(EOC)\n"
	@$(ECHO) "$(PP_section)$(PP_command)download$(EOC)\n  will download:"
	@printf  "  - %s\n" $(FedoraKeyName) $(OfficialCheckName) $(OfficialIsoName)
	@$(ECHO) "  to     $(PP_input)$(DownloadsFolder)$(EOC)"
	@$(ECHO) "  using  $(PP_input)$(Downloader)$(EOC)\n"
	@$(ECHO) "$(PP_section)$(PP_command)certificates$(EOC)"
	@$(ECHO) "  will generate certificates for Machine Owner Key verification"
	$(if $(FullName),@printf '  - %-20s: %s\n' 'FullName' '$(FullName)')
	$(if $(CountryCode),@printf '  - %-20s: %s\n' 'CountryCode' '$(CountryCode)')
	$(if $(City),@printf '  - %-20s: %s\n' 'City' '$(City)')
	$(if $(EmailAddress),@printf '  - %-20s: %s\n' 'EmailAddress' '$(EmailAddress)')
	@$(ECHO) "  to     $(PP_input)$(CertificateFolder)$(EOC)"
	@$(ECHO) "  using  $(PP_input)$(OPENSSL)$(EOC)\n"
	@$(ECHO) "$(PP_section)$(PP_command)extract$(EOC)"
	@$(ECHO) "  will extract from the official ISO:"
	@printf  "  - %s\n" $(ExtractedBootloaders:$(ExtractedFolder)/%=%)
	@$(ECHO) "  to     $(PP_input)$(ExtractedFolder)$(EOC)"
	@$(ECHO) "  using  $(PP_input)$(firstword $(XORRISO))$(EOC)\n"
	@$(ECHO) "$(PP_section)$(PP_command)evaluate$(EOC)\n  will fill the values:"
	@printf  "  - % -20s: %.40s\n" $(foreach var,$(ExportedVariables),$(var) '$(if $(filter Password RootPassword,$(var)),$(if $(value $(var)),[hidden],[missing]),$(subst $(quote),,$(value $(var))))')
	@$(ECHO) "  in :$(addprefix \n  - ,$(KickstartTemplates))"
	@$(ECHO) "  to     $(PP_input)$(KickstartFolder)$(EOC)"
	@$(ECHO) "  using  $(PP_input)$(ENVSUBST)$(EOC)\n"
	@$(ECHO) "$(PP_section)$(PP_command)grub/config$(EOC)"
	@$(ECHO) "  will generate a grub configuration with the following entries:"
	@printf  "  - % -15s: $(PP_input)%.45s$(EOC)\n" $(foreach entry,$(filter kickstart/entry_%,$(KickstartTemplates)),\
	`a=$(entry);b=$${a#*entry_};c=$${b%.*};echo $$c`\
	"`head -1 $(entry) | cut -d'\"' -f2`")
	@$(ECHO) "\n$(PP_section)$(PP_command)help$(EOC)\n  to learn how to use this makefile\n"

help: ## Display this help
	@awk 'BEGIN {FS = ":.*##"; printf "\nThis Makefile allows one to generate a custom ISO to install Fedora\n\nUsage:\n  make $(PP_command)$(PP_variable)<target>$(EOC)\n"} /^[\/a-zA-Z_0-9-]+:.*?##/ { printf "  $(PP_command)%-20s$(EOC) %s\n", $$1, $$2 } /^##@/ { printf "\n$(PP_section)%s$(EOC):\n", substr($$0, 5) } ' $(MAKEFILE_LIST)

raw_help: ## Display the help without color
	@$(MAKE) help --no-print-directory PP_command= PP_section= PP_variable= EOC=

.PHONY: default summary help raw_help

##@ Validation

test: ## Run regression tests for credentials, downloads, and template rendering
	@MAKE="$(firstword $(MAKE))" MAKEFLAGS= sh tests/regression.sh

.PHONY: test

##@ Check for requirements

check/configuration: ## Check local artifact configuration and identity values
	@if [ -z "$(LocalConfiguration)" ]; then \
		$(ECHO) "$(PP_error)Create values.mk for artifact builds; downloads do not require it.$(EOC)"; \
		exit 1; \
	fi
	@if [ -z "$$FullName" ]; then \
		$(ECHO) "$(PP_error)FullName must be set in values.mk for artifact builds.$(EOC)"; \
		exit 1; \
	fi
	@if [ -z "$$UserName" ]; then \
		$(ECHO) "$(PP_error)UserName must be set in values.mk for artifact builds.$(EOC)"; \
		exit 1; \
	fi

check/downloader: ## Check that the choosen downloader is installed
	@$(call check_command,Downloader)

check/gpg_verifier: ## Check that the GPG verifier is installed
	@$(call check_command,GPG_VERIFY)

check/shasum: ## Check that the sum checker is installed. It is used to verify files integrity
	@$(call check_command,SHA_SUM)

check/openssl: ## Check that openssl is installed. It is used to generate certificates
	@$(call check_command,OPENSSL)

check/xorriso: ## Check that xorriso is installed. It is needed to extract from and modify ISOs
	@$(call check_command,XORRISO)

check/envsubst: ## Check that envsubst is installed. It is used to evaluate templates using the environment
	@$(call check_command,ENVSUBST)

# Installer IDs come from entry filenames; fixed IDs come from the GRUB suffix.
GrubEntryIds = $(foreach entry,$(filter kickstart/entry_%,$(KickstartTemplates)),$(patsubst kickstart/entry_%.cfg,%,$(entry))) $(shell sed -n "s/.*--id '\([^']*\)'.*/\1/p" grub/suffix.cfg)

check/grub-default: ## Check that DefaultEntry matches a generated menu ID
	@for id in $(GrubEntryIds); do printf '%s\n' "$$id"; done | \
		grep -F -x -q '$(DefaultEntry)' || { \
			$(ECHO) "$(PP_error)DefaultEntry '$(DefaultEntry)' does not match any GRUB menu ID.$(EOC)"; \
			exit 1; \
		}

check/shards: ## Check that every referenced Kickstart shard exists
	@awk '/^%shard[ \t]+/ { \
		shard = $$2; file = "kickstart/" shard ".cfg"; \
		if (system("test -f \"" file "\"") != 0) { \
			print FILENAME ":" FNR ": missing shard " shard " (expected " file ")"; failed = 1; \
		} \
	} END { exit failed }' $(KickstartTemplates)

# Read hashes from the shell environment, not Make expansion, so dollar signs
# survive. Split $y$j9T$salt$hash into five fields. Require the default cost
# parameters, a 128+ bit salt, and the standard 43-character checksum.
check/credentials: ## Check that both installation password hashes are provided
	@for hash in "$$Password" "$$RootPassword"; do \
		 printf '%s' "$$hash" | awk -F'\\$$' 'NF == 5 && $$2 == "y" && $$3 == "j9T" && length($$4) >= 22 && length($$4) <= 86 && length($$5) == 43 && $$4 !~ /[^A-Za-z0-9.\/]/ && $$5 !~ /[^A-Za-z0-9.\/]/ { ok = 1 } END { exit !ok }' || { \
			$(ECHO) "$(PP_error)Password and RootPassword must be default-parameter yescrypt hashes; see README.md for the official Podman mkpasswd command.$(EOC)"; \
			exit 1; \
		}; \
	done

check/fat: ## Check that FAT manipulation tools are installed
	@$(call check_command,MAKE_FAT)
	@$(call check_command,MKDIR_FAT)
	@$(call check_command,CP_FAT)

check/all: check/configuration check/downloader check/gpg_verifier check/shasum check/openssl check/xorriso check/envsubst check/grub-default check/shards check/credentials check/fat ## Check that all requirements are installed

.PHONY: check/all check/configuration check/grub-default check/shards check/downloader check/gpg_verifier check/shasum check/openssl check/xorriso check/envsubst check/credentials check/fat

##@ Individual steps

download: $(OfficialIso) ## Download the official ISO (and check its integrity)

# Finish validation before recursive artifact builds so a failed guard cannot
# race downloads or artifact recipes during a parallel make.
certificates: check/configuration ## Generate a private public key pair used to sign the bootloader
	@$(MAKE) --no-print-directory $(MachineOwnerPEM) $(MachineOwnerDER) $(MachineOwnerKey)

extract: check/configuration ## Extract bootloaders from the official ISO
	@$(MAKE) --no-print-directory $(ExtractedBootloaders)

# Validate before the sub-make so missing credentials stop all artifact work.
evaluate: check/configuration check/credentials check/shards ## Evaluate kickstart scripts templates with the current values.
	@$(MAKE) --no-print-directory $(KickstartScripts)

grub/config: check/configuration check/grub-default ## Generate GRUB configuration: Create an entry for each kickstart script starting with 'entry_'.
	@$(MAKE) --no-print-directory $(GrubConfig)

boot/image: check/configuration ## Generate an image used to boot in EFI mode
	@$(MAKE) --no-print-directory $(EfiBoot)

.PHONY: download certificates extract evaluate grub/config boot/image

##@ ISO Generation

# A prerequisite alone is insufficient: Make could download the ISO first.
iso: check/configuration check/credentials check/shards check/grub-default ## Generate a bootable ISO image
	@$(MAKE) --no-print-directory $(IsoImage)

.PHONY: iso

##@ Removing generated files

clean/downloads: ## Remove downloaded files
	$(RM) $(OfficialIso) $(OfficialChecksum) $(FedoraKey)

clean/certificates: ## Remove certificates
	$(RM) -r $(CertificateFolder)

clean/extracted: ## Remove files extracted from the official ISO
	$(RM) -r $(ExtractedFolder)

clean/evaluated: ## Remove generated kickstart scripts
	$(RM) -r $(KickstartFolder)

clean/grub: ## Remove generated GRUB configuration files
	$(RM) $(GrubEntries) $(GrubConfig)

clean/efi: ## Remove the generated EFI boot image
	$(RM) $(EfiBoot)

clean/iso: ## Remove generated unsigned and signed ISO images
	$(RM) $(IsoImage) $(SignedIsoImage)

clean: clean/extracted ## Clean all generated and extracted files
	$(RM) -r $(GeneratedFolder)

clean/all: clean/downloads clean ## Remove all generated, extracted and downloaded files

.PHONY: clean/downloads clean/certificates clean/extracted clean/evaluated clean/grub clean/efi clean/iso clean clean/all

# Concrete rules

$(DownloadsFolder) $(GeneratedFolder) $(ExtractedFolder) $(CertificateFolder) $(KickstartFolder) $(GrubFolder):
	mkdir -p $@

# --------------- Second Expansion ---------------
# When a rule is expanded, both the target and the prerequisites
# are immediately evaluated. Enabling a second expansion allows
# a prerequisite to use automatic variables like $@, $*, etc
.SECONDEXPANSION:

$(FedoraKey): | $$(@D) check/downloader
	$(DOWNLOAD) $(FedoraKeyURL)/$(@F)
	@touch $@

$(OfficialChecksum): $(FedoraKey) | $$(@D) check/downloader check/gpg_verifier
	$(DOWNLOAD) $(OfficialIsoURL)/$(@F)
	$(GPG_VERIFY) --keyring $< $@
	@touch $@

# Fedora signs BSD-style "SHA256 (file) = hash" entries. Match this ISO's
# filename literally and require one valid 64-digit hash, not another file's.
$(OfficialIso): $(OfficialChecksum) | $$(@D) check/downloader check/shasum
	$(DOWNLOAD) $(OfficialIsoURL)/$(@F)
	@expected=$$(awk -v file='($(@F))' 'index($$0, "SHA256 " file " = ") == 1 { hash = substr($$0, length($$0) - 63); if (hash !~ /^[0-9A-Fa-f][0-9A-Fa-f]*$$/ || length(hash) != 64 || seen++) exit 1; print hash }' $<) || { $(RM) "$@"; exit 1; }; \
	actual=$$($(SHA_SUM) "$@" | cut -d' ' -f1) && \
	if [ -z "$$expected" ] || [ "$$expected" != "$$actual" ]; then \
		$(RM) "$@"; \
		$(ECHO) "$(PP_error)Checksum verification failed for $(@F).$(EOC)"; \
		exit 1; \
	fi
	@touch $@
# Update the timestamp to the time downloaded, not the time it was created upstream
# Because of course Fedora can only generate the checksum AFTER generating the ISO
# Using the upstream time would ALWAYS want to re-download the ISO as its dependency would be newer

# Repeat the guard order-only for direct artifact invocations. Normal
# ArtifactConfiguration prerequisites handle default and local timestamp changes.
$(MachineOwnerKey) $(MachineOwnerDER) &: $(ArtifactConfiguration) | check/configuration $$(@D) check/openssl
	$(OPENSSL) req -new -x509 -newkey rsa:2048 -nodes -days 3650 \
		-subj '$(if $(CountryCode),/C=$(CountryCode))$(if $(City),/L=$(City))/CN=$(FullName)$(if $(EmailAddress),/emailAddress=$(EmailAddress))' \
		-addext 'subjectKeyIdentifier=hash' \
		-addext 'authorityKeyIdentifier=keyid:always,issuer' \
		-addext "basicConstraints=critical,CA:FALSE" \
		-addext "extendedKeyUsage=codeSigning" \
		-addext "nsComment=OpenSSL Generated Certificate" \
		-outform DER -keyout $(MachineOwnerKey) -out $(MachineOwnerDER)

$(MachineOwnerPEM): $(MachineOwnerDER) $(ArtifactConfiguration) | check/configuration $$(@D) check/openssl
	$(OPENSSL) x509 -in $(MachineOwnerDER) -inform DER -outform PEM -out $@

# Extract as a set so a failed or partial extraction cannot leave a new
# mixture of bootloaders. Verify every output before installing it.
$(ExtractedBootloaders) &: $(OfficialIso) $(ArtifactConfiguration) | check/configuration $$(@D) check/xorriso
	@set -e; \
	temporary="$(ExtractedFolder)/.extract.tmp"; \
	trap '$(RM) -r "$$temporary"' EXIT HUP INT TERM; \
	$(RM) -r "$$temporary"; \
	mkdir -p "$$temporary"; \
	$(XORRISO) -osirrox on -indev $(OfficialIso) \
		-extract /EFI/BOOT/BOOT$(ARCHEFI).EFI "$$temporary/BOOT$(ARCHEFI).EFI" \
		-extract /EFI/BOOT/grub$(ArchEFI).efi "$$temporary/grub$(ArchEFI).efi" \
		-extract /EFI/BOOT/mm$(ArchEFI).efi "$$temporary/mm$(ArchEFI).efi"; \
	for name in $(ExtractedBootloaderNames); do \
		if [ ! -f "$$temporary/$$name" ] || [ ! -s "$$temporary/$$name" ]; then \
			$(ECHO) "$(PP_error)Missing or empty extracted bootloader: $(ExtractedFolder)/$$name$(EOC)"; \
			exit 1; \
		fi; \
	done; \
	for name in $(ExtractedBootloaderNames); do \
		mv "$$temporary/$$name" "$(ExtractedFolder)/$$name"; \
	done; \
	touch $(ExtractedBootloaders); \
	$(RM) -r "$$temporary"; \
	trap - EXIT HUP INT TERM

$(KickstartScripts): $(KickstartFolder)/%.cfg: kickstart/%.cfg $(ArtifactConfiguration) | check/configuration $$(@D) check/envsubst check/credentials check/shards
	# Render beside the target and rename only after both commands succeed.
	# This preserves the previous valid file and propagates failures on all shells.
	@temporary="$@.tmp"; \
	trap '$(RM) "$$temporary" "$$temporary.new"' EXIT HUP INT TERM; \
	$(ENVSUBST) '$(ExportedVariables:%=$$%)' < $< > "$$temporary" && \
	sed 's|^%shard \(.*\)$$|%ksappend /run/install/repo/kickstart/\1.cfg|' "$$temporary" > "$$temporary.new" && \
	mv "$$temporary.new" "$@" && \
	$(RM) "$$temporary" && \
	trap - EXIT HUP INT TERM

$(GrubEntries): $(filter kickstart/entry_%,$(KickstartTemplates)) grub/suffix.cfg $(ArtifactConfiguration) | check/configuration $$(@D) check/grub-default
	printf "default=$(DefaultEntry)\n" > $@
	printf "search --no-floppy --set=root --label '$(IsoLabel)'\n\n" >> $@
	for entry in $(filter kickstart/entry_%,$(KickstartTemplates)) ; \
	do \
		title=$$(head -1 $$entry | cut -d'"' -f2) ; \
		id=$${entry#*entry_} ; id=$${id%.*} ; \
		printf "menuentry '%s' --class fedora --class gnu --class os --id '%s' {\n\tset gfxpayload=keep\n\tlinuxefi /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=$(IsoLabel) inst.repo=hd:LABEL=$(IsoLabel):/ inst.ks=hd:LABEL=$(IsoLabel):/%s quiet\n\tinitrdefi /images/pxeboot/initrd.img\n}\n\n" "$$title" "$$id" "$$entry" >> $@ ; \
	done

$(GrubConfig): grub/prefix.cfg $(GrubEntries) grub/suffix.cfg | check/configuration $$(@D)
	cat $^ > $@

$(EfiBoot): $(ExtractedBootloaders) $(GrubConfig) $(ArtifactConfiguration) | check/configuration $$(@D) check/fat
	$(RM) $@
	bytes=$$(du --bytes --total --summarize $(ExtractedBootloaders) $(GrubConfig) | tail -1 | cut -f1) && \
	kilos=$$(echo "((($$bytes + 1023) / 1024 + 8192 + 1023) / 1024) * 1024" | bc) && \
	$(MAKE_FAT) $(MakeFatOptions) `(( $$kilos >= 36864 )) && echo -F 32` $@ $$kilos
	$(MKDIR_FAT) -i $@ "::/EFI" "::/EFI/BOOT"
	$(CP_FAT) -i $@ $(ExtractedBootloaders) $(GrubConfig) "::/EFI/BOOT"

$(IsoImage): $(OfficialIso) $(GrubConfig) $(EfiBoot) $(KickstartScripts) $(ArtifactConfiguration) | check/configuration $$(@D) check/xorriso
	$(RM) $@
	$(XORRISO) \
		-indev $(OfficialIso) \
		-outdev $@ \
		-map $(GrubConfig)      EFI/BOOT/grub.cfg \
		-map $(KickstartFolder) kickstart \
		-chmod_r a+r,a-w / -- \
		-as mkisofs \
		-iso-level 3 -full-iso9660-filenames \
		-joliet -joliet-long -rational-rock \
		-volid "$(IsoLabel)" --preparer "$(FullName)" \
		-partition_offset 16 \
		-append_partition 2 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B' $(EfiBoot) \
		-appended_part_as_gpt \
		-eltorito-alt-boot \
		-e '--interval:appended_partition_2:all::' \
		-no-emul-boot

# Put at the end because it is not well parsed by editors providing syntax color
quote := '
