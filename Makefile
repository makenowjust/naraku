# The build of Naraku without Ruby.
include config.mk

GENERATED_SOURCES := $(wildcard src/*/generated/*.c src/*/*/generated/*.c src/*/generated/*/*.c src/*/generated/*/*/*.c)
FORMAT_FILES := $(filter-out %include/naraku/internal/engine/insns.h,$(HEADERS)) $(filter-out $(GENERATED_SOURCES),$(SOURCES) $(COMPILER_PARTS)) $(wildcard benchmark/src/*.c ext/*/*.h ext/*/*.c test/c/*.h test/c/*.c test/builds/*/*.h test/builds/*/*.c verify/fuzz/include/*.h verify/fuzz/src/*.c verify/fuzz/targets/*.c)
STATIC_OBJECTS := $(subst src/,build/static/,$(SOURCES:.c=.o))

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

build/static/compiler/compiler.o: $(COMPILER_PARTS)
build/static/engine/match_find.o: src/engine/match.c
build/static/engine/pike_find.o: src/engine/pike.c
build/static/engine/vm_find.o: src/engine/vm.c

build/static/%.o: src/%.c Makefile config.mk $(HEADERS) $(GENERATED_HEADERS)
	$(ECHO) "compiling $@"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(DEBUG_FLAGS) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

# The internal assertions are on, also in $(TEST_C_DIR)/libnaraku.a, which the
# C extension of the tests in Ruby links.
TEST_C_CONFIG ?= plain
TEST_C_DIR := build/test-c/$(TEST_C_CONFIG)
TEST_C_ARGS ?=
TEST_C_SOURCES := $(wildcard test/c/*.c)
TEST_C_HEADERS := $(wildcard test/c/*.h)
TEST_C_CONFIG_FLAGS_asan := -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined \
  -DNARAKU_TEST_TIME_FACTOR=10 -DNARAKU_TEST_INSTRUMENTED
ifeq ($(TEST_C_CONFIG),asan)
ifneq ($(findstring clang,$(shell $(CC) --version)),)
TEST_C_CONFIG_FLAGS_asan += -DNARAKU_COUNTED_BY -fexperimental-late-parse-attributes
endif
endif
TEST_C_CONFIG_FLAGS_tsan := -fsanitize=thread -fno-omit-frame-pointer -DNARAKU_TEST_TIME_FACTOR=10 \
  -DNARAKU_TEST_INSTRUMENTED
TEST_C_CONFIG_FLAGS_filc := -DNARAKU_TEST_TIME_FACTOR=10 -DNARAKU_TEST_INSTRUMENTED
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

$(TEST_C_DIR)/src/compiler/compiler.o: $(COMPILER_PARTS)
$(TEST_C_DIR)/src/engine/match_find.o: src/engine/match.c
$(TEST_C_DIR)/src/engine/pike_find.o: src/engine/pike.c
$(TEST_C_DIR)/src/engine/vm_find.o: src/engine/vm.c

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
