# Manual source and Arch packaging. No network, installation or publication.
DIST_DIR ?= $(BUILD)/dist
DIST_ROOT := $(DIST_NAME)-$(VERSION)
DIST_FILE := $(DIST_ROOT).tar.gz
PKGREL ?= 1
REPO ?= https://github.com/coxackie/$(DIST_NAME)

.PHONY: dist distcheck aur-local aur

dist:
	@set -eu; export LC_ALL=C; \
	test '$(VERSION)' = "$$(cat VERSION)" && printf '%s\n' '$(VERSION)' | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' || exit 1; \
	mkdir -p "$(DIST_DIR)"; tmp=$$(mktemp -d "$(DIST_DIR)/.dist.XXXXXXXX"); \
	trap 'rm -rf "$$tmp"' EXIT; \
	sort -cu packaging/files; \
	root=$$(pwd -P); \
	while IFS= read -r file || test -n "$$file"; do \
		case "$$file" in .*|*/.*|PKGBUILD|*/PKGBUILD|build/*|build-*/*|compile_flags.txt|*.pkg.tar.*|*.src.tar.*) \
			echo "Local-only input: $$file" >&2; exit 1;; esac; \
		test -f "$$file" && test "$$(realpath -e -- "$$file")" = "$$root/$$file" || \
			{ echo "Invalid or linked input: $$file" >&2; exit 1; }; \
	done < packaging/files; \
	tar --format=gnu --mtime=@0 --numeric-owner --owner=0 --group=0 --mode=0644 \
	    --transform='s,^,$(DIST_ROOT)/,' --verbatim-files-from --no-recursion \
	    -cf "$$tmp/source.tar" -T packaging/files; \
	gzip -n -9 -c "$$tmp/source.tar" > "$$tmp/$(DIST_FILE)"; \
	mv "$$tmp/$(DIST_FILE)" "$(DIST_DIR)/"; \
	(cd "$(DIST_DIR)" && sha256sum "$(DIST_FILE)" > "$(DIST_FILE).sha256" && cat "$(DIST_FILE).sha256")

distcheck: dist
	@set -eu; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	tar -xzf "$(DIST_DIR)/$(DIST_FILE)" -C "$$tmp"; \
	$(MAKE) --no-print-directory -C "$$tmp/$(DIST_ROOT)" DIST_DIR=build/dist dist; \
	cmp "$(DIST_DIR)/$(DIST_FILE)" "$$tmp/$(DIST_ROOT)/build/dist/$(DIST_FILE)"

# Rehearsals use the local source only. The public recipe consumes the exact
# manually attached asset, not a host-generated archive of the tag.
aur-local aur: distcheck
	@set -eu; out="$(BUILD)/$@"; mkdir -p "$$out"; \
	repo='$(REPO)'; \
	printf '%s\n' "$$repo" | grep -Eq '^https://github.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$$' || { echo 'Set REPO to the confirmed GitHub project URL.' >&2; exit 1; }; \
	if [ '$@' = aur-local ]; then \
		base=''; \
		cp "$(DIST_DIR)/$(DIST_FILE)" "$$out/"; \
	else \
		test -s LICENSE && grep -qx LICENSE packaging/files && ! grep -q LicenseRef-Unspecified packaging/PKGBUILD.in || { echo 'Resolve licensing before distribution.' >&2; exit 1; }; \
		base='$$url/releases/download/v$$pkgver/'; \
		install -m644 LICENSE "$$out/LICENSE"; \
	fi; \
	printf '%s\n' '$(PKGREL)' | grep -Eq '^[1-9][0-9]*$$'; \
	read -r hash _ < "$(DIST_DIR)/$(DIST_FILE).sha256"; \
	sed -e 's/@VERSION@/$(VERSION)/g' -e 's/@PKGREL@/$(PKGREL)/g' -e "s/@SHA256@/$$hash/" \
	    -e "s|@REPO@|$$repo|" -e "s|@BASE@|$$base|" packaging/PKGBUILD.in > "$$out/PKGBUILD"; \
	makepkg -D "$$out" --printsrcinfo > "$$out/.SRCINFO"
