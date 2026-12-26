# Optional maintainer targets; building the kernel only requires build.py.
BUILD ?= build
VERSION := $(strip $(file <VERSION))
DIST_NAME := lysithea

.PHONY: help
help:
	@echo 'Build and install: python3 build.py --prefix PREFIX [--destdir STAGE]'
	@echo 'Manual release checks: make distcheck or make aur-local'

include packaging/release.mk
