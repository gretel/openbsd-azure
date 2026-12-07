# OpenBSD 8.0 image for Azure
#
# Build, verify, upload and deploy.  Run "make" once to do the whole local
# build; the individual steps are safe to re-run (the installer step is not:
# it starts from a blank disk).  "make deploy" re-uploads the VHD only when it
# changes and never rebuilds it.

RELEASE ?= 8.0
ARCH    ?= amd64
export RELEASE ARCH

# Azure parameters. Deployment is OpenTofu (tofu/), EU regions only; the region
# and size defaults there are what this subscription can actually get: see README.
TOFU_VARS ?=
export TOFU_VARS

SHELL := /bin/sh

.PHONY: all build fetch iso install configure image deploy teardown clean info lint fmt tofu-init tofu-plan tofu-apply tofu-destroy

all: build

build: fetch iso install configure image
	@echo "==> work/OpenBSD-$(RELEASE)-$(ARCH).vhd is ready"

fetch:
	build/00-fetch.sh

# Each step uses the previous step's artifact and checks for it.  They are not
# declared as prerequisites on purpose: "make image" must convert the disk on
# hand, not re-run the installer over it (which is what a prerequisite chain does,
# because these targets are phony).
iso:
	build/01-mkiso.sh

install:
	build/02-install.sh

configure:
	build/03-configure.sh

image:
	build/04-image.sh

tofu-init:
	tofu -chdir=tofu init -input=false

tofu-plan: tofu-init
	tofu -chdir=tofu plan -input=false $(TOFU_VARS)

tofu-apply: tofu-init
	tofu -chdir=tofu apply -input=false -auto-approve $(TOFU_VARS)

tofu-destroy:
	tofu -chdir=tofu destroy -input=false -auto-approve $(TOFU_VARS)

deploy: tofu-apply

teardown: tofu-destroy

lint:
	shellcheck build/*.sh build/remote/*.sh
	shfmt -d -s build/*.sh build/remote/*.sh

fmt:
	shfmt -w -s build/*.sh build/remote/*.sh

info:
	@echo "release        : $(RELEASE)"
	@echo "arch           : $(ARCH)"
	@echo "raw disk       : work/openbsd$(shell echo $(RELEASE) | tr -d .)-$(ARCH).raw"
	@echo "vhd            : work/OpenBSD-$(RELEASE)-$(ARCH).vhd"

clean:
	@command -v trash >/dev/null || { echo "clean uses trash (brew install trash)" >&2; exit 1; }
	trash work dl .cache
