GO ?= go
# The framework tools (reasonr-build: the engine from the manifest; reasonr
# and reasonrd: make tools) and the pilot parts the platform is built from,
# by version: pilot-model at the tag MODEL (the model the configurations
# are checked against) and pilot-ui at the tag UI (the UI build in the
# image) and pilot-docs at the tag DOCS (the instructions the assistant
# links), checked out by make deps into .deps/. PILOT_MODEL, PILOT_UI and
# PILOT_DOCS — checkouts of them — take others; MODEL_REPO, UI_REPO and
# DOCS_REPO other repositories (a mirror on a local GitLab).
# reasonr from reasonr-compiler at COMPILER, reasonrd from reasonr-dist at REASONR.
COMPILER ?= v0.8.1
REASONR ?= v0.8.1
REASONR_BUILD ?= v0.8.1
# reasonr-auth: the realm of a tenant from the model (deploy/keycloak).
AUTH ?= v0.8.1
TENANT ?= default
MODEL ?= v0.8.1
UI ?= v0.8.1
DOCS ?= v0.8.1
MODEL_REPO ?= https://github.com/reasonr-lang/pilot-model
UI_REPO ?= https://github.com/reasonr-lang/pilot-ui
DOCS_REPO ?= https://github.com/reasonr-lang/pilot-docs
PILOT_MODEL ?= .deps/pilot-model
PILOT_UI ?= .deps/pilot-ui
PILOT_DOCS ?= .deps/pilot-docs
# reasonr-deploy at DEPLOY: the environments' checker and renderer and the
# Ansible collection reasonr.platform (plan 0042 of reasonr-compiler),
# checked out by make deploy-deps into .deps/reasonr-deploy; DEPLOY_DIR — a
# checkout of it — takes another. INTEGRATIONS: pilot-integrations' checkout
# for its image.
DEPLOY ?= v0.8.1
DEPLOY_DIR ?= .deps/reasonr-deploy
INTEGRATIONS ?= ../pilot-integrations
export PILOT_MODEL := $(abspath $(PILOT_MODEL))
export PILOT_UI := $(abspath $(PILOT_UI))
export PILOT_DOCS := $(abspath $(PILOT_DOCS))

.PHONY: all check deps ui tools monitoring fmt-check vet lint test test-race images realm deploy-deps deploy-check staging staging-drift staging-images staging-k8s staging-hybrid staging-hybrid-tunnels archive staging-vms

all: check

check: fmt-check vet lint test

deps:
	if [ "$(PILOT_MODEL)" = "$(CURDIR)/.deps/pilot-model" ]; then \
	  rm -rf .deps/pilot-model && git clone -q --depth 1 --branch $(MODEL) $(MODEL_REPO) .deps/pilot-model; \
	fi
	if [ "$(PILOT_UI)" = "$(CURDIR)/.deps/pilot-ui" ]; then \
	  rm -rf .deps/pilot-ui && git clone -q --depth 1 --branch $(UI) $(UI_REPO) .deps/pilot-ui; \
	fi
	if [ "$(PILOT_DOCS)" = "$(CURDIR)/.deps/pilot-docs" ]; then \
	  rm -rf .deps/pilot-docs && git clone -q --depth 1 --branch $(DOCS) $(DOCS_REPO) .deps/pilot-docs; \
	fi
	cd "$(PILOT_MODEL)" && reasonr mod download

# The UI build the engine serves in the tests (web/dist of pilot-ui).
ui:
	cd "$(PILOT_UI)/web" && npm ci --no-audit --no-fund && npm run build

tools:
	$(GO) install github.com/reasonr-lang/reasonr-compiler/cmd/reasonr@$(COMPILER)
	$(GO) install github.com/reasonr-lang/reasonr-dist/cmd/reasonrd@$(REASONR)
	$(GO) install github.com/reasonr-lang/reasonr-engine/cmd/reasonr-build@$(REASONR_BUILD)
	$(GO) install github.com/reasonr-lang/reasonr-auth/cmd/reasonr-auth@$(AUTH)
	$(GO) install honnef.co/go/tools/cmd/staticcheck@2026.2.2

# The Keycloak realm of the tenant TENANT from the pinned model
# (deploy/keycloak/README.md): the riders' and drivers' apps sign in by
# phone, agents through the client mcp, the external systems' service
# accounts by the master secret in REASONR_SYSTEMS_SECRET. Keycloak calls
# the engine's phone provider at its public address: in production mode
# it takes no plain-HTTP address but a local one.
realm:
	mkdir -p deploy/keycloak/realms
	cd "$(PILOT_MODEL)" && reasonr-auth realm --tenant $(TENANT) --title Fareline \
	  --engine https://app.fareline.example.com \
	  --smtp smtp.fareline.example.com:587 --from noreply@fareline.example.com \
	  --phone Rider,Driver --agents src > $(CURDIR)/deploy/keycloak/realms/$(TENANT).json

fmt-check:
	@out=$$(gofmt -l src); if [ -n "$$out" ]; then echo "gofmt needed:"; echo "$$out"; exit 1; fi

vet:
	cd src/engine && $(GO) vet ./...

lint:
	cd src/engine && staticcheck ./...

# The tests read the model and the UI build outside this module: -count=1.
test:
	cd src/engine && $(GO) test -count=1 ./...

test-race:
	cd src/engine && $(GO) test -race -count=1 ./...

# The fareline-engine image: the engine from the released modules and the UI
# build of pilot-ui.
images:
	docker build --build-arg REASONR_BUILD=$(REASONR_BUILD) --build-context ui="$(PILOT_UI)/web" --build-context instructions="$(PILOT_DOCS)/instructions" -f src/Dockerfile -t fareline-engine:0.8.1 .

# The environments (deploy/, plan 0042): each description checked against
# the manifest and its engine.yaml.
REASONRD ?= reasonrd
DEPLOY_CMD = go run -C "$(DEPLOY_DIR)" ./cmd/reasonr-deploy -C "$(CURDIR)"

deploy-deps:
	if [ "$(DEPLOY_DIR)" = ".deps/reasonr-deploy" ]; then \
	  rm -rf .deps/reasonr-deploy && git clone -q --depth 1 --branch $(DEPLOY) https://github.com/reasonr-lang/reasonr-deploy .deps/reasonr-deploy; \
	fi

deploy-check:
	$(DEPLOY_CMD) check

# Staging (deploy/environments/staging, the combination C3): the images
# saved for a host no registry reaches, the realm from the model with
# staging's addresses, the secrets made, then the collection's playbook.
# The host is in inventory.yaml (locally the Lima virtual machine c3); the
# names app.fareline.test and sso.fareline.test point at it.
# The monitoring's rules and dashboards from the pinned model (compiler
# plan 0048): the percentiles, the alerts of the calls' objectives and of
# staging's defaults, a dashboard per bounded context.
monitoring:
	mkdir -p .deploy/monitoring
	cd "$(PILOT_MODEL)" && $(REASONRD) telemetry rules --model src --config "$(CURDIR)/deploy/environments/staging/engine.yaml" > "$(CURDIR)/.deploy/monitoring/rules.yaml"
	cd "$(PILOT_MODEL)" && $(REASONRD) telemetry dashboards --model src --config "$(CURDIR)/deploy/environments/staging/engine.yaml" --out "$(CURDIR)/.deploy/monitoring/dashboards"

staging: staging-images .deploy/staging/realms/default.json monitoring
	$(DEPLOY_CMD) secrets staging
	$(DEPLOY_CMD) render staging
	ANSIBLE_COLLECTIONS_PATH="$(abspath $(DEPLOY_DIR))/ansible" ANSIBLE_HOST_KEY_CHECKING=False \
	  ansible-playbook -i .deploy/staging/inventory.yml .deploy/staging/site.yml < /dev/null

# The drift: what the playbook would change on staging now (a manual change
# shows here); the pipeline runs it on a schedule.
staging-drift:
	$(DEPLOY_CMD) render staging
	ANSIBLE_COLLECTIONS_PATH="$(abspath $(DEPLOY_DIR))/ansible" ANSIBLE_HOST_KEY_CHECKING=False \
	  ansible-playbook --check --diff -i .deploy/staging/inventory.yml .deploy/staging/site.yml < /dev/null

staging-images:
	mkdir -p .deploy/images
	docker save -o .deploy/images/fareline-engine.tar fareline-engine:0.8.1
	docker save -o .deploy/images/fareline-integrations.tar fareline-integrations:0.8.1
	docker save -o .deploy/images/fareline-osrm.tar fareline-osrm:0.7.10
	docker save -o .deploy/images/fareline-photon.tar fareline-photon:0.7.10

.deploy/staging/realms/default.json:
	$(DEPLOY_CMD) secrets staging
	mkdir -p $(@D)
	cd "$(PILOT_MODEL)" && REASONR_SYSTEMS_SECRET="$$(cat $(CURDIR)/.deploy/staging/secrets/systems-secret)" \
	  reasonr-auth realm --tenant default --title Fareline --engine http://app.fareline.test:8080 \
	  --phone Rider,Driver --agents src > $(CURDIR)/$@

# Staging in Kubernetes (deploy/environments/staging-k8s, the combination
# C1): the engine's image with the model and its modules (loaded into the
# kind cluster KIND), the secrets as Kubernetes Secrets, the environment
# rendered into the GitOps repository GITOPS (a git repository Argo CD
# reads at GITOPS_URL) and committed, then Argo CD's root Application.
# Locally the cluster is kind with Argo CD; the apps reach it through
# kubectl port-forward at localhost:8080 (the engine) and :8180 (Keycloak).
KIND ?= c1
GITOPS ?= .deploy/gitops
GITOPS_URL ?= git://host.docker.internal/gitops
staging-k8s: .deploy/staging-k8s/realms/default.json
	img=$$($(DEPLOY_CMD) image staging-k8s | tail -1) && \
	  if [ -n "$(KIND)" ]; then kind load docker-image $$img --name $(KIND); fi
	$(DEPLOY_CMD) secrets --kubernetes staging-k8s | kubectl apply -f -
	[ -d $(GITOPS)/.git ] || git init -q -b main $(GITOPS)
	rm -rf $(GITOPS)/staging-k8s
	$(DEPLOY_CMD) render -o $(abspath $(GITOPS))/staging-k8s --repo $(GITOPS_URL) --path staging-k8s staging-k8s
	cd $(GITOPS) && git add -A && (git diff --cached --quiet || git commit -qm "staging-k8s from $$(git -C $(CURDIR) rev-parse --short HEAD)") && \
	  if git remote | grep -q .; then git push -q; fi
	kubectl apply -f $(GITOPS)/staging-k8s/argocd/root.yaml

# The realm of staging-k8s: the apps sign in through Keycloak at
# localhost:8180, the engine's phone provider at localhost:8080 for the
# browser and at engine:8080 in the cluster.
.deploy/staging-k8s/realms/default.json:
	$(DEPLOY_CMD) secrets staging-k8s
	mkdir -p $(@D)
	cd "$(PILOT_MODEL)" && REASONR_SYSTEMS_SECRET="$$(cat $(CURDIR)/.deploy/staging-k8s/secrets/systems-secret)" \
	  reasonr-auth realm --tenant default --title Fareline --engine http://localhost:8080 --internal http://engine:8080 \
	  --phone Rider,Driver --agents src > $(CURDIR)/$@

# Staging in the combination C2 (deploy/environments/staging-hybrid): the
# engine and Keycloak in the kind cluster as staging-k8s, PostgreSQL, Vault
# and RustFS as Linux services on C4's virtual machines. The playbook
# beside (.deploy/staging-hybrid-hosts) makes the parts on the hosts and
# Vault's token first; then the image, the secrets, the hosts' addresses
# (EndpointSlices, which Argo CD leaves out) and the GitOps repository as
# staging-k8s. kind reaches the hosts' parts through the
# Mac's ports staging-hybrid-tunnels forwards (inventory.yaml, reach).
staging-hybrid: .deploy/staging-hybrid/realms/default.json staging-hybrid-tunnels
	[ -d $(GITOPS)/.git ] || git init -q -b main $(GITOPS)
	rm -rf $(GITOPS)/staging-hybrid
	$(DEPLOY_CMD) render -o $(abspath $(GITOPS))/staging-hybrid --repo $(GITOPS_URL) --path staging-hybrid staging-hybrid
	OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES ANSIBLE_HOST_KEY_CHECKING=False \
	  ansible-playbook -i .deploy/staging-hybrid-hosts/inventory.yml .deploy/staging-hybrid-hosts/site.yml < /dev/null
	img=$$($(DEPLOY_CMD) image staging-hybrid | tail -1) && \
	  if [ -n "$(KIND)" ]; then kind load docker-image $$img --name $(KIND); fi
	$(DEPLOY_CMD) secrets --kubernetes staging-hybrid | kubectl apply -f -
	kubectl apply -f .deploy/staging-hybrid-hosts/endpoints.yaml
	cd $(GITOPS) && git add -A && (git diff --cached --quiet || git commit -qm "staging-hybrid from $$(git -C $(CURDIR) rev-parse --short HEAD)") && \
	  if git remote | grep -q .; then git push -q; fi
	kubectl apply -f $(GITOPS)/staging-hybrid/argocd/root.yaml

# The Mac's ports kind reaches the hosts' parts at (inventory.yaml's reach),
# forwarded through the first virtual machine's SSH port.
staging-hybrid-tunnels:
	pgrep -f "25432:192.168.104.3:5432" >/dev/null || ssh -f -N -o StrictHostKeyChecking=accept-new -o ExitOnForwardFailure=yes \
	  -i ~/.lima/_config/user -p 49752 nikitamatsko@127.0.0.1 \
	  -L 25432:192.168.104.3:5432 -L 25433:192.168.104.1:5432 \
	  -L 28200:192.168.104.3:8200 -L 28201:192.168.104.4:8200 -L 28202:192.168.104.1:8200 \
	  -L 29000:192.168.104.3:9000 -L 29001:192.168.104.4:9000 -L 29002:192.168.104.1:9000

# The realm of staging-hybrid: staging-k8s's, with this environment's secret.
.deploy/staging-hybrid/realms/default.json:
	$(DEPLOY_CMD) secrets staging-hybrid
	mkdir -p $(@D)
	cd "$(PILOT_MODEL)" && REASONR_SYSTEMS_SECRET="$$(cat $(CURDIR)/.deploy/staging-hybrid/secrets/systems-secret)" \
	  reasonr-auth realm --tenant default --title Fareline --engine http://localhost:8080 --internal http://engine:8080 \
	  --phone Rider,Driver --agents src > $(CURDIR)/$@

# The release's archive for Linux services (staging-vms, the combination C4):
# the engine's image's filesystem — the engine, the interface's build, the
# instructions — which each role's unit runs in (RootDirectory).
ARCHIVE_IMAGE ?= fareline-engine:0.8.1
archive:
	mkdir -p .deploy/images
	id=$$(docker create $(ARCHIVE_IMAGE)) && docker export $$id | gzip > .deploy/images/fareline-app-0.8.1-linux-arm64.tar.gz; docker rm $$id >/dev/null

# Staging as Linux services on three virtual machines (C4): Debian 13 and
# Rocky Linux 10 (inventory.yaml), PostgreSQL by autobase's Patroni, Vault's
# raft, Keycloak on two, RustFS distributed, the engine on two. The
# collections: reasonr-deploy's and vitabaks.autobase (ANSIBLE_COLLECTIONS_PATH).
staging-vms: archive .deploy/staging-vms/realms/default.json
	$(DEPLOY_CMD) secrets staging-vms
	$(DEPLOY_CMD) render staging-vms
	# OBJC_DISABLE_INITIALIZE_FORK_SAFETY: a controller on macOS, whose forked
	# workers otherwise die on a lookup of a release's index.
	OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES ANSIBLE_HOST_KEY_CHECKING=False \
	  ansible-playbook -i .deploy/staging-vms/inventory.yml .deploy/staging-vms/site.yml < /dev/null

.deploy/staging-vms/realms/default.json:
	$(DEPLOY_CMD) secrets staging-vms
	mkdir -p $(@D)
	cd "$(PILOT_MODEL)" && REASONR_SYSTEMS_SECRET="$$(cat $(CURDIR)/.deploy/staging-vms/secrets/systems-secret)" \
	  reasonr-auth realm --tenant default --title Fareline --engine http://app.fareline.test:8080 \
	  --phone Rider,Driver --agents src > $(CURDIR)/$@

# The stages of continuous delivery (reasonr-release): commit — the fast
# checks, the tests on PostgreSQL skipped without its address, before
# every commit (.githooks/pre-commit) and first in a release; acceptance —
# the engine's tests on a live PostgreSQL (REASONR_TEST_POSTGRES).
.PHONY: commit acceptance config-check
commit: fmt-check vet lint test config-check
acceptance: test

# Every engine configuration against the pinned model (reasonrd check): an
# error but C0014 fails — the UI directory is the image's, not this
# machine's. 0.8.1's acceptance stage found the engines without the store
# of the reports' analytics rows (C0019).
CONFIGS = engine.yaml engine.dev.yaml deploy/environments/staging/engine.yaml deploy/environments/staging-k8s/engine.yaml
config-check:
	@for f in $(CONFIGS); do \
	  out=$$(reasonrd check --config $$f "$(PILOT_MODEL)/src" 2>&1); \
	  bad=$$(echo "$$out" | grep ': error ' | grep -v ' error C0014:'); \
	  if [ -n "$$bad" ]; then echo "$$bad"; exit 1; fi; \
	  echo "$$f: no error but the image's UI directory"; \
	done

