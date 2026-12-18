.PHONY: test vet goldens goldens-verify cascade ratchet readme premailer-outputs premailer-verify bench fmt differential emails bench-report bench-compare

ORACLE := testdata/oracle

test: ## run the parity suite
	go test -race ./...

vet:
	go vet ./...

fmt:
	go fmt ./...

goldens: ## regenerate expectations from pinned juice and mensch, then review the diff
	cd $(ORACLE) && npm ci --silent && node generate.mjs && node mensch.mjs

goldens-verify: ## fail if committed goldens disagree with pinned juice or mensch
	cd $(ORACLE) && npm ci --silent && node generate.mjs --check && node mensch.mjs --check

CHROME_PATH ?= $(or $(shell command -v google-chrome),/Applications/Google Chrome.app/Contents/MacOS/Google Chrome)

cascade: ## render every fixture in headless Chrome as written and inlined; computed styles must match
	cd $(ORACLE) && npm ci --silent
	JUICER_CASCADE=1 CHROME_PATH="$(CHROME_PATH)" go test -run TestCascade -timeout 20m .

ratchet: ## drop skip lines whose cases now pass, narrowing */ lines to the variants still failing, and update the README counts (cascade: JUICER_RATCHET=1 make cascade)
	JUICER_RATCHET=1 JUICER_UPDATE_README=1 go test -run 'TestParity|TestPremailerSemantics' -count=1 .

readme: ## rewrite the README's parity and premailer counts from the tests that measure them (cascade: JUICER_UPDATE_README=1 make cascade)
	JUICER_UPDATE_README=1 go test -run 'TestParity|TestPremailerSemantics' -count=1 .

PREMAILER := testdata/oracle/premailer

premailer-outputs: ## regenerate premailer's outputs from the pinned gem (needs Ruby), then review the diff
	cd $(PREMAILER) && bundle install --quiet && LANG=en_US.UTF-8 bundle exec ruby generate.rb

premailer-verify: ## fail if committed premailer outputs disagree with the pinned gem
	cd $(PREMAILER) && bundle install --quiet && LANG=en_US.UTF-8 bundle exec ruby generate.rb --check

bench:
	go test -run "^$$" -bench . -benchmem -count 10

bench-report: ## this package and juice on the same documents, as a markdown table
	cd $(ORACLE) && npm ci --silent && node benchreport.mjs

BASE ?= origin/main
BENCH_DIR ?= $(or $(TMPDIR),/tmp)/go-juicer-bench
BENCH_RE := ^(BenchmarkInline|BenchmarkShapes)$$
BENCHSTAT := golang.org/x/perf/cmd/benchstat@v0.0.0-20260908200009-22c9c6c9d4da

bench-compare: ## benchmark BASE (a git ref) against the working tree, alternating runs on this machine
	git worktree remove --force $(BENCH_DIR)/base 2>/dev/null || true
	rm -rf $(BENCH_DIR) && mkdir -p $(BENCH_DIR)
	git worktree add -q --detach $(BENCH_DIR)/base $(BASE)
	for i in 1 2 3 4 5 6; do \
		(cd $(BENCH_DIR)/base && go test -run '^$$' -bench '$(BENCH_RE)' -benchmem -count 1 .) >> $(BENCH_DIR)/base.txt && \
		go test -run '^$$' -bench '$(BENCH_RE)' -benchmem -count 1 . >> $(BENCH_DIR)/head.txt || exit 1; \
	done
	git worktree remove --force $(BENCH_DIR)/base
	go run $(BENCHSTAT) base=$(BENCH_DIR)/base.txt head=$(BENCH_DIR)/head.txt

SEED ?= 1
TARGET ?= juice-12
COUNT ?= 10000
CORPUS ?= $(CURDIR)/testdata/differential.jsonl

differential: ## compare with juice (TARGET juice-12 or juice-9) on COUNT generated documents from SEED, minimizing mismatches
	cd $(ORACLE) && npm ci --silent && node differential.mjs --seed $(SEED) --count $(COUNT) --target $(TARGET) > $(CORPUS)
	JUICER_DIFFERENTIAL=$(CORPUS) JUICER_MINIMIZE=1 go test -run TestDifferential -v -timeout 60m .

EMAILS_VERSION ?= v1.0.2
EMAILS_DIR ?= $(or $(TMPDIR),/tmp)/go-juicer-emails
EMAILS_PACK := $(EMAILS_DIR)/synthetic-email-corpus-$(EMAILS_VERSION).messages.zst
EMAILS ?= $(CURDIR)/testdata/emails.jsonl

$(EMAILS_PACK):
	mkdir -p $(EMAILS_DIR)
	curl -sSfL -o $@.part https://github.com/postalsys/synthetic-email-corpus/releases/download/$(EMAILS_VERSION)/$(notdir $@) && mv $@.part $@

EMAILS_TEMPLATES := \
	foundation/foundation-emails@7a37ae4cad4f97068f8257ba92a67a261080e3c5 \
	emailmonday/Cerberus@af3cec9dd12fbbea0c6e9a1b0bf82a0479726957 \
	ActiveCampaign/postmark-templates@fa73527acb4eb59cf673a54572d213e908f1515c \
	mailgun/transactional-email-templates@e05e59e8c1e0fa7ffbacc7a165a609fd37c590b5 \
	leemunroe/responsive-html-email-template@60b5b6ddf9600e4b7d7e1ef60e5a3a8f1e56e186 \
	ColorlibHQ/email-templates@3018557fe943fb1c3e3367aa52d39b2fca44f725 \
	konsav/email-templates@f0a29dae21533af2c4737ffcb01863fc8c038046 \
	InterNations/antwort@ff8b8d697d687c8e3d0a4e49fcc718dc7568861b \
	sendwithus/templates@f555e49038ed9ac05a39bf7048a73616f69680ac \
	premailer/premailer@584968c2649a8c07e0828f533b6e5b5d8f428152 \
	peterbe/premailer@f4ded0b9701c4985e7ff5c5beda83324c264ea62
EMAILS_TEMPLATE_DIRS := $(addprefix $(EMAILS_DIR)/templates/,$(EMAILS_TEMPLATES))

$(EMAILS_TEMPLATE_DIRS):
	mkdir -p $@.part
	curl -sSfL https://codeload.github.com/$(subst @,/tar.gz/,$(patsubst $(EMAILS_DIR)/templates/%,%,$@)) | tar -xz --strip-components=1 -C $@.part
	mv $@.part $@

emails: $(EMAILS_PACK) $(EMAILS_TEMPLATE_DIRS) ## compare with juice (TARGET juice-12 or juice-9) on the HTML of every message in the synthetic email corpus and every template in EMAILS_TEMPLATES, minimizing mismatches
	cd $(ORACLE) && npm ci --silent && node emails.mjs --pack $(EMAILS_PACK) $(addprefix --templates ,$(EMAILS_TEMPLATE_DIRS)) --target $(TARGET) > $(EMAILS)
	JUICER_DIFFERENTIAL=$(EMAILS) JUICER_MINIMIZE=1 go test -run TestDifferential -v -timeout 60m .
