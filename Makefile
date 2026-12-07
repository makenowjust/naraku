# The build of Naraku without Ruby.
include config.mk

# Source and artifact files.
# The generated sources are not formatted.
GENERATED_SOURCES := $(wildcard src/*/generated/*.c src/*/*/generated/*.c src/*/generated/*/*.c src/*/generated/*/*/*.c)
FORMAT_FILES := $(HEADERS) $(filter-out $(GENERATED_SOURCES),$(SOURCES)) $(wildcard ext/*/*.h ext/*/*.c test/c/*.h test/c/*.c test/builds/*/*.h test/builds/*/*.c verify/fuzz/*.h verify/fuzz/*.c verify/fuzz/targets/*.c)
STATIC_OBJECTS := $(subst src/,build/static/,$(SOURCES:.c=.o))

# The sources that prism compiles: with all the encodings, and with only those of prism's minimal build.
include prism_sources.mk

PRISM_OBJECTS := $(patsubst src/%.c,build/static/%.o,$(NARAKU_PRISM_BUILD_SOURCES))
PRISM_MINIMAL_OBJECTS := $(patsubst src/%.c,build/static/%.o,$(NARAKU_PRISM_MINIMAL_BUILD_SOURCES))

build/libnaraku.a: $(STATIC_OBJECTS)
build/libnaraku-prism.a: $(PRISM_OBJECTS) prism_sources.mk
build/libnaraku-prism-minimal.a: $(PRISM_MINIMAL_OBJECTS) prism_sources.mk

build/libnaraku.a build/libnaraku-prism.a build/libnaraku-prism-minimal.a:
	$(ECHO) "building $@ with $(AR)"
	$(Q) $(RMALL) $@
	$(Q) $(AR) $(ARFLAGS) $@ $(filter %.o,$^)

build/static/%.o: src/%.c Makefile config.mk $(HEADERS) $(GENERATED_HEADERS)
	$(ECHO) "compiling $@"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(DEBUG_FLAGS) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

# The tests in C, without Ruby. Each configuration builds in its own directory:
#
#   make test-c
#   make test-c TEST_C_CONFIG=asan
#   make test-c TEST_C_CONFIG=filc CC=<fil-c>/build/bin/clang
#
# TEST_C_ARGS is passed to the runner (test/c/test_main.c).
#
# The internal assertions are on, also in $(TEST_C_DIR)/libnaraku.a, which the
# CRuby extension of the tests in Ruby links.
TEST_C_CONFIG ?= plain
TEST_C_DIR := build/test-c/$(TEST_C_CONFIG)
TEST_C_ARGS ?=
TEST_C_SOURCES := $(wildcard test/c/*.c)
TEST_C_HEADERS := $(wildcard test/c/*.h)
TEST_C_CONFIG_FLAGS_asan := -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined \
  -DNARAKU_TEST_TIME_FACTOR=10
TEST_C_CONFIG_FLAGS_filc := -DNARAKU_TEST_TIME_FACTOR=10
TEST_C_FLAGS := $(ASSERTIONS_FLAGS) $(TEST_C_CONFIG_FLAGS_$(TEST_C_CONFIG))
TEST_C_LIB_OBJECTS := $(patsubst src/%.c,$(TEST_C_DIR)/src/%.o,$(SOURCES))
TEST_C_OBJECTS := $(TEST_C_LIB_OBJECTS) $(patsubst test/c/%.c,$(TEST_C_DIR)/test/%.o,$(TEST_C_SOURCES))

$(TEST_C_DIR)/naraku_test: $(TEST_C_OBJECTS)
	$(ECHO) "linking $@"
	$(Q) $(CC) $(CFLAGS) $(TEST_C_FLAGS) $(LDFLAGS) -o $@ $(TEST_C_OBJECTS)

$(TEST_C_DIR)/libnaraku.a: $(TEST_C_LIB_OBJECTS)
	$(ECHO) "building $@ with $(AR)"
	$(Q) $(RMALL) $@
	$(Q) $(AR) $(ARFLAGS) $@ $(TEST_C_LIB_OBJECTS)

$(TEST_C_DIR)/src/%.o: src/%.c Makefile config.mk $(HEADERS) $(GENERATED_HEADERS)
	$(ECHO) "compiling $@"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) $(TEST_C_FLAGS) -c -o $@ $<

$(TEST_C_DIR)/test/%.o: test/c/%.c Makefile config.mk $(HEADERS) $(TEST_C_HEADERS)
	$(ECHO) "compiling $@"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) $(TEST_C_FLAGS) -c -o $@ $<

# `rake test:c` runs the runner itself, under the memory watchdog.
.PHONY: test-c
test-c: $(TEST_C_DIR)/naraku_test
	$(TEST_C_DIR)/naraku_test $(TEST_C_ARGS)

.PHONY: format
format:
	$(ECHO) "formatting C files"
	$(Q) clang-format -i $(FORMAT_FILES)

.PHONY: check-format
check-format:
	$(ECHO) "checking the format of C files"
	$(Q) clang-format --dry-run --Werror $(FORMAT_FILES)

.PHONY: clean
clean:
	$(ECHO) "cleaning build artifacts"
	$(Q) $(RMALL) build
