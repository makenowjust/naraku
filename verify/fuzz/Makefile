# The fuzz targets of Naraku (targets/*.c), built with libFuzzer, and their
# replay without it. Each target is a file of targets/ that defines
# LLVMFuzzerTestOneInput; every file there is built, so a new target needs no
# change here.
#
#   make                       build the targets with libFuzzer, ASan and UBSan
#   make replay                build the replay of the targets with $(CC) and run
#                              each on its corpus (corpus/<target>/)
#   make seeds                 write the seed inputs (build/fuzz/seeds/<target>/)
#   make TARGETS="scheme"      only some targets
#   make clean
#
# The fuzzing itself, the minimization of the corpus and the replay are run
# by `rake verify:fuzz`, `rake verify:fuzz:merge` and `rake verify:fuzz:replay`
# (README.md). The builds are in build/fuzz/ at the top of the repository.

ROOT := ../..
OUT := $(ROOT)/build/fuzz

.DEFAULT_GOAL := all

# The clang with libFuzzer (Apple's clang has none): Homebrew's LLVM by default.
CLANG ?= $(or $(wildcard /opt/homebrew/opt/llvm/bin/clang),$(wildcard /usr/local/opt/llvm/bin/clang),clang)
CC ?= cc

V = 0
Q1 = $(V:1=)
Q = $(Q1:0=@)
ECHO1 = $(V:1=@ :)
ECHO = $(ECHO1:0=@ echo)

ALL_TARGETS := $(sort $(basename $(notdir $(wildcard targets/*.c))))
TARGETS ?= $(ALL_TARGETS)

# The sources of Naraku, the support of the tests in C (but their runner),
# and the support of the targets.
HEADERS := $(wildcard $(ROOT)/include/*.h $(ROOT)/include/naraku/*.h $(ROOT)/include/naraku/internal/*.h $(ROOT)/src/*/generated/*.h $(ROOT)/src/*/*/generated/*.h)
LIB_SOURCES := $(wildcard $(ROOT)/src/*.c $(ROOT)/src/*/*.c $(ROOT)/src/*/*/*.c $(ROOT)/src/*/*/*/*.c $(ROOT)/src/*/*/*/*/*.c)
TEST_SOURCES := $(filter-out %/test_main.c,$(wildcard $(ROOT)/test/c/*.c))
TEST_HEADERS := $(wildcard $(ROOT)/test/c/*.h)
SUPPORT_HEADERS := fuzz_support.h $(TEST_HEADERS)

# Both builds check the assertions of the internal code
# (naraku/internal/assertions.h).
CPPFLAGS := -I$(ROOT)/include -DNARAKU_ASSERTIONS
WARNINGS := -std=c99 -Wall -Werror -Wextra -Wpedantic -Wundef -Wconversion -Wno-missing-braces -Wimplicit-fallthrough
FUZZ_FLAGS := -g -O1 -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=undefined
REPLAY_FLAGS := -g -O2

# The objects of a build in $(OUT)/$(1): $(2) the compiler, $(3) the flags of
# Naraku and the targets, $(4) the flags of the support (not instrumented for
# the coverage of libFuzzer, so that it follows the code of Naraku).
define objects
$(1)_LIB := $$(patsubst $(ROOT)/src/%.c,$(OUT)/$(1)/src/%.o,$$(LIB_SOURCES))
$(1)_TEST := $$(patsubst $(ROOT)/test/c/%.c,$(OUT)/$(1)/test/%.o,$$(TEST_SOURCES))
$(1)_SUPPORT := $(OUT)/$(1)/fuzz_support.o

$(OUT)/$(1)/src/%.o: $(ROOT)/src/%.c $$(HEADERS) Makefile
	$$(ECHO) "compiling $$(@:$(ROOT)/%=%)"
	$$(Q) mkdir -p $$(@D)
	$$(Q) $(2) $$(CPPFLAGS) $$(WARNINGS) $(3) -c -o $$@ $$<

$(OUT)/$(1)/test/%.o: $(ROOT)/test/c/%.c $$(HEADERS) $$(TEST_HEADERS) Makefile
	$$(ECHO) "compiling $$(@:$(ROOT)/%=%)"
	$$(Q) mkdir -p $$(@D)
	$$(Q) $(2) $$(CPPFLAGS) $$(WARNINGS) $(4) -c -o $$@ $$<

$(OUT)/$(1)/fuzz_support.o $(OUT)/$(1)/replay.o $(OUT)/$(1)/seeds.o: $(OUT)/$(1)/%.o: %.c $$(HEADERS) $$(SUPPORT_HEADERS) Makefile
	$$(ECHO) "compiling $$(@:$(ROOT)/%=%)"
	$$(Q) mkdir -p $$(@D)
	$$(Q) $(2) $$(CPPFLAGS) $$(WARNINGS) $(4) -c -o $$@ $$<

$(OUT)/$(1)/targets/%.o: targets/%.c $$(HEADERS) $$(SUPPORT_HEADERS) Makefile
	$$(ECHO) "compiling $$(@:$(ROOT)/%=%)"
	$$(Q) mkdir -p $$(@D)
	$$(Q) $(2) $$(CPPFLAGS) $$(WARNINGS) $(3) -c -o $$@ $$<
endef

$(eval $(call objects,libfuzzer,$(CLANG),$(FUZZ_FLAGS) -fsanitize=fuzzer-no-link,$(FUZZ_FLAGS)))
$(eval $(call objects,replay,$(CC),$(REPLAY_FLAGS),$(REPLAY_FLAGS)))

# The targets with libFuzzer: build/fuzz/libfuzzer/bin/<target>.
$(OUT)/libfuzzer/bin/%: $(OUT)/libfuzzer/targets/%.o $(libfuzzer_LIB) $(libfuzzer_TEST) $(libfuzzer_SUPPORT)
	$(ECHO) "linking $(@:$(ROOT)/%=%)"
	$(Q) mkdir -p $(@D)
	$(Q) $(CLANG) $(FUZZ_FLAGS) -fsanitize=fuzzer -o $@ $^

# The replay: build/fuzz/replay/bin/<target>.
$(OUT)/replay/bin/%: $(OUT)/replay/targets/%.o $(OUT)/replay/replay.o $(replay_LIB) $(replay_TEST) $(replay_SUPPORT)
	$(ECHO) "linking $(@:$(ROOT)/%=%)"
	$(Q) mkdir -p $(@D)
	$(Q) $(CC) $(REPLAY_FLAGS) -o $@ $^

# The seeds (seeds.c), built as the replay.
$(OUT)/replay/bin-seeds: $(OUT)/replay/seeds.o $(replay_LIB) $(replay_TEST) $(replay_SUPPORT)
	$(ECHO) "linking $(@:$(ROOT)/%=%)"
	$(Q) mkdir -p $(@D)
	$(Q) $(CC) $(REPLAY_FLAGS) -o $@ $^

.PHONY: all replay seeds clean
.SECONDARY:

all: $(addprefix $(OUT)/libfuzzer/bin/,$(TARGETS))

replay: $(addprefix $(OUT)/replay/bin/,$(TARGETS))
	$(Q) for t in $(TARGETS); do \
	  if [ -d corpus/$$t ]; then $(OUT)/replay/bin/$$t corpus/$$t || exit 1; fi; \
	done

seeds: $(OUT)/replay/bin-seeds
	$(Q) cd $(ROOT) && build/fuzz/replay/bin-seeds build/fuzz/seeds

clean:
	rm -rf $(OUT)
